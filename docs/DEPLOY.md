# Deploy Vouch on Elysium mainnet

This is the mainnet deploy for chain id `99901`. The script is [`contracts/script/DeployLaunchpad.s.sol`](../contracts/script/DeployLaunchpad.s.sol). It checks the chain and the Uniswap v4 addresses, mines the hook salt, then deploys the hook, the factory (which deploys the token master and `LaunchRouter`), and the lens.

Run every `forge` and `cast` command below from the `contracts/` directory. Do not commit `.env`. Do not put a private key or a seed phrase in a file in this repo, or paste one into a chat.

Nothing in the repo is deployed until you add `--broadcast`. The simulate step sends no transaction.

Measured costs and the smoke test checklist are in [`contracts/docs/MAINNET_SMALL_FUNDS_TEST.md`](../contracts/docs/MAINNET_SMALL_FUNDS_TEST.md). Address checks from 1 December 2026 are in [`contracts/docs/ADDRESS_VERIFICATION.md`](../contracts/docs/ADDRESS_VERIFICATION.md).

## 1. Install Foundry

Foundry is the toolchain that provides `forge` and `cast`.

```bash
curl -L https://foundry.paradigm.xyz | bash
foundryup
```

Open a new terminal, or add Foundry to your `PATH` the way the installer prints, then check:

```bash
forge --version
cast --version
```

## 2. Create a deployer wallet and fund it

Use a new wallet that has never sent a transaction. The script predicts `LaunchFactory` from the deployer's nonce. Another transaction from that wallet during the deploy makes the factory constructor revert.

Create a key and import it into Foundry's encrypted keystore. `cast wallet import` asks for the key on the prompt. That is the path in `.env.example`. Leave `DEPLOYER_PRIVATE_KEY` commented out.

```bash
cd contracts
cast wallet new
cast wallet import elysium-deployer --interactive
```

`cast wallet new` prints an address and a private key in your terminal. Copy the key only into the import prompt. Do not write it into `.env`, do not save it next to the repo, and do not paste it into a chat. You will type the keystore password when the deploy runs.

