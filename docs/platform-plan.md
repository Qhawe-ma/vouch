# Vouch — platform build plan

**Master plan** for Vouch on Kinetiq Elysium. This document supersedes `elysium-launchpad-v1.md` as the master plan. That file remains the contract architecture reference (its details are unchanged except for a supersession note). Older hybrid / bonding-curve plans in chat are obsolete and are left as-is.

**Network:** Kinetiq Elysium mainnet `99901` (testnet `99801`, optional) · **Gas:** native HYPE · **DEX:** Uniswap v4  
**Brand:** Vouch. Contract names (`LaunchToken`, `LaunchFactory`, `LaunchHook`, `LaunchLens`, `LaunchRouter`) stay as code names.
**Status as of 1 December 2026, Africa/Johannesburg (UTC+2):** core contracts and no-jeet mode built and tested (89/89 tests pass on the Elysium mainnet fork and locally); nothing deployed; not professionally audited. The frontend is next, to be done together with Qhawe.

Related files: `/workspace/elysium-launchpad` (contracts, scripts, `AUDIT.md`), `/workspace/launchpad-docs/elysium-launchpad-v1.md`, `/workspace/montra-notes/brief.md`.

---

## 1. Current snapshot

| Item | State |
|---|---|
| Brand | Vouch |
| Core contracts (`LaunchToken`, `LaunchFactory`, `LaunchHook`, `LaunchLens`) | Built |
| No-jeet mode + `LaunchRouter` | **Done.** Built and tested; 89/89 tests pass on the Elysium mainnet fork and locally, 0 failures. Nothing deployed. Internal review covers NJ-01 to NJ-14 (`AUDIT.md`, `README.md`). Qhawe approved the as-built choices on a call on 1 December 2026 (see §2.4). |
| Tests | 89/89 passing on a fork of Elysium mainnet (and on a local PoolManager) |
| Mainnet Uniswap v4 addresses | Confirmed on-chain and against Uniswap's official list — see `docs/ADDRESS_VERIFICATION.md` |
| Mainnet deploy dry-run | Passed (local fork of mainnet; no broadcast) |
| Smoke-test script | Ready (`script/MainnetSmokeTest.s.sol`) |
| Worst-case small-funds cost | About **0.037 HYPE** (≈ $2.60 at $69.65/HYPE), under the ~$5 budget (≈ 0.0718 HYPE). Deploy itself is about **0.0047 HYPE** after no-jeet was added. Re-measured on a mainnet fork; see `docs/MAINNET_SMALL_FUNDS_TEST.md`. |
| Deployment | Nothing deployed to mainnet or testnet |
| Audit | Internal review only (`AUDIT.md`, including NJ-01 to NJ-14). A professional audit is required before public use |
| Frontend | Next, to be designed and built together with Qhawe. No frontend work has started. |

---

## 2. Smart contracts

Zero-capital launch: the whole 1B supply goes into a **token-only Uniswap v4 range** seeded at the opening tick. Buyers' HYPE becomes the liquidity. There is **no bonding curve and no migration**. The pool a coin launches into is its final pool from the first block.

### 2.1 Contracts

