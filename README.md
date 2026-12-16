> **Stage 3 Sovereign Rust L1 Now Live:** This repository houses the Stage 1 EVM proof-of-concept. Explore the live post-quantum Stage 3 testnet at https://415-protocol.github.io/415-node/explorer.html or inspect the Rust node source at https://github.com/415-Protocol/415-node.

# 415 Protocol — Stage 1 Intent & zkTLS Settlement MVA

**415 (`AIZ`)** is a Post-Quantum, ZK-native, intent-centric settlement Layer 1 engineered for autonomous AI agents and sub-cent stablecoin micropayments.

This repository contains the **Stage 1 Minimum Viable Architecture (MVA)** validating the core on-chain escrow, agent spending guardrails, and off-chain `zkTLS` solver workflow on EVM testnets.

---

## Repository Structure

* `src/IntentSettlement.sol` — Core stablecoin micro-bounty escrow, daily spending guardrails for AI agent session keys, and modular `IZkProofVerifier` settlement logic.
* `test/IntentSettlement.t.sol` — Foundry unit test suite covering sub-cent USDC settlement (`0.002 USDC`), daily spending cap enforcement, and expired intent refunds.
* `solver/index.ts` — Autonomous off-chain TypeScript (`viem`) solver node that monitors `IntentCreated` events, fetches HTTPS data with `zkTLS` commitment packaging, and settles intents on-chain.

---

## Quickstart

### 1. Run Foundry Smart Contract Tests
```bash
forge install
forge test -vvv
```

### 2. Configure & Run the Off-Chain Solver
```bash
cd solver
npm install
cp .env.example .env
npx tsx index.ts
```

---

## Links
* **Portal & Whitepaper:** https://415-protocol.github.io
* **X (Twitter):** https://x.com/415protocol