Send about **0.04 HYPE** to that address on Elysium mainnet. [`contracts/docs/MAINNET_SMALL_FUNDS_TEST.md`](../contracts/docs/MAINNET_SMALL_FUNDS_TEST.md) measured a worst case of about **0.037 HYPE** when the treasury is a different Safe (deploy gas, smoke-test gas, the 0.029 HYPE launch fee, and the tiny buy). If the treasury is your own wallet, the launch fee comes back and the spend is smaller. The same note says about 0.0718 HYPE (~$5 at the note's reference price) covers the test with headroom.

## 3. Fill in `.env`

```bash
cd contracts
cp .env.example .env
```

Edit `.env` with your editor. Set these:

| Variable | What to put |
| --- | --- |
| `OWNER_ADDRESS` | The Gnosis Safe that will own `LaunchHook` and `LaunchFactory`. The script warns if this is an EOA. It does not refuse. |
| `TREASURY_ADDRESS` | The address that receives launch fees and swept swap fees. If you leave it empty, the script uses `OWNER_ADDRESS`. |
| `LAUNCH_FEE_WEI` | Launch fee in HYPE wei. The example is `29000000000000000` (0.029 HYPE). The hard cap is 0.5 HYPE. `0` means free launches. |
| `OPENING_TICK` | Optional. The example is `169800` (a multiple of 200). |
| `DEPLOYER_ACCOUNT` | `elysium-deployer`, the name you imported. |

`ELYSIUM_RPC_URL` in the example is `https://rpc.elysium.kinetiq.xyz`. `--rpc-url elysium` uses that same URL from `foundry.toml`.

Do not fill `DEPLOYER_PRIVATE_KEY`. Load the file so the shell can see `DEPLOYER_ACCOUNT`:

```bash
source .env
```

## 4. Check the wallet before you simulate

```bash
cast chain-id --rpc-url elysium
cast balance $(cast wallet address --account $DEPLOYER_ACCOUNT) --rpc-url elysium --ether
```

`cast chain-id` must print `99901`. The balance must cover the deploy. You can read a balance before the keystore password prompt by passing the address you funded instead of the `cast wallet address` command.

## 5. Simulate

This sends nothing. Read the `preflight:` lines and any `WARNING:` lines.

```bash
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
```

A clean simulate logs `preflight: Uniswap v4 addresses OK` and, for a Safe, `preflight: OWNER_ADDRESS looks like a Safe`. An EOA owner or treasury is a warning, not a revert. The script then prints the addresses it would deploy.

## 6. Broadcast

Do not send any other transaction from the deployer wallet until this command has finished. The hook transaction uses the deployer's current nonce. The factory is created at the next nonce. The lens uses the nonce after that. A transfer, or a second deploy, in the middle changes that nonce. The factory constructor then reverts with `HookMismatch`, and you do not get a factory wired to the hook.

```bash
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow
```

`--slow` waits for each transaction before sending the next one. `--account` unlocks the keystore from step 2. You will be asked for that password.

## 7. Copy the addresses into `shared/addresses.ts`

The script prints a block that starts with `=== Elysium launchpad deployed ===`. Use these lines:

| Printed label | Field in `shared/addresses.ts` |
| --- | --- |
| `LaunchFactory` | `launchFactory` |
| `LaunchHook` | `launchHook` |
| `LaunchToken master` | `launchTokenMaster` |
| `LaunchLens` | `launchLens` |

The script does not print `LaunchRouter`. The factory stores it. After the deploy is mined:

```bash
cast call <FACTORY> "router()(address)" --rpc-url elysium
```

Put that address in `launchRouter`.

Foundry also writes [`contracts/broadcast/DeployLaunchpad.s.sol/99901/run-latest.json`](../contracts/broadcast/DeployLaunchpad.s.sol/99901/run-latest.json). `broadcast/` is gitignored. The console lines above are the ones the script is written to print. The Uniswap v4 addresses already in `shared/addresses.ts` stay as they are. Only the five Vouch fields change, and only after a real deploy. They are the zero address in the repo on purpose.

The web app reads only that file. Buys, sells, launch, and claim stay unsigned while those fields are zero.

## 8. Small-funds smoke test

Follow [`contracts/docs/MAINNET_SMALL_FUNDS_TEST.md`](../contracts/docs/MAINNET_SMALL_FUNDS_TEST.md). In short, put the printed factory address in `.env` as `FACTORY`, then from `contracts/`:

```bash
source .env
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow
```

The first command simulates. The second launches one Plain coin, buys and sells a tiny amount through the Universal Router, and sweeps fees. Defaults from the script and `.env.example`: `FIRST_BUY_WEI` 0.001 HYPE, `BUY_WEI` 0.002 HYPE, `SELL_BPS` 5000, `SLIPPAGE_BPS` 300, `DO_SWEEP` true. The wallet must hold more than `launchFee + FIRST_BUY_WEI + BUY_WEI`, or the script reverts with `wallet balance below launchFee + FIRST_BUY_WEI + BUY_WEI`.

If you used your own wallet as owner and treasury for this test, the small-funds doc says to move both to the Safe before any public use: from the current owner, `hook.transferOwnership(SAFE)` and `factory.transferOwnership(SAFE)`, then `acceptOwnership()` on both from the Safe, and `hook.setTreasury(SAFE)`.

## If a pre-flight check reverts

The script stops before it sends the deploy when a check in `contracts/script/utils/Preflight.sol` or `DeployBase.sol` fails. Fix the cause and simulate again. Do not add `--broadcast` while simulate reverts.

| Revert text | What it means | What to do |
| --- | --- | --- |
| `PREFLIGHT: chainid != 99901 (Elysium mainnet)` | The RPC is not Elysium mainnet. | Use `--rpc-url elysium`. `cast chain-id --rpc-url elysium` must print `99901`. |
| `PREFLIGHT: no code at PoolManager` (or `PositionManager`, `V4Quoter`, `StateView`, `UniversalRouter`, `Permit2`, `CREATE2 deployer proxy`) | That address has no contract on the chain you reached. | You are on the wrong network, or the RPC did not return mainnet state. There is no `POOL_MANAGER` override on this script. |
| `PREFLIGHT: POOL_MANAGER override not allowed on mainnet` | `POOL_MANAGER` is set in the environment and it is not the mainnet PoolManager in `LaunchpadConfig`. | Unset `POOL_MANAGER` for the mainnet deploy. That variable is only for `script/testnet/DeployTestnet.s.sol`. |
| `PREFLIGHT: PositionManager.poolManager() mismatch` (same pattern for `Quoter`, `StateView`, `UniversalRouter`) | The v4 contract at the configured address does not point at the expected PoolManager. | Same as "no code": wrong chain or wrong RPC. Do not edit the addresses in `script/utils/LaunchpadDeployer.sol` to force a match. |
| `PREFLIGHT: PositionManager.permit2() mismatch` | PositionManager is not wired to the Permit2 address in `LaunchpadConfig`. | Wrong chain or wrong RPC. |
| `PREFLIGHT: poolManager() call failed` | A v4 address did not return a pool manager. | Wrong chain, or the address has code that is not the expected contract. |
| `PREFLIGHT: PoolManager has no code` | `DeployBase` checked the PoolManager it is about to use. | Same RPC fix. On mainnet that address is fixed. |
| `PREFLIGHT: OWNER_ADDRESS is not set` | `OWNER_ADDRESS` is missing or zero. | Set it in `contracts/.env` to the Safe. Run `source .env` from `contracts/` so this shell sees it. Forge also reads `contracts/.env` when the script runs from that directory. |
| `PREFLIGHT: TREASURY_ADDRESS is not set` | Treasury resolved to the zero address. | Set `TREASURY_ADDRESS`, or set `OWNER_ADDRESS` and leave treasury empty so it defaults to the owner. |
| `PREFLIGHT: LAUNCH_FEE_WEI above the 0.5 HYPE cap` | `LAUNCH_FEE_WEI` is greater than `0.5 ether`. | Use a value up to `500000000000000000`, or the example `29000000000000000`. |
| `hook address mismatch` or `hook flags` | The deployed hook address did not match the mined salt or the flag bits `0x28EC`. | Stop. Do not broadcast again until you know why. The miner is `contracts/script/utils/HookMiner.sol`. |
| `factory address mismatch` or factory constructor `HookMismatch` | The factory was not created at the nonce the hook was given. | Another transaction from the deployer landed in between. Wait until no other transaction is in flight, and run the script again only when that wallet's next nonce is the one the script reads at the start. See the warning in step 6. |
| `wiring` | Hook and factory owners or the hook's factory pointer did not match after deploy. | Treat the run as failed. Read the three transactions before you try again. |

Warnings you can see on a simulate that still finishes:

| Warning | Meaning |
| --- | --- |
| `WARNING: OWNER_ADDRESS is an EOA, not a Gnosis Safe` | The owner is a normal wallet. Fine for a smoke test you can afford to lose. Move ownership to a Safe before public use (step 8). The same line exists for `TREASURY_ADDRESS`. |
| `WARNING: OWNER_ADDRESS Safe threshold is 1` | The contract looks like a Safe, but only one signer is required. The note in `.env.example` asks for 2-of-3 or more. |
| `WARNING: OWNER_ADDRESS is a contract but not a Gnosis Safe` | `getThreshold()` failed. It is a contract, and it did not answer like a Safe. |
| `WARNING: PoolManager.protocolFeeController is set` | Uniswap's PoolManager has a protocol-fee controller. The deploy still proceeds. |

`wallet balance below launchFee + FIRST_BUY_WEI + BUY_WEI` comes from the smoke test, not from the deploy script. Fund the deployer or lower those `.env` amounts, then simulate `MainnetSmokeTest` again.

Testnet (`99801`) is a different script: `forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT`, and it needs `POOL_MANAGER`. The testnet addresses are not verified. This page is the mainnet path.