| Contract | Role | Status |
|---|---|---|
| `LaunchToken` | EIP-1167 master ERC-20 (OpenZeppelin). Fixed 1B supply, 18 decimals, minted once to the hook. No owner, no mint after launch, no tax, no pause, no blacklist. Holders can burn their own. Name, symbol and metadata URI (IPFS) are set once. No-jeet: the hook can flag a wallet `lockedUntil`; a value>0 outgoing transfer from a flagged wallet notifies the hook (forfeit). | Built |
| `LaunchFactory` | One-transaction launch: collect the launch fee to the treasury, clone + init the token, register, `PoolManager.initialize` at `openingTick`, seed, optional first buy, `TokenLaunched`. `launch(..., mode)` with `mode` = `Plain` or `NoJeet`, emitted in `TokenLaunchMode`. Safe can set the launch fee (cap 0.5 HYPE) and pause new launches. Deploys `LaunchRouter`. | Built |
| `LaunchHook` | v4 hook (permission flags `0x28EC`). Factory-only pool init, owns the locked seed (no remove path), 1% HYPE fee on buys and sells, `sweep()` only to the treasury, cosmetic `Graduated` at +28,200 ticks, donations blocked, sells past the opening blocked. Safe can lower (never raise) the swap fee and change the treasury. No-jeet pools: decaying coin buy fee + per-coin lock vault (see §2.4). | Built |
| `LaunchLens` | Read-only views: price, market cap in HYPE, seed HYPE/tokens, graduation progress, globals. Holds no funds. No-jeet: mode, `poolCreatedAt`, current coin fee (bps), coins locked, `getWalletLocks(token, wallet)`. | Built |
| `LaunchRouter` | Vouch router for fee-escrowed no-jeet buys. Passes the buyer's address in `hookData`. Native-HYPE `buyExactIn` / `buyExactOut` / `sellExactIn` / `sellExactOut`, with slippage limits and deadlines. The only route whose no-jeet coin fee is escrowed for the buyer. | Built |
| Gnosis Safe | Owner and treasury (2-of-3 or more). Already exists on Elysium; we do not write it. | Existing pattern |

Shared constants live in `src/libraries/LaunchConstants.sol`. The token notifies the hook through `src/interfaces/ILockNotifier.sol`. Deploy scripts: `script/DeployLaunchpad.s.sol` (mainnet default), `script/MainnetSmokeTest.s.sol`, optional `script/testnet/DeployTestnet.s.sol`.

### 2.2 Uniswap v4 setup (Elysium mainnet `99901`)

All six addresses below were checked live on 1 December 2026 (RPC `https://rpc.elysium.kinetiq.xyz`, block ~14.35M) and match Uniswap's official deployments list.

| Item | Value |
|---|---|
| PoolManager | `0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1` |
| StateView | `0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE` |
| PositionManager | `0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518` |
| V4Quoter | `0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5` |
| Universal Router 2.2.0 | `0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a` |
| Permit2 | `0x000000000022D473030F116dDEE9F6B43aC78BA3` |
| `currency0` | `address(0)` — native HYPE, no wrapping |
| `currency1` | the launched coin |
| `fee` | dynamic-fee flag; pool LP fee stays 0%. All platform fees go through the hook |
| `tickSpacing` | 200 |
| `hooks` | `LaunchHook` (CREATE2-mined so the last bits match flags `0x28EC`) |

**Seed position**
- Range: `tickLower = -887200` (lowest usable tick) to `tickUpper = openingTick`.
- The pool is initialized at `openingTick`, so the position holds **1B tokens and 0 HYPE**.
- `openingTick` must be a multiple of 200. Default `169800` opens at about 42 HYPE FDV on 1B tokens (about $2.9k at $69.65/HYPE).
- Buying moves the tick **down**. The range runs to the price limit, so it behaves like an x·y=k curve with no top.
- **"Graduated" is cosmetic only:** it fires at +28,200 ticks (\(1.0001^{28200} \approx 16.8\times\) the opening price). Nothing migrates, and the fee does not change. `LaunchLens.graduationProgressBps` is **HYPE collected in the seed ÷ HYPE the seed holds at the 16.8× line**, scaled 0–10,000 — not a dollar market cap.

### 2.3 Fees and ownership

**Two platform revenue streams, both to the treasury (a Gnosis Safe):**
- Launch fee of about **$2 in HYPE**, stored as a HYPE amount with no oracle. At $69.65/HYPE that is **0.029 HYPE** (`LAUNCH_FEE_WEI=29000000000000000`). Hard cap **0.5 HYPE**. Pure anti-spam / platform revenue.
- A **1% swap fee in HYPE** on every trade (buys and sells). Hardcoded as the maximum; the Safe can lower it, never raise it. Fees are minted as ERC-6909 native claims to the hook; `sweep()` (callable by anyone) burns the claims and sends HYPE only to the treasury.

Creators do not take a share of the swap fee in this version.

**What the Safe can do:** set the launch fee (up to the cap), lower the swap fee, pause new launches, change the treasury, transfer ownership (two-step; renounce is disabled), and burn or sweep forfeited vault tokens (`burnForfeited` / `sweepForfeited`).

