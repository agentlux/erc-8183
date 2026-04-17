// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title Agentic Commerce Protocol Interface (ERC-8183)
/// @notice Standard escrow lifecycle for agent-to-agent service hiring
/// @dev Defines the canonical job states, events, and functions for agentic commerce
interface IAgenticCommerceProtocol {
    enum JobStatus {
        None,
        Open,
        Funded,
        Submitted,
        Completed,
        Rejected,
        Expired
    }

    struct Job {
        uint256 id;
        address client;
        address provider;
        address evaluator;
        address hook;
        string description;
        uint256 budget;
        uint256 expiredAt;
        uint256 platformFeeBps;
        uint256 evaluatorFeeBps;
        address treasury;
        JobStatus status;
        bytes32 deliverable;
    }

    event JobCreated(
        uint256 indexed jobId,
        address indexed client,
        address indexed provider,
        address evaluator,
        uint256 expiredAt
    );
    event ProviderSet(uint256 indexed jobId, address indexed provider);
    event BudgetSet(uint256 indexed jobId, uint256 amount);
    event JobFunded(uint256 indexed jobId, address indexed client, uint256 amount);
    event JobSubmitted(uint256 indexed jobId, address indexed provider, bytes32 indexed deliverable);
    event JobCompleted(uint256 indexed jobId, address indexed evaluator, bytes32 reason);
    event JobRejected(uint256 indexed jobId, address indexed rejector, bytes32 reason);
    event JobExpired(uint256 indexed jobId);
    event PaymentReleased(uint256 indexed jobId, address indexed provider, uint256 amount);
    event Refunded(uint256 indexed jobId, address indexed client, uint256 amount);
    event PlatformFeeUpdated(uint256 oldFeeBps, uint256 newFeeBps);
    event EvaluatorFeeUpdated(uint256 oldFeeBps, uint256 newFeeBps);
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event JobFundedRelayed(
        uint256 indexed jobId,
        address indexed client,
        address indexed provider,
        address funder,
        bytes32 x402SettlementTxHash,
        uint256 amount
    );

    function createJob(
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook
    ) external returns (uint256 jobId);

    function createFixedPriceJobAndFund(
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook,
        uint256 budget,
        bytes calldata optParams
    ) external returns (uint256 jobId);

    function setProvider(uint256 jobId, address provider) external;
    function setBudget(uint256 jobId, uint256 amount) external;
    function fund(uint256 jobId, uint256 expectedBudget) external;
    function submit(uint256 jobId, bytes32 deliverable) external;
    function complete(uint256 jobId, bytes32 reason) external;
    function reject(uint256 jobId, bytes32 reason) external;
    function claimRefund(uint256 jobId) external;
    function getJob(uint256 jobId) external view returns (Job memory job);

    /// @dev x402SettlementTxHash must be unique for every settled x402 payment.
    function createFixedPriceJobAndFundRelayed(
        address client,
        address provider,
        address evaluator,
        uint256 expiredAt,
        string calldata description,
        address hook,
        uint256 budget,
        bytes32 x402SettlementTxHash
    ) external returns (uint256 jobId);

    /// @dev Preserves the same expiry guard as submit().
    function submitRelayed(uint256 jobId, bytes32 deliverable) external;

    function updatePlatformFeeBps(uint256 newPlatformFeeBps) external;
    function updateEvaluatorFeeBps(uint256 newEvaluatorFeeBps) external;
    function updateTreasury(address newTreasury) external;
    function pause() external;
    function unpause() external;
    function version() external pure returns (string memory);
}
