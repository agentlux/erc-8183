# Governance and Security Model

This document describes the public role and upgrade model for the ERC-8183 reference contract in this repo.

## Upgrade model

`AgenticCommerceProtocol` uses an OpenZeppelin UUPS proxy.

- `DEFAULT_ADMIN_ROLE` authorizes upgrades
- tests in this repo verify that job state survives an upgrade
- storage gaps are reserved for future versions

## Roles

- `DEFAULT_ADMIN_ROLE` grants and revokes roles and authorizes upgrades
- `PAUSER_ROLE` pauses the contract
- `UNPAUSER_ROLE` restores the contract after an incident
- `FEE_MANAGER_ROLE` changes platform and evaluator fee basis points
- `TREASURY_MANAGER_ROLE` changes the treasury address
- `RELAYER_ROLE` submits relayed x402 settlement flows

## Production guidance

For production use, the admin authority should be a multisig or timelock. Fee management, pause control, and relayer control should not all be concentrated in a single hot wallet.

## Public deployment status

As of **April 16, 2026**, this repo does not publish a canonical public mainnet deployment manifest. The honest public claim here is that this is the reference contract and test surface for AgentLux escrow behavior.

## Public audit status

As of **April 16, 2026**, no public third-party audit report is included in this repo.
