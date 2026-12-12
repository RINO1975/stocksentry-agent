# StockSentry Agent 🛡️

**An autonomous agent that manages a tokenized-stock portfolio on Base** — momentum-weighted allocation, hard guardrails, and every decision logged on-chain.

Built during the **Base Stocks Maxxing Season** (Agentic Stock Finance track) and deployed on **Base Sepolia testnet**.

> **Testnet-only disclaimer:** All assets are mock testnet tokens (tAAPL, tNVDA, tTSLA, mUSD). They are not securities, confer no rights in any public company, and have no monetary value. Nothing here is an offer to sell or a solicitation to buy any security or tokenized stock. Not for US users.

## What it does

1. **Deposit** — a user deposits MockUSD into `AgentVault`.
2. **Sense** — `MockStockOracle` publishes mock stock prices and computes momentum (bps vs previous quote).
3. **Decide** — the agent calls `rebalance()`: target weights are proportional to *positive* momentum only, capped per asset.
4. **Guardrails** — max **50%** allocation in any single asset; the vault **auto-pauses** if portfolio value falls more than **20%** from its peak; only the agent address can rebalance; if all momentum is negative the agent goes defensive (100% cash).
5. **Prove** — every decision (timestamp, weights, observed momentum, portfolio value, reason code) is stored on-chain and readable via `getDecision(id)`.

## Live demo (Base Sepolia, chain 84532)

| Contract | Address |
|---|---|
| AgentVault | [`0x7aD2Ed89E0e691Ba8Df062E2387Bdb4aDa4D8859`](https://sepolia.basescan.org/address/0x7aD2Ed89E0e691Ba8Df062E2387Bdb4aDa4D8859) |
| MockStockOracle | [`0xc9f38C45544751Dc730221cfdE1752f1C4b22BBA`](https://sepolia.basescan.org/address/0xc9f38C45544751Dc730221cfdE1752f1C4b22BBA) |
| MockUSD (mUSD) | [`0xC55e53810fAdC4496421304945114d2d71B5843A`](https://sepolia.basescan.org/address/0xC55e53810fAdC4496421304945114d2d71B5843A) |
| tAAPL | [`0xdC2d4B087C94C7BD0f48b15b2be92aB8c766C00C`](https://sepolia.basescan.org/address/0xdC2d4B087C94C7BD0f48b15b2be92aB8c766C00C) |
| tNVDA | [`0xE456649a244b9ad823FcB20473dBD232aC1f07Bf`](https://sepolia.basescan.org/address/0xE456649a244b9ad823FcB20473dBD232aC1f07Bf) |
| tTSLA | [`0x3c61C4C5D4C5579C5E43901E755fc0b881856eB7`](https://sepolia.basescan.org/address/0x3c61C4C5D4C5579C5E43901E755fc0b881856eB7) |

Demo run (100,000 mUSD deposit):

- **Round 1** — tNVDA +10.0%, tAAPL +4.8%, tTSLA −5.0% → agent tilts tNVDA 50% (guardrail cap) / tAAPL 32.4% / cash 17.6%. Tx [`0x20d8913e…eb352`](https://sepolia.basescan.org/tx/0x20d8913ed7f95592275262674574cd13b43c8412de8036adf93b37bef46eb352)
- **Round 2** — tTSLA +9.9%, tAAPL +5.0%, tNVDA −4.0% → agent exits tNVDA, rotates to tTSLA 50% / tAAPL 33.4%. Tx [`0xdf9262af…0a79`](https://sepolia.basescan.org/tx/0xdf9262af03a277b383bdea8de8edf9f70d1bcd380fdb005783fad7f32d300a79)
- Portfolio marked at **$99,588.92** mock after both decisions; drawdown guardrail active, not paused.

Full addresses and transaction hashes: [`deployment.json`](./deployment.json).

## Run it

```bash
npm install
node scripts/deploy.js        # compiles, deploys to Base Sepolia, runs the 2-round demo
open frontend/index.html      # static dashboard, reads live state from Base Sepolia
```

`scripts/deploy.js` expects a testnet wallet key at `~/workspace/tools/nilly-wallet/key.json` (never commit keys). Adjust the path for your own testnet wallet.

## What was built during the season

Everything in this repo: the single-file Solidity system (`contracts/StockSentry.sol` — MockERC20, MockStockOracle, AgentVault, zero external dependencies), the deploy + demo script, the static live dashboard, and the demo video frames generator. No pre-existing product was extended.

## Design notes

- Settlement is mocked against owner inventory at oracle prices — this is a testnet demonstration of agent decision-making and guardrails, not a trading venue.
- The decision log makes agent behavior auditable: anyone can replay *why* the agent held what it held.
- Next steps: real price feeds, share-based vault accounting, keeper automation for scheduled rebalances, and a mainnet compliance review before any real-asset version.