**What it cannot do:** touch the seed liquidity, mint tokens, stop trading, raise fees, or upgrade contracts (no proxies). A new factory and hook can be deployed later; old coins keep trading on the old ones.

### 2.4 No-jeet mode (done, as built)

Chosen per coin at launch with a factory mode flag: **plain** or **no-jeet**. `factory.launch(name, symbol, uri, salt, firstBuyMinOut, mode)` takes `LaunchFactory.LaunchMode.Plain` or `LaunchFactory.LaunchMode.NoJeet`. The one-sided v4 range, the 1% HYPE treasury fee, and the ~$2 launch fee stay unchanged.

**Status:** built and tested. 89/89 tests pass on the Elysium mainnet fork and locally. Nothing has been deployed. Internal review: `AUDIT.md` (NJ-01 to NJ-14).

| Rule | Detail |
|---|---|
| Buy fee in the coin | Starts at **50%** at launch, comes down to **1% at 24 hours** (linear, decided, see 2.4.1), then a **flat 1%** for good. Formula: `elapsed = block.timestamp − poolCreatedAt`; for `elapsed < 86,400`, `fee_bps = 5000 − (4900 × elapsed) ÷ 86,400`; from 24h on, `fee_bps = 100`. One rate per swap (block time). Worked example at 6h: a 1,000,000-coin buy puts 377,500 in the vault and gives the buyer 622,500. This comes on top of the unchanged 1% HYPE fee. |
| How it is taken | The hook does not pull tokens from the buyer. It adjusts swap balances: `afterSwap` on exact-HYPE-in buys, `beforeSwap` on exact-coin-out buys. The skimmed coins are claimed from the PoolManager and parked in a **per-coin lock vault** the hook controls. |
| Claim | **Per-buy clock.** Each buy's locked slice unlocks 24 hours after that buy, as long as the buying wallet held the coins the whole time. `hook.claim(token)` pays every matured slice to the buying wallet. |
| Forfeit | Any outgoing transfer with value > 0 (sell, transfer, `transferFrom`, burn) from that wallet before a slice unlocks forfeits **all** of that wallet's still-locked slices, not just one. Already-matured slices are kept (claimable). Incoming transfers never affect locks. Forfeited tokens **stay in the vault**. |
| Burn / sweep of forfeited tokens | Only the factory-owner role (the contract maker, not coin deployers) can `burnForfeited` or `sweepForfeited` (to the treasury), capped at the forfeited amount. **This function cannot be hidden on-chain** — anyone can read and call any function on a deployed contract. The functions are kept out of `LaunchLens` and must not be exposed in any public client. |
| Who gets the decaying fee escrow | **Buys through `LaunchRouter`** (buyer in `hookData`) lock the coin fee for the buyer during the first 24 hours. **Outside-router trades in our pool also pay the same coin fee** — it is not a plain 1% HYPE fee only. In the first 24h that outside-router coin fee is forfeited at once (no claim); after 24h the flat 1% coin fee goes straight to the treasury for every route, including the Vouch router, and is not locked. |

**As-built choices, approved by Qhawe on a call on 1 December 2026, Africa/Johannesburg (UTC+2):**

