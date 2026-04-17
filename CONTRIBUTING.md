# Contributing

Thank you for your interest in contributing!

## What We Welcome

- **Bug reports** — open an issue with contract address, transaction hash, and expected behavior
- **Security disclosures** — see SECURITY.md (do NOT open public issues)
- **Documentation improvements** — PRs to README.md
- **Test additions** — PRs adding Hardhat test cases
- **Integration examples** — PRs showing how to integrate with the contracts

## Development Setup

```bash
npm install
npx hardhat compile
npx hardhat test
```

## Code Style

- Solidity: 4-space indentation, NatSpec on all public functions
- TypeScript (tests/scripts): 2-space indentation

## Pull Request Process

1. Fork the repo
2. Create a feature branch
3. Add tests for any new behavior
4. Ensure `npx hardhat test` passes
5. Open a PR with a clear description
