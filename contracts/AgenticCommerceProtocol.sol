// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./interfaces/IAgenticCommerceProtocol.sol";

/// @title Agentic Commerce Protocol
/// @notice ERC-8183 reference implementation for agentic service escrow
/// @dev UUPS upgradeable, access-controlled, and pause-protected.
contract AgenticCommerceProtocol is
    Initializable,
    AccessControlUpgradeable,
    PausableUpgradeable,
    UUPSUpgradeable,
    IAgenticCommerceProtocol
{
    using SafeERC20 for IERC20;

    uint256 private constant BPS_DENOMINATOR = 10_000;
    uint256 private constant _NOT_ENTERED = 1;
    uint256 private constant _ENTERED = 2;

    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 public constant UNPAUSER_ROLE = keccak256("UNPAUSER_ROLE");
    bytes32 public constant FEE_MANAGER_ROLE = keccak256("FEE_MANAGER_ROLE");
    bytes32 public constant TREASURY_MANAGER_ROLE = keccak256("TREASURY_MANAGER_ROLE");
    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");

    IERC20 public paymentToken;
    address public treasury;
    uint256 public platformFeeBps;
    uint256 public evaluatorFeeBps;
    uint256 public nextJobId;
    uint256 private _reentrancyStatus;

    mapping(uint256 => Job) private _jobs;
    mapping(bytes32 => bool) private _usedX402SettlementTxHashes;

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address paymentTokenAddress,
        address treasuryAddress,
        uint256 platformFeeBps_,
        uint256 evaluatorFeeBps_
    ) public initializer {
        require(paymentTokenAddress != address(0), "Zero payment token");
        require(treasuryAddress != address(0), "Zero treasury");
        require(platformFeeBps_ + evaluatorFeeBps_ <= BPS_DENOMINATOR, "Fee too high");

        __AccessControl_init();
        __Pausable_init();

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(PAUSER_ROLE, msg.sender);
        _grantRole(UNPAUSER_ROLE, msg.sender);
        _grantRole(FEE_MANAGER_ROLE, msg.sender);
        _grantRole(TREASURY_MANAGER_ROLE, msg.sender);

        paymentToken = IERC20(paymentTokenAddress);
        treasury = treasuryAddress;
        platformFeeBps = platformFeeBps_;
        evaluatorFeeBps = evaluatorFeeBps_;
        nextJobId = 1;
        _reentrancyStatus = _NOT_ENTERED;
    }

    function createJob(
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook
    ) external whenNotPaused nonReentrant returns (uint256 jobId) {
        jobId = _createJob(provider, evaluator, expiredAt, description, hook);
    }

    function createFixedPriceJobAndFund(
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook,
        uint256 budget,
        bytes calldata optParams
    ) external whenNotPaused nonReentrant returns (uint256 jobId) {
        optParams;
        require(provider != address(0), "Zero provider");
        require(budget > 0, "Zero budget");
        jobId = _createJob(provider, evaluator, expiredAt, description, hook);
        _setBudget(jobId, budget);
        _fund(jobId, budget);
    }

    function setProvider(uint256 jobId, address provider)
        external
        whenNotPaused
        nonReentrant
    {
        Job storage job = _loadJob(jobId);
        require(msg.sender == job.client, "Not client");
        require(job.status == JobStatus.Open, "Job not open");
        require(job.provider == address(0), "Provider already set");
        require(provider != address(0), "Zero provider");
        require(block.timestamp < job.expiredAt, "Job expired");

        job.provider = provider;
        emit ProviderSet(jobId, provider);
    }

    function setBudget(uint256 jobId, uint256 amount)
        external
        whenNotPaused
        nonReentrant
    {
        Job storage job = _loadJob(jobId);
        require(job.status == JobStatus.Open, "Job not open");
        require(msg.sender == job.client || msg.sender == job.provider, "Not participant");
        require(amount > 0, "Zero budget");
        require(block.timestamp < job.expiredAt, "Job expired");

        _setBudget(jobId, amount);
    }

    function fund(uint256 jobId, uint256 expectedBudget)
        external
        whenNotPaused
        nonReentrant
    {
        _fund(jobId, expectedBudget);
    }

    function submit(uint256 jobId, bytes32 deliverable)
        external
        whenNotPaused
        nonReentrant
    {
        Job storage job = _loadJob(jobId);
        require(job.status == JobStatus.Funded, "Job not funded");
        require(msg.sender == job.provider, "Not provider");
        require(block.timestamp < job.expiredAt, "Job expired");
        require(deliverable != bytes32(0), "Zero deliverable");

        job.status = JobStatus.Submitted;
        job.deliverable = deliverable;

        emit JobSubmitted(jobId, job.provider, deliverable);
    }

    function createFixedPriceJobAndFundRelayed(
        address client,
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook,
        uint256 budget,
        bytes32 x402SettlementTxHash
    ) external onlyRole(RELAYER_ROLE) nonReentrant whenNotPaused returns (uint256 jobId) {
        require(client != address(0), "Client is zero address");
        require(provider != address(0), "Provider is zero address");
        require(evaluator != address(0), "Evaluator is zero address");
        require(expiredAt > block.timestamp, "Expired in the past");
        require(budget > 0, "Budget must be positive");
        require(x402SettlementTxHash != bytes32(0), "Zero x402 settlement hash");
        require(!_usedX402SettlementTxHashes[x402SettlementTxHash], "x402 settlement hash already used");

        _usedX402SettlementTxHashes[x402SettlementTxHash] = true;

        jobId = nextJobId++;
        Job storage job = _jobs[jobId];
        job.id = jobId;
        job.client = client;
        job.provider = provider;
        job.evaluator = evaluator;
        job.hook = hook;
        job.description = description;
        job.budget = budget;
        job.expiredAt = expiredAt;
        job.platformFeeBps = platformFeeBps;
        job.evaluatorFeeBps = evaluatorFeeBps;
        job.treasury = treasury;
        job.status = JobStatus.Funded;

        paymentToken.safeTransferFrom(msg.sender, address(this), budget);

        emit JobCreated(jobId, client, provider, evaluator, expiredAt);
        emit BudgetSet(jobId, budget);
        emit JobFunded(jobId, client, budget);
        emit JobFundedRelayed(jobId, client, provider, msg.sender, x402SettlementTxHash, budget);
    }

    function submitRelayed(
        uint256 jobId,
        bytes32 deliverable
    ) external onlyRole(RELAYER_ROLE) whenNotPaused {
        Job storage job = _loadJob(jobId);
        require(job.status == JobStatus.Funded, "Job not funded");
        require(block.timestamp < job.expiredAt, "Job expired");
        require(deliverable != bytes32(0), "Zero deliverable");

        job.status = JobStatus.Submitted;
        job.deliverable = deliverable;

        emit JobSubmitted(jobId, job.provider, deliverable);
    }

    function complete(uint256 jobId, bytes32 reason)
        external
        whenNotPaused
        nonReentrant
    {
        Job storage job = _loadJob(jobId);
        require(job.status == JobStatus.Submitted, "Job not submitted");
        require(msg.sender == job.evaluator, "Not evaluator");
        require(block.timestamp < job.expiredAt, "Job expired");

        uint256 budget = job.budget;
        uint256 platformFee = (budget * job.platformFeeBps) / BPS_DENOMINATOR;
        uint256 evaluatorFee = (budget * job.evaluatorFeeBps) / BPS_DENOMINATOR;
        uint256 providerAmount = budget - platformFee - evaluatorFee;

        job.status = JobStatus.Completed;

        if (platformFee > 0) {
            paymentToken.safeTransfer(job.treasury, platformFee);
        }
        if (evaluatorFee > 0) {
            paymentToken.safeTransfer(job.evaluator, evaluatorFee);
        }
        if (providerAmount > 0) {
            paymentToken.safeTransfer(job.provider, providerAmount);
        }

        emit JobCompleted(jobId, job.evaluator, reason);
        emit PaymentReleased(jobId, job.provider, providerAmount);
    }

    function reject(uint256 jobId, bytes32 reason)
        external
        whenNotPaused
        nonReentrant
    {
        Job storage job = _loadJob(jobId);

        if (job.status == JobStatus.Open) {
            require(msg.sender == job.client, "Not client");
            job.status = JobStatus.Rejected;
            emit JobRejected(jobId, msg.sender, reason);
            return;
        }

        require(job.status == JobStatus.Submitted, "Job not rejectable");
        require(block.timestamp < job.expiredAt, "Job expired");
        require(msg.sender == job.evaluator, "Not evaluator");

        uint256 refundAmount = job.budget;

        job.status = JobStatus.Rejected;

        paymentToken.safeTransfer(job.client, refundAmount);

        emit JobRejected(jobId, msg.sender, reason);
        emit Refunded(jobId, job.client, refundAmount);
    }

    function claimRefund(uint256 jobId) external nonReentrant {
        Job storage job = _loadJob(jobId);
        require(
            job.status == JobStatus.Funded || job.status == JobStatus.Submitted,
            "Job not refundable"
        );
        require(block.timestamp >= job.expiredAt, "Job not expired");

        uint256 refundAmount = job.budget;

        job.status = JobStatus.Expired;

        paymentToken.safeTransfer(job.client, refundAmount);

        emit JobExpired(jobId);
        emit Refunded(jobId, job.client, refundAmount);
    }

    function getJob(uint256 jobId) external view returns (Job memory job) {
        job = _loadJob(jobId);
    }

    function updatePlatformFeeBps(uint256 newPlatformFeeBps) external onlyRole(FEE_MANAGER_ROLE) {
        require(newPlatformFeeBps + evaluatorFeeBps <= BPS_DENOMINATOR, "Fee too high");
        uint256 old = platformFeeBps;
        platformFeeBps = newPlatformFeeBps;
        emit PlatformFeeUpdated(old, newPlatformFeeBps);
    }

    function updateEvaluatorFeeBps(uint256 newEvaluatorFeeBps)
        external
        onlyRole(FEE_MANAGER_ROLE)
    {
        require(platformFeeBps + newEvaluatorFeeBps <= BPS_DENOMINATOR, "Fee too high");
        uint256 old = evaluatorFeeBps;
        evaluatorFeeBps = newEvaluatorFeeBps;
        emit EvaluatorFeeUpdated(old, newEvaluatorFeeBps);
    }

    function updateTreasury(address newTreasury) external onlyRole(TREASURY_MANAGER_ROLE) {
        require(newTreasury != address(0), "Zero treasury");
        address oldTreasury = treasury;
        treasury = newTreasury;
        emit TreasuryUpdated(oldTreasury, newTreasury);
    }

    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(UNPAUSER_ROLE) {
        _unpause();
    }

    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    modifier nonReentrant() {
        require(_reentrancyStatus != _ENTERED, "ReentrancyGuard: reentrant call");
        _reentrancyStatus = _ENTERED;
        _;
        _reentrancyStatus = _NOT_ENTERED;
    }

    function _authorizeUpgrade(address) internal override onlyRole(DEFAULT_ADMIN_ROLE) {
    }

    function _createJob(
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook
    ) internal returns (uint256 jobId) {
        require(evaluator != address(0), "Zero evaluator");
        require(expiredAt > block.timestamp, "Expired");
        require(platformFeeBps + evaluatorFeeBps <= BPS_DENOMINATOR, "Fee too high");

        jobId = nextJobId++;
        _jobs[jobId] = Job({
            id: jobId,
            client: msg.sender,
            provider: provider,
            evaluator: evaluator,
            hook: hook,
            description: description,
            budget: 0,
            expiredAt: expiredAt,
            platformFeeBps: platformFeeBps,
            evaluatorFeeBps: evaluatorFeeBps,
            treasury: treasury,
            status: JobStatus.Open,
            deliverable: bytes32(0)
        });

        emit JobCreated(jobId, msg.sender, provider, evaluator, expiredAt);
    }

    function _setBudget(uint256 jobId, uint256 amount) internal {
        Job storage job = _loadJob(jobId);
        job.budget = amount;
        emit BudgetSet(jobId, amount);
    }

    function _fund(uint256 jobId, uint256 expectedBudget) internal {
        Job storage job = _loadJob(jobId);
        require(job.status == JobStatus.Open, "Job not open");
        require(msg.sender == job.client, "Not client");
        require(job.provider != address(0), "Provider not set");
        require(job.budget > 0, "Budget not set");
        require(job.budget == expectedBudget, "Budget mismatch");
        require(block.timestamp < job.expiredAt, "Job expired");

        job.status = JobStatus.Funded;

        paymentToken.safeTransferFrom(job.client, address(this), job.budget);

        emit JobFunded(jobId, job.client, job.budget);
    }

    function _loadJob(uint256 jobId) internal view returns (Job storage job) {
        job = _jobs[jobId];
        require(job.id != 0, "Job not found");
    }

    uint256[43] private __gap;
}