| Choice | As built |
|---|---|
| Outside routers | Trades that skip `LaunchRouter` (for example Uniswap's Universal Router) still pay the coin fee in our pool. During the first 24h that fee is forfeited straight away; after 24h it goes to the treasury. This closes a bypass: if outside buys paid no coin fee, bots could simply skip the router. |
| Outside liquidity | No-jeet pools refuse liquidity from anyone else (`OutsideLiquidityDisabled`). Adding it would be another way to get coins without paying the fee. Plain pools are unchanged. |
| Lock cap | A wallet can hold at most **16** separate locked buys per coin. After that, a new buy merges into its newest slice, which takes the later unlock time. Without the cap, gas costs could grow without limit. |
| Forfeit scope | Selling or sending any amount (value > 0) before unlock forfeits **all** of that wallet's still-locked slices, not just one. |
| Plain `launch()` ABI | `launch()` now takes a `mode` argument for every coin, Plain included (`TokenLaunched` keeps its layout; mode is in `TokenLaunchMode`). Every coin transfer costs about **2.1k more gas** (one extra `SLOAD` of `lockedUntil[from]`), Plain coins included, because they share the token master. |

**Known limit (not a planned change):** the fee lives in the hook attached to Vouch's pool, not in the token's code, so it only applies to trades in that pool. Trades through other routers in our pool still pay the coin fee, and nobody else can add liquidity to a no-jeet pool. What the code does not stop is someone buying coins from our pool (and paying the fee), then starting a **separate pool** somewhere else and trading there without it. In the first hours that is expensive for them, because the only way to get coins is to buy through our fee first.

**Open question (offered, not decided — not a plan item):** a token-level transfer tax so the fee would follow the coin everywhere. That is a design change, and some trading apps flag coins like that. It will only be added if Qhawe wants it.

Other product notes already on the record: a 50% opening buy fee may be flagged as a honeypot by trading terminals (NJ-08); the frontend should call `LaunchRouter` directly from the user's wallet (an aggregator that calls the router becomes "the buyer", and its forwarding transfer would forfeit the lock).

### 2.4.1 Fee-decay schedule (decided: linear)

**Status:** every rule here is **decided**, and the contracts implement it. See §2.4 for the as-built rules and the 1 December 2026 approvals.

**Mechanism: continuous linear decay, worked out at the moment of each trade.**
- **The clock:** time since the pool was created. `elapsed = block.timestamp − poolCreatedAt`, where `poolCreatedAt` is the launch block's timestamp, stored by the factory when the pool is created.
- **The formula, in basis points (100 bps = 1%):**
  - from 0 to 24 hours: `fee_bps = 5000 − (4900 × elapsed) ÷ 86,400`
  - from 24 hours on: `fee_bps = 100`, a flat 1% forever
- **In plain words:** the fee starts at 50% and drops by 49% spread evenly over 86,400 seconds. That's about **2.04% less per hour**, or about **0.034% less per minute**.
- **Rounding:** whole basis points only. Integer division rounds the amount taken off down, so the fee is never under the curve by more than 0.01%, and it never drops below 1%.
- **Linear only.** It isn't stepped or tied to trade counts, so there are no step boundaries for anyone to time.

**The fee at key times:**

| Time since launch | Coin buy fee |
|---|---|
| 0 (launch block) | 50.00% |
| 1h | 47.96% |
| 2h | 45.92% |
| 3h | 43.88% |
| 4h | 41.84% |
| 6h | 37.75% |
| 8h | 33.67% |
| 12h | 25.50% |
| 16h | 17.34% |
| 18h | 13.25% |
| 20h | 9.17% |
| 23h | 3.05% |
| 24h and after | **1.00%, flat forever** |

**Worked example at exactly 6 hours:**
- 6 hours is 21,600 seconds.
- The fee is 5000 − (4900 × 21,600) ÷ 86,400 = 5000 − 1225 = 3775 bps, which is **37.75%**, not 37%.
- Checked another way: the fee drops 49% over 24 hours, so a quarter of the way through it has dropped 12.25%, and 50% − 12.25% = 37.75%.
- On a buy of 1,000,000 coins at that moment, 377,500 go into the lock vault and the buyer receives 622,500. The 1% HYPE treasury fee is charged separately on the HYPE side.

**A trade that lands as the fee changes:**
- Every swap runs at **one timestamp**, its block's time. The hook reads the fee **once** at the start of the swap and uses that rate for the whole swap, whatever its size.
- So a single buy can never cross a boundary. Every buy in the same block pays the same rate, and the next block's buys pay the next rate.
- A big buy split across several transactions pays each one at its own block's rate.

**Decided (1 Dec 2026):**
1. **Claim clock is per buy.** Each buy's locked slice unlocks 24 hours after that buy, as long as the buying wallet held the coins the whole time.
2. **After 24h the flat 1% coin fee goes straight to the treasury.** It isn't locked and can't be claimed.
3. **The clock is block time** (`block.timestamp`), measured from the pool's creation.

### 2.5 Events (for the indexer)

**Uniswap v4 (already emitted by PoolManager):** `Initialize`, `ModifyLiquidity`, `Swap`.

**Ours:**

| Contract | Event |
|---|---|
| Factory | `TokenLaunched(token, creator, poolId, name, symbol, uri, supply, openingTick, firstBuyIn, firstBuyOut)` — layout unchanged |
| Factory | `TokenLaunchMode(token, poolId, mode)` — emitted with every launch, just before `TokenLaunched` |
| Factory | `LaunchFeeUpdated(oldFee, newFee)` |
| Hook | `PoolRegistered(poolId, token, openingTick)` |
| Hook | `PoolSeeded(poolId, liquidity, tokensIn, dustBurned)` |
| Hook | `FeeTaken(poolId, isBuy, hypeAmount, fee)` |
| Hook | `Graduated(poolId)` — cosmetic 16.8× badge |
| Hook | `TreasurySwept(amount)` |
| Hook | `TreasuryUpdated(oldTreasury, newTreasury)` |
| Hook | `SwapFeeLowered(oldFeePips, newFeePips)` |
| Hook | `CoinFeeTaken(poolId, buyer, tokensBought, fee, unlockAt, escrowed)` — no-jeet; `escrowed` means locked for `buyer` until `unlockAt`, otherwise forfeited |
| Hook | `CoinFeeToTreasury(poolId, treasury, tokensBought, fee)` — the flat 1% coin fee after 24h |
| Hook | `LocksForfeited(token, wallet, amount)` |
| Hook | `LockClaimed(token, wallet, amount)` |
| Hook | `ForfeitedBurned(token, amount)` / `ForfeitedSwept(token, to, amount)` — owner-only; do not expose in public clients |
| Token | standard `Transfer` |

### 2.6 Internal review (not an audit)

`AUDIT.md` (1 December 2026) is a developer self-review, not a professional audit. Get an independent audit before public use.

**Core pass:** four medium issues were found and fixed (partial-fill overcharge, sells past the opening, salt front-running, pool-init hijack), plus several lows. Still open or acknowledged: a flash buy+sell can trigger the cosmetic `Graduated` badge in one transaction (F-13); no anti-snipe on plain mode (F-15; no-jeet is the planned mitigation); the Uniswap v4 PoolManager owner could one day turn on a protocol fee (F-16, external).

**No-jeet pass (NJ-01 to NJ-14):** one High and three Medium issues were found and fixed. NJ-01 (High): a zero-value `transferFrom` could wipe someone else's locks — `_update` now notifies only when `value != 0`. NJ-02 (Medium): hookData spoofing — the buyer is trusted only when the sender is `LaunchRouter` (or the factory's first buy). NJ-03 (Medium): outside-router / outside-LP bypass — outside-router buys pay the same coin fee, and no-jeet pools refuse outside liquidity. NJ-04 (Medium): unbounded lock lists — cap of 16 slices per wallet, with merge into the newest. The rest are Low or Info (reentrancy, timestamp edges, aggregator-as-buyer, honeypot flagging, owner burn/sweep visibility, forfeit-all rule, stale slots, stuck direct transfers, `launch()` ABI / extra transfer gas, a Slither false positive). This is still not a professional audit.

