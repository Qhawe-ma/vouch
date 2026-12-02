# Elysium Launchpad v1 (contracts)

Zero-capital token launchpad on **Kinetiq Elysium** (mainnet `99901`, testnet `99801`, gas = native HYPE) using **Uniswap v4**.
Spec: `launchpad-docs/elysium-launchpad-v1.md`. Internal security review: [`AUDIT.md`](AUDIT.md). **Not professionally audited.**

## Contracts
| File | What it does |
|---|---|
| `src/LaunchToken.sol` | EIP-1167 master ERC-20 (OpenZeppelin). Fixed 1B supply minted once to the hook; no owner/mint/tax/pause/blacklist; holders can burn their own. NoJeet: the hook can flag a wallet `lockedUntil`; a value>0 outgoing transfer from a flagged wallet notifies the hook (forfeit). |
| `src/LaunchFactory.sol` | One-tx launch: launch fee -> treasury, clone + init token, register, `PoolManager.initialize` at `openingTick`, seed, optional first buy, `TokenLaunched`. Safe can set launch fee (cap 0.5 HYPE) and pause new launches. `launch(..., mode)` with `mode` = `Plain` or `NoJeet`, emitted in `TokenLaunchMode`. Deploys `LaunchRouter`. |
| `src/LaunchHook.sol` | v4 hook (flags `0x28EC`). Factory-only pool init, owns the locked token-only seed `[-887200, openingTick]` (no remove path), 1% HYPE fee on buys/sells via return deltas held as ERC-6909 claims, `sweep()` only to treasury, cosmetic `Graduated` at +28,200 ticks, donations blocked, sells past the opening blocked. Safe can lower (never raise) the fee and change the treasury. NoJeet pools: decaying coin buy fee + per-coin lock vault (see below). |
| `src/LaunchRouter.sol` | Native-HYPE router: `buyExactIn`, `buyExactOut` (refunds), `sellExactIn`, `sellExactOut`, all with slippage limits and deadlines. Buyer = `msg.sender`, passed to the hook in hookData. The only route whose NoJeet coin fee is escrowed for the buyer. |
| `src/LaunchLens.sol` | Read-only views: price, FDV, seed HYPE/tokens, graduation progress (Montra-style: HYPE collected vs HYPE at the 16.8x line), globals. NoJeet: mode, `poolCreatedAt`, current coin fee (bps), coins locked; `getWalletLocks(token, wallet)`. No admin functions. |
| `src/libraries/LaunchConstants.sol` | Shared constants + opening-tick validation. |
| `script/DeployLaunchpad.s.sol` | **Primary: mainnet 99901 deploy.** Pre-flight (chainid, v4 code + wiring, owner/treasury), mines the hook salt, deploys hook -> factory -> lens. |
| `script/MainnetSmokeTest.s.sol` | Small-funds mainnet test: launch one coin, tiny buy + sell through the real Universal Router, sweep. |
| `script/testnet/DeployTestnet.s.sol` | Secondary/optional: testnet 99801 (needs `POOL_MANAGER`; testnet addresses unverified). |
| `script/utils/DeployBase.sol` | Shared deploy logic + env parsing. |
| `script/utils/Preflight.sol` | Pre-flight checks (revert on hard failures, WARNING on EOA/non-Safe owner). |
| `script/utils/HookMiner.sol` | CREATE2 salt miner for exact hook flag bits. |
| `script/utils/LaunchpadDeployer.sol` | `LaunchpadConfig`: verified Elysium mainnet v4 addresses, flags, defaults. |
| `test/Launchpad.t.sol` | Unit + fuzz tests (40). |
| `test/NoJeet.t.sol` | NoJeet unit + fuzz tests (42). |
| `test/NoJeetInvariant.t.sol` | NoJeet invariants (vault books, seed, supply, fees). |
| `test/Invariant.t.sol` | Stateful invariant tests (handler: random exact-in/out buys & sells). |
| `test/Preflight.t.sol` | Fork-only: pre-flight passes on mainnet, fails on the wrong chain / unset owner. |
| `test/UniversalRouterFork.t.sol` | Fork-only: real Universal Router 2.2.0 buy/sell + real V4 Quoter. |
| `test/utils/LaunchpadTestBase.sol` | Fork (or local fallback) setup, deployment, helpers. |

## Build & test
```bash
forge build
forge test                       # forks https://rpc.elysium.kinetiq.xyz (real PoolManager); falls back to a local PoolManager
USE_FORK=false forge test        # local PoolManager (fast)
FOUNDRY_PROFILE=deep USE_FORK=false forge test   # 5000 fuzz runs, 256x100 invariant
```
Libraries: v4-core `v4.0.0`, v4-periphery (main, `LiquidityAmounts` only), OpenZeppelin `v5.7.0`, forge-std. Solc 0.8.26, EVM cancun.

## Deploy — mainnet (default)
```bash
cp .env.example .env && $EDITOR .env      # OWNER_ADDRESS, TREASURY_ADDRESS, LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive
source .env
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT                     # simulate
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow  # deploy
```
Small-funds test plan and measured costs: [`docs/MAINNET_SMALL_FUNDS_TEST.md`](docs/MAINNET_SMALL_FUNDS_TEST.md).
Verified addresses: [`docs/ADDRESS_VERIFICATION.md`](docs/ADDRESS_VERIFICATION.md).
Do not send any other tx from the deployer wallet while the deploy runs (the factory address is predicted from the nonce; a mismatch reverts safely).

Testnet (secondary): `forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT` with `POOL_MANAGER` set.

## NoJeet mode (optional, per coin)
Chosen at launch: `factory.launch(name, symbol, uri, salt, firstBuyMinOut, LaunchFactory.LaunchMode.NoJeet)`. Plain mode is unchanged.

- **Coin buy fee** (plan 2.4.1): `elapsed = block.timestamp − poolCreatedAt`. For `elapsed < 86400`: `fee_bps = 5000 − (4900 × elapsed) / 86400` (integer division). From 24h on: 100 bps forever. One rate per swap (block time). Examples: t=0 → 5000; 6h → 3775; 12h → 2550; 24h+ → 100. Worked example at 6h: a 1,000,000-coin buy puts 377,500 in the vault and gives the buyer 622,500. The fee is taken by adjusting swap balances: `afterSwap` for exact-HYPE-in, `beforeSwap` for exact-coin-out. It comes on top of the unchanged 1% HYPE fee.
- **Where it goes:** in the first 24h, router buys lock it for the buyer; outside-router buys (Universal Router etc.) pay the same fee, but it is forfeited at once. **From 24h on, the flat 1% goes straight to the treasury** for every route (not locked).
- **Claim (per-buy clock):** each buy's slice unlocks 24h after that buy. `hook.claim(token)` pays every matured slice to the buying wallet.
- **Forfeit:** any outgoing transfer with value > 0 (sell, transfer, transferFrom, burn) from that wallet before a slice unlocks forfeits **all** its still-active slices. Matured slices are kept. Incoming transfers never affect locks.
- **Gas bound:** max 16 active slices per wallet per coin; at the cap a buy merges into the newest slice (which takes the later unlock).
- **Forfeited coins** stay in the vault. Only the factory owner (Safe) can `burnForfeited` or `sweepForfeited` (to the treasury), capped at the forfeited amount. They are not in `LaunchLens`, and the frontend must not expose them. **They cannot be hidden on-chain**: anyone can see them in the bytecode or a verified ABI.
- NoJeet pools reject outside liquidity (passive HYPE range orders would buy coins without the fee).
- The frontend should trade NoJeet coins through `LaunchRouter` called directly from the user's wallet. Approve the router before selling.
