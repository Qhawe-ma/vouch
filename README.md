# Vouch

Vouch is a token platform on Kinetiq Elysium mainnet (chain id `99901`, gas in native HYPE) using Uniswap v4. The product name is Vouch. Contract names (`LaunchToken`, `LaunchFactory`, `LaunchHook`, `LaunchRouter`, `LaunchLens`) stay as code names.

A launch sends the whole 1,000,000,000 supply into a one-sided Uniswap v4 range. There is no bonding curve and no migration. Nothing in this repo is deployed. The internal review is [`contracts/AUDIT.md`](contracts/AUDIT.md). It is not a professional audit.

- [How it works](docs/HOW_IT_WORKS.md)
- [Deploy](docs/DEPLOY.md)

## Layout

```
contracts/   Foundry project (src, test, script, docs, AUDIT.md)
web/         Next.js app
shared/      ABIs, addresses, constants, coin-fee formula
indexer/     placeholder (indexer and backend come later)
deploy/      pointers to the deploy script, the smoke test, and shared/addresses.ts
docs/        platform plan, design plan, how it works, deploy steps
```

Foundry libraries are git submodules under `contracts/lib`:

| Library | Commit |
| --- | --- |
| openzeppelin-contracts v5.7.0 | `cab19933c33c2ad1d4c7a84864a3601dddfd16f3` |
| v4-core v4.0.0 | `e50237c43811bd9b526eff40f26772152a42daba` |
| v4-periphery | `c6e4754dab11bd38c6f08ac51c3c868569e93d64` |
| forge-std | `15b2df92a05d4d2f76a06653872fefb287e0e01c` |

Clone with `git clone --recurse-submodules`. Remappings in `contracts/remappings.txt` point at `contracts/lib`.

## Tests

```bash
cd contracts
forge build
forge test                       # forks https://rpc.elysium.kinetiq.xyz (real PoolManager); falls back to a local PoolManager
USE_FORK=false forge test        # local PoolManager (fast)
FOUNDRY_PROFILE=deep USE_FORK=false forge test   # 5000 fuzz runs, 256x100 invariant
```

Solc 0.8.26, EVM cancun.

## Web app

```bash
cd web
npm install
npm run dev -- --port 4317 --hostname 0.0.0.0
```

`npm run build` typechecks and builds the production bundle. `npm start` serves that build.

The app imports `shared/` as `@shared/*` (`web/tsconfig.json` maps that to `../shared/*`). Listings stay on sample data until `shared/addresses.ts` has the deployed Vouch addresses. LaunchLens has no function that lists coins. `burnForfeited` and `sweepForfeited` are owner-only and no page calls them.

Wallet connection uses the injected browser wallet and asks it to switch to chain 99901. RPC: `https://rpc.elysium.kinetiq.xyz`. Explorer: `https://elysium.kinetiq.xyz/explorer`.

## Deploy

Do this from `contracts/`. Do not commit `.env`. Full steps: [`docs/DEPLOY.md`](docs/DEPLOY.md).

```bash
cp .env.example .env && $EDITOR .env      # OWNER_ADDRESS, TREASURY_ADDRESS, LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive
source .env
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT                     # simulate
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow  # deploy
```

Small-funds test plan and measured costs: [`contracts/docs/MAINNET_SMALL_FUNDS_TEST.md`](contracts/docs/MAINNET_SMALL_FUNDS_TEST.md).
Verified addresses: [`contracts/docs/ADDRESS_VERIFICATION.md`](contracts/docs/ADDRESS_VERIFICATION.md).
Do not send any other tx from the deployer wallet while the deploy runs (the factory address is predicted from the nonce; a mismatch reverts safely).

Copy the deployed addresses into [`shared/addresses.ts`](shared/addresses.ts).

Testnet (secondary): `forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT` with `POOL_MANAGER` set.