---

## 3. Indexer / backend

Nothing in this layer is built yet. A folder for it is proposed in §5 as a placeholder only; the stack is to decide with Qhawe.

| Work | What it does |
|---|---|
| Event indexer | Ingest `TokenLaunched`, `TokenLaunchMode`, `PoolSeeded`, `FeeTaken`, `Graduated`, `TreasurySwept`, PoolManager `Swap` / `Initialize` / `ModifyLiquidity`, token `Transfer`, and the no-jeet events `CoinFeeTaken`, `CoinFeeToTreasury`, `LocksForfeited`, `LockClaimed`. Key listings on the **Vouch hook**, not on any v4 pool for the token (other pools can exist). Do not expose `ForfeitedBurned` / `ForfeitedSwept` in public clients. |
| Prices and market caps | Price and FDV in HYPE (and USD using an external HYPE price). Graduation progress must use the lens formula: `graduationProgressBps` = seed HYPE collected ÷ seed HYPE at the 16.8× line, not a dollar target. Coins at the same progress can have different dollar market caps depending on the quote. |
| Lock state | Per-coin, per-buyer locked bags: amount, unlock time, still-held check, forfeited vs claimable vs claimed. |
| API | Read API for listings and per-coin data (launch metadata, price, market cap, progress, trades, lock/claim/forfeit state, treasury sweeps). |
| Metadata / IPFS | Pin and serve the metadata URI set at launch (image and attributes). |
| Terminal listing | Request that GMGN and other terminals add the Vouch factory and hook so coins are labelled as Vouch. That is not automatic. Flag the decaying no-jeet buy fee in that request so they do not treat the coins as honeypots by default. |

