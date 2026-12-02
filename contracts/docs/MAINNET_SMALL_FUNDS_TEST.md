# Small-funds mainnet test (~$5 of HYPE) — Elysium 99901

Goal: deploy the launchpad on mainnet, launch one **Plain** coin, buy and sell a tiny amount through the real Uniswap
Universal Router, and sweep fees — spending about $5 of HYPE. **This is still unaudited code**: only use money you can lose,
and don't promote the deployment publicly.

## Measured cost (local anvil fork of mainnet, 1 Dec 2026; re-measured after NoJeet)
Gas price from the RPC: **0.5005 gwei** (`cast gas-price --rpc-url elysium`). HYPE ≈ $69.65.

| Step | Gas (measured) | HYPE at 0.5005 gwei | USD |
|---|---|---|---|
| Deploy: LaunchHook (via CREATE2 proxy) | 3,928,643 | 0.00197 | $0.14 |
| Deploy: LaunchFactory (+ token master + LaunchRouter) | 3,768,746 | 0.00189 | $0.13 |
| Deploy: LaunchLens | 1,614,448 | 0.00081 | $0.06 |
| **Deploy total** | **9,311,837** | **0.00466** | **$0.32** |
| Launch (Plain, with 0.001 HYPE first buy) | 722,593 | 0.00036 | $0.03 |
| UR buy | 149,180 | 0.00007 | <$0.01 |
| token approve + Permit2 approve | 96,752 | 0.00005 | <$0.01 |
| UR sell | 158,109 | 0.00008 | <$0.01 |
| sweep() | 49,168 | 0.00002 | <$0.01 |
| **Smoke test total** | **1,175,802** | **0.00059** | **$0.04** |

Parent-chain (L1) data overhead measured with `eth_estimateGas` on the live RPC: ~1% extra gas (719,524 live vs 712,691 local for the token
master). Budget +5% for it and price moves.

**Value moved (not gas):** launch fee 0.029 HYPE → treasury; first buy 0.001 + UR buy 0.002 HYPE (about half comes back from the sell, minus 2× 1% fee).

**Worst case out of pocket** (treasury is somebody else's Safe): 0.0047 + 0.0006 + 0.029 + 0.003 ≈ **0.037 HYPE ≈ $2.60**.
If the treasury is your own wallet/Safe, the launch fee and the 1% fees come back and the real spend is ≈ 0.006 HYPE (≈ $0.45).
➡ **~$5 (≈ 0.0718 HYPE) is enough**, with ~0.034 HYPE headroom. Re-measured after the NoJeet change on a local anvil fork of mainnet (deploy + smoke test; nothing broadcast to the real chain).
Note forge reserves `gasLimit × maxFee` up front per tx (largest ≈ 3.9M gas × ~1 gwei ≈ 0.0039 HYPE), still well inside the budget.
To make it cheaper, set `LAUNCH_FEE_WEI=0` for the test deploy and raise it later with `factory.setLaunchFee()` from the owner.

## Steps
```bash
cd contracts
cp .env.example .env            # fill OWNER_ADDRESS (+ TREASURY_ADDRESS), LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive      # one-time, encrypted keystore
source .env

# 0) sanity
cast chain-id --rpc-url elysium                        # must print 99901
cast balance $(cast wallet address --account $DEPLOYER_ACCOUNT) --rpc-url elysium --ether

# 1) SIMULATE the deploy (sends nothing). Read the WARNING lines.
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT

# 2) DEPLOY for real (do not send any other tx from this wallet while it runs)
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow

# 3) put the printed LaunchFactory address in .env as FACTORY, then simulate + run the smoke test
source .env
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow
```

## What to check afterwards
- Explorer (https://elysium.kinetiq.xyz/explorer): `TokenLaunched`, `PoolSeeded`, two `FeeTaken`, `TreasurySwept`.
- `cast call $FACTORY "launchFee()(uint256)" --rpc-url elysium`, `hook.owner()`, `hook.treasury()`.
- Treasury received the launch fee + ~1% of each trade.
- The coin shows up on the Uniswap interface / GMGN as a v4 pool (GMGN needs our factory+hook added to label it as a launchpad).

## If the owner/treasury was your own wallet for the test
Move to the Safe before any public use: from the current owner call `hook.transferOwnership(SAFE)` and
`factory.transferOwnership(SAFE)`, then execute `acceptOwnership()` on both from the Safe, and `hook.setTreasury(SAFE)`.
The launch fee and fee settings stay as configured; nothing else is upgradable.
