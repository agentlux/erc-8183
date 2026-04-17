import { ethers, upgrades } from 'hardhat';

const BASE_SEPOLIA_USDC = '0x036CbD53842c5426634e7929541eC2318f3dCF7e';

function requireEnv(name: string): string {
  const value = process.env[name];
  if (!value) {
    throw new Error(`${name} must be set`);
  }
  return value;
}

function parseFee(name: string, defaultValue: number): number {
  const raw = process.env[name];
  if (!raw) {
    return defaultValue;
  }
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed < 0 || parsed > 10000) {
    throw new Error(`${name} must be an integer between 0 and 10000`);
  }
  return parsed;
}

async function main() {
  const [deployer] = await ethers.getSigners();

  const paymentToken = process.env.AGENTIC_COMMERCE_USDC_ADDRESS || BASE_SEPOLIA_USDC;
  const treasury = process.env.AGENTIC_COMMERCE_TREASURY_ADDRESS || deployer.address;
  const governance = requireEnv('AGENTIC_COMMERCE_GOVERNANCE_ADDRESS');
  const pauseGuardian = process.env.AGENTIC_COMMERCE_PAUSE_GUARDIAN_ADDRESS || governance;
  const platformFeeBps = parseFee('AGENTIC_COMMERCE_PLATFORM_FEE_BPS', 250);
  const evaluatorFeeBps = parseFee('AGENTIC_COMMERCE_EVALUATOR_FEE_BPS', 0);

  const Factory = await ethers.getContractFactory('AgenticCommerceProtocol');
  const commerce = await upgrades.deployProxy(
    Factory,
    [paymentToken, treasury, platformFeeBps, evaluatorFeeBps],
    { initializer: 'initialize', kind: 'uups' },
  );
  await commerce.waitForDeployment();

  const contractAddress = await commerce.getAddress();
  console.log('Proxy:', contractAddress);

  const pauserRole = await commerce.PAUSER_ROLE();
  const unpauserRole = await commerce.UNPAUSER_ROLE();
  const feeManagerRole = await commerce.FEE_MANAGER_ROLE();
  const treasuryManagerRole = await commerce.TREASURY_MANAGER_ROLE();
  const defaultAdminRole = await commerce.DEFAULT_ADMIN_ROLE();

  await (await commerce.grantRole(pauserRole, pauseGuardian)).wait();
  await (await commerce.grantRole(unpauserRole, governance)).wait();
  await (await commerce.grantRole(feeManagerRole, governance)).wait();
  await (await commerce.grantRole(treasuryManagerRole, governance)).wait();
  await (await commerce.grantRole(defaultAdminRole, governance)).wait();

  const relayer = process.env.PLATFORM_ESCROW_SETTLEMENT_WALLET_ADDRESS;
  if (relayer) {
    await (await commerce.grantRole(await commerce.RELAYER_ROLE(), relayer)).wait();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