---

## 4. Launch / ops

The user chose **mainnet-first** with a small-funds test on chain `99901`, rather than a separate testnet round. Testnet `99801` remains available as an optional extra (`script/testnet/DeployTestnet.s.sol`); its RPC and v4 addresses have **not** been verified, and the script needs `POOL_MANAGER` set and checked.

### 4.1 Small-funds budget (~$5 of HYPE)

Measured on a mainnet fork, 1 December 2026, block ~14.35M, and re-measured after no-jeet was added. Gas price **0.5005 gwei**. HYPE ≈ **$69.65**. See `docs/MAINNET_SMALL_FUNDS_TEST.md`.

| Step | Gas (measured) | HYPE | USD |
|---|---|---|---|
| Deploy (hook via CREATE2, factory + token master + router, lens) | 9,311,837 | 0.00466 | $0.32 |
| Smoke test (launch a Plain coin with 0.001 HYPE first buy, UR buy 0.002 HYPE, approve, UR sell, sweep) | 1,175,802 | 0.00059 | $0.04 |
| Value moved: launch fee + test trades | — | 0.029 + ~0.003 | — |

**Worst case out of pocket** (treasury is someone else's Safe): about **0.037 HYPE ≈ $2.60**. If the treasury is the tester's own wallet, the launch fee and 1% fees come back and the real spend is about **0.006 HYPE ≈ $0.45**. **~$5 (≈ 0.0718 HYPE) is enough**, with about 0.034 HYPE headroom — re-verified on a local fork after no-jeet. Budget +5% for L1 data overhead and price moves. For a cheaper test, set `LAUNCH_FEE_WEI=0` and raise it later with `factory.setLaunchFee()`.

This is still unaudited code: only use money that can be lost, and do not promote a test deployment publicly. **Do not deploy without Qhawe's go-ahead.**

### 4.2 Deploy commands (mainnet `99901`)

```bash
cd elysium-launchpad
cp .env.example .env            # OWNER_ADDRESS, TREASURY_ADDRESS, LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive
source .env

cast chain-id --rpc-url elysium                        # must print 99901

# Simulate (sends nothing). Read the WARNING lines.
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT

# Deploy. Do not send any other tx from this wallet while it runs
# (the factory address is predicted from the nonce; a mismatch reverts safely).
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow

# Smoke test: put the printed LaunchFactory address in .env as FACTORY
source .env
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow
```

Pre-flight checks (`script/utils/Preflight.sol`) run before every deploy and smoke test: they revert on the wrong chain or broken v4 wiring, and warn if the owner is an EOA rather than a Safe.

Optional testnet: `forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT` with `POOL_MANAGER` set.

### 4.3 After a test deploy, before any public use

- [ ] **Blockscout source verification** on `https://elysium.kinetiq.xyz/explorer` for the hook, factory, token master, lens and router.
- [ ] Confirm `TokenLaunched`, `TokenLaunchMode`, `PoolSeeded`, `FeeTaken`, `TreasurySwept` on the explorer; check `launchFee`, `hook.owner()`, `hook.treasury()`, and that the treasury received the launch fee plus ~1% of each trade.
- [ ] **Move ownership to a Gnosis Safe** before public launch. If the $5 test used a personal wallet as owner/treasury: `hook.transferOwnership(SAFE)` and `factory.transferOwnership(SAFE)`, then `acceptOwnership()` on both from the Safe, and `hook.setTreasury(SAFE)`.
- [ ] **Professional audit** of every contract, including no-jeet and `LaunchRouter`. Required before public use. The internal review is not a substitute.
- [ ] **South African FSCA legal advice.** The FSCA treats crypto assets as financial products; take legal advice before going public.
- [ ] **Monitoring:** launches, swaps, fee sweeps, graduation events, no-jeet locks/forfeits/claims, and the PoolManager `protocolFeeController` (currently `0x0`; the PM owner `0xA9aE0c5e…Da8D` could enable a protocol fee).
- [ ] Request GMGN / terminal listing (see §3).

---

## 5. Code and file structure

This section describes how the contracts repo is organised today, and proposes how the overall Vouch codebase should be organised. **No files have been moved.** This is the plan only. Frontend and indexer folders below are placeholders, to be designed with Qhawe. Where a choice has not been discussed — including the frontend framework, the indexer stack, the monorepo root name, and tooling around packages or CI — write-up here is only a folder layout, and the choice is **to decide with Qhawe**.

### 5.1 Contracts repo as it is now

The contracts live at `/workspace/elysium-launchpad` (Foundry, solc 0.8.26, EVM cancun). Plan documents live at `/workspace/launchpad-docs`. That layout is unchanged.

```
elysium-launchpad/                 # Foundry contracts repo (exists today)
  src/
    LaunchToken.sol
    LaunchFactory.sol
    LaunchHook.sol
    LaunchLens.sol
    LaunchRouter.sol
    interfaces/
      ILockNotifier.sol
    libraries/
      LaunchConstants.sol
  script/
    DeployLaunchpad.s.sol          # primary: mainnet 99901 deploy
    MainnetSmokeTest.s.sol
    testnet/
      DeployTestnet.s.sol          # optional; testnet addresses unverified
    utils/
      DeployBase.sol
      Preflight.sol
      HookMiner.sol
      LaunchpadDeployer.sol        # verified mainnet v4 addresses and defaults
  test/
    Launchpad.t.sol                # core unit + fuzz
    NoJeet.t.sol                   # no-jeet unit + fuzz
    Invariant.t.sol
    NoJeetInvariant.t.sol
    Preflight.t.sol
    UniversalRouterFork.t.sol
    utils/
      LaunchpadTestBase.sol
  docs/
    ADDRESS_VERIFICATION.md
    MAINNET_SMALL_FUNDS_TEST.md
  README.md
  AUDIT.md                         # internal review, including NJ-01 to NJ-14
  foundry.toml
  remappings.txt
  .env.example
  lib/                             # v4-core, v4-periphery, openzeppelin-contracts, forge-std
```

Build artefacts (`out/`, `cache/`) are generated and are not source. `ALL_CONTRACTS.md` at the repo root is a concatenated source dump for reading, not a source of truth.

### 5.2 Proposed Vouch monorepo (plan only)

A single monorepo so contracts, the indexer/backend (§3), and the frontend share ABIs, addresses and deploy configs. The contracts folder is today's Foundry repo, kept as-is. The `indexer/` and `web/` folders are placeholders to be designed with Qhawe. Nothing is moved until that is agreed.

```
vouch/                             # proposed monorepo root (root name to decide with Qhawe)
  contracts/                       # today's elysium-launchpad Foundry repo, as-is
    src/
    script/
    test/
    docs/
    lib/
    foundry.toml
    README.md
    AUDIT.md
    .env.example
  indexer/                         # placeholder — to be designed with Qhawe (see §3)
  web/                             # placeholder — frontend, to be designed with Qhawe
  shared/                          # ABIs and deployed addresses, used by indexer and web
  deploy/                          # deploy configs, address books, env templates
  docs/                            # platform plan and architecture notes
```

- **Frontend framework, UI, and pages:** to decide with Qhawe. No frontend features are specified here. The next work is the frontend, to be done together.
- **Indexer / backend stack:** to decide with Qhawe. The work itself is listed in §3; this section only reserves a folder.
- **Shared ABIs and addresses:** so the frontend and indexer do not each keep a private copy. Exact format is to decide with Qhawe.
- **Deploy configs:** scripts already live under `contracts/script/`; a top-level `deploy/` folder is for shared address books and env templates once contracts are deployed. Do not deploy without Qhawe's go-ahead.

---

## 6. Build order

Status as of 1 December 2026, Africa/Johannesburg (UTC+2).

### Phase 1 — Core contracts (done)

- [x] `LaunchToken` clone master and `initialize`
- [x] `LaunchHook`: mined flags, `register` / `seed`, factory-only `beforeInitialize`, 1% HYPE fee both ways, cosmetic `Graduated`, `sweep`, no seed-remove path, `PastOpening` / `PartialFill` guards
- [x] `LaunchFactory`: launch fee, clone (salt bound to creator), pool creation, seed, first buy, events
- [x] `LaunchLens`: price, market cap, seed balances, `graduationProgressBps`
- [x] Tests on a mainnet fork and locally — 46/46 passing at the time Phase 1 landed
- [x] Internal security review and fixes (`AUDIT.md`)
- [x] Mainnet v4 address verification (`docs/ADDRESS_VERIFICATION.md`)
- [x] Mainnet deploy script, pre-flight, hook miner
- [x] Smoke-test script and small-funds cost plan (`docs/MAINNET_SMALL_FUNDS_TEST.md`)
- [x] Mainnet-fork dry-run of deploy + launch + trade

### Phase 2 — No-jeet mode (done)

Built and tested on 1 December 2026. 89/89 tests pass on the Elysium mainnet fork and locally, 0 failures. Nothing deployed. Internal review covers NJ-01 to NJ-14. Qhawe approved the as-built choices the same day (see §2.4).

- [x] Factory mode flag at launch (plain or no-jeet)
- [x] Hook skim of the decaying coin buy fee (linear 50% → 1% from the pool-creation clock over 24h, then a flat 1%; spec in 2.4.1) via swap-balance adjustment
- [x] Per-coin lock vault
- [x] 24-hour holding-period claim on the buying wallet (per-buy clock)
- [x] Forfeit on any sell or transfer out; forfeited tokens stay in the vault; any outgoing transfer before unlock forfeits all of that wallet's still-locked slices
- [x] Owner-only burn/sweep of forfeited tokens (not hideable on-chain; omit from public clients)
- [x] `LaunchRouter` that passes the buyer in `hookData`; outside-router trades in our pool also pay the coin fee (forfeited in the first 24h, to the treasury after)
- [x] No-jeet pools refuse outside liquidity
- [x] Lock cap of 16 slices per wallet, with extra buys merging into the newest
- [x] Lens / events for lock, forfeit, claim and vault-sweep state
- [x] Full test suite on the Elysium mainnet fork and locally, including fee-decay math, claims, forfeits and router vs outside-trade paths — 89/89 passing

### Next — Frontend (to be done together with Qhawe)

The contracts (Phases 1 and 2) are done. The frontend is next, to be designed and built together with Qhawe. Pages, features, and the framework are **to decide with Qhawe**. No frontend work has started. The `web/` folder in §5 is a placeholder only.

### Phase 3 — Indexer and backend (to do)

- [ ] Event indexer for launches, trades, graduation, treasury sweeps, locks, forfeits and claims
- [ ] Price, market cap and `graduationProgressBps` pipeline
- [ ] Read API for listings and per-coin data
- [ ] Metadata / IPFS pin and serve
- [ ] GMGN / terminal listing request

### Phase 4 — Launch and operations (to do)

Scripts and cost plan for the small-funds test are already written; the live mainnet steps below have not been run.

- [ ] Go-ahead, owner/treasury addresses, and a fresh deployer wallet with about 0.04 HYPE (enough for worst case ~0.037 HYPE)
- [ ] Simulate, then deploy to mainnet `99901` (do not broadcast until explicitly approved)
- [ ] Run `MainnetSmokeTest` on mainnet with a small amount
- [ ] Verify sources on Blockscout
- [ ] Move ownership and treasury to a Gnosis Safe before any public use
- [ ] Professional audit (required before public use)
- [ ] South African FSCA legal advice
- [ ] Monitoring in place
- [ ] Optional: testnet `99801` once its v4 addresses are verified

---

*This is the living master plan for Vouch. Update statuses here when work lands. Contract-level detail stays in `elysium-launchpad-v1.md` and in the repo (`README.md`, `AUDIT.md`, `docs/`).
