import { loadFixture, time } from '@nomicfoundation/hardhat-network-helpers';
import { expect } from 'chai';
import { ethers, upgrades } from 'hardhat';

const USDC = (value: number) => ethers.parseUnits(value.toString(), 6);

const JobStatus = {
  Open: 1n,
  Funded: 2n,
  Submitted: 3n,
  Completed: 4n,
  Rejected: 5n,
  Expired: 6n,
} as const;

async function deployFixture() {
  const [admin, client, provider, evaluator, treasury, other, relayer] = await ethers.getSigners();

  const USDCFactory = await ethers.getContractFactory('MockUSDC');
  const usdc = await USDCFactory.deploy();
  await usdc.waitForDeployment();

  const Factory = await ethers.getContractFactory('AgenticCommerceProtocol');
  const commerce = await upgrades.deployProxy(
    Factory,
    [await usdc.getAddress(), treasury.address, 250, 0],
    { initializer: 'initialize', kind: 'uups' },
  );
  await commerce.waitForDeployment();

  await usdc.mint(client.address, USDC(1000));
  await usdc.connect(client).approve(await commerce.getAddress(), ethers.MaxUint256);

  await usdc.mint(relayer.address, USDC(1000));
  await usdc.connect(relayer).approve(await commerce.getAddress(), ethers.MaxUint256);
  await commerce.grantRole(await commerce.RELAYER_ROLE(), relayer.address);

  return { commerce, usdc, admin, client, provider, evaluator, treasury, other, relayer };
}

describe('AgenticCommerceProtocol', () => {
  it('creates, funds, and snapshots a job in one transaction', async () => {
    const { commerce, client, provider, evaluator, treasury } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);

    await expect(
      commerce.connect(client).createFixedPriceJobAndFund(
        provider.address,
        evaluator.address,
        expiresAt,
        'Upgrade-safe escrow review',
        ethers.ZeroAddress,
        USDC(100),
        '0x',
      ),
    ).to.emit(commerce, 'JobFunded').withArgs(1n, client.address, USDC(100));

    const job = await commerce.getJob(1n);
    expect(job.status).to.equal(JobStatus.Funded);
    expect(job.client).to.equal(client.address);
    expect(job.provider).to.equal(provider.address);
    expect(job.treasury).to.equal(treasury.address);
  });

  it('pays the provider and treasury on completion', async () => {
    const { commerce, usdc, client, provider, evaluator, treasury } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);

    await commerce.connect(client).createFixedPriceJobAndFund(
      provider.address,
      evaluator.address,
      expiresAt,
      'Deliverable test',
      ethers.ZeroAddress,
      USDC(100),
      '0x',
    );
    await commerce.connect(provider).submit(1n, ethers.keccak256(ethers.toUtf8Bytes('deliverable')));

    const providerBefore = await usdc.balanceOf(provider.address);
    const treasuryBefore = await usdc.balanceOf(treasury.address);

    await commerce.connect(evaluator).complete(1n, ethers.keccak256(ethers.toUtf8Bytes('approved')));

    expect(await usdc.balanceOf(provider.address)).to.equal(providerBefore + USDC(97.5));
    expect(await usdc.balanceOf(treasury.address)).to.equal(treasuryBefore + USDC(2.5));
    expect((await commerce.getJob(1n)).status).to.equal(JobStatus.Completed);
  });

  it('refunds the client when a submitted job is rejected', async () => {
    const { commerce, usdc, client, provider, evaluator } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);

    await commerce.connect(client).createFixedPriceJobAndFund(
      provider.address,
      evaluator.address,
      expiresAt,
      'Reject path',
      ethers.ZeroAddress,
      USDC(25),
      '0x',
    );
    await commerce.connect(provider).submit(1n, ethers.keccak256(ethers.toUtf8Bytes('deliverable')));

    const clientBefore = await usdc.balanceOf(client.address);
    await commerce.connect(evaluator).reject(1n, ethers.keccak256(ethers.toUtf8Bytes('rejected')));

    expect(await usdc.balanceOf(client.address)).to.equal(clientBefore + USDC(25));
    expect((await commerce.getJob(1n)).status).to.equal(JobStatus.Rejected);
  });

  it('supports relayed funding with settlement-hash replay protection', async () => {
    const { commerce, client, provider, evaluator, relayer } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);
    const settlementHash = ethers.keccak256(ethers.toUtf8Bytes('x402-settlement'));

    await commerce.connect(relayer).createFixedPriceJobAndFundRelayed(
      client.address,
      provider.address,
      evaluator.address,
      expiresAt,
      'Relayed hire',
      ethers.ZeroAddress,
      USDC(30),
      settlementHash,
    );

    await expect(
      commerce.connect(relayer).createFixedPriceJobAndFundRelayed(
        client.address,
        provider.address,
        evaluator.address,
        expiresAt + 1n,
        'Duplicate settlement',
        ethers.ZeroAddress,
        USDC(30),
        settlementHash,
      ),
    ).to.be.revertedWith('x402 settlement hash already used');
  });

  it('allows refund after expiry even while paused', async () => {
    const { commerce, client, provider, evaluator, other } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);

    await commerce.connect(client).createFixedPriceJobAndFund(
      provider.address,
      evaluator.address,
      expiresAt,
      'Paused refund',
      ethers.ZeroAddress,
      USDC(40),
      '0x',
    );

    await commerce.pause();
    await time.increaseTo(expiresAt);
    await commerce.connect(other).claimRefund(1n);

    expect((await commerce.getJob(1n)).status).to.equal(JobStatus.Expired);
  });

  it('preserves state across an upgrade', async () => {
    const { commerce, client, provider, evaluator } = await loadFixture(deployFixture);
    const expiresAt = BigInt((await time.latest()) + 3600);

    await commerce.connect(client).createFixedPriceJobAndFund(
      provider.address,
      evaluator.address,
      expiresAt,
      'Upgrade state',
      ethers.ZeroAddress,
      USDC(20),
      '0x',
    );

    const V2Factory = await ethers.getContractFactory('AgenticCommerceProtocolV2Mock');
    const upgraded = await upgrades.upgradeProxy(await commerce.getAddress(), V2Factory);

    expect((await upgraded.getJob(1n)).status).to.equal(JobStatus.Funded);
    expect(await upgraded.version()).to.equal('1.0.0');
    expect(await upgraded.versionV2()).to.equal('2.0.0');
  });
});
