# How Vouch works

Vouch launches a coin on Kinetiq Elysium mainnet (chain id `99901`). Gas is native HYPE. The market is a Uniswap v4 pool. The product name is Vouch. The contracts keep the names `LaunchFactory`, `LaunchToken`, `LaunchHook`, `LaunchRouter`, and `LaunchLens`.

There is no bonding curve and no second pool to migrate into. The pool a coin launches into is the pool it trades in. The whole supply starts as a one-sided token position. Buyers' HYPE is what fills that position.

This page describes the contracts and the web app as they are. The internal review is [`contracts/AUDIT.md`](../contracts/AUDIT.md). It is not a professional audit.

```mermaid
flowchart TD
  wallet[Wallet]
  factory[LaunchFactory]
  token[LaunchToken clone]
  hook[LaunchHook]
  router[LaunchRouter]
  pm[Uniswap v4 PoolManager]
  treasury[Treasury]
  lens[LaunchLens]
  app[Web app]

  wallet -->|"launch fee + optional first buy"| factory
  factory -->|"clone, mint 1B once"| token
  factory -->|"register, then seed"| hook
  factory --> pm
  factory -->|"launch fee"| treasury
  wallet -->|"buyExactIn / sellExactIn"| router
  router --> pm
  pm -->|"hook callbacks"| hook
  hook -->|"1% HYPE fee, sweep()"| treasury
  lens -->|"read-only"| factory
  lens -->|"read-only"| hook
  app -->|"shared ABIs + addresses"| factory
  app -->|"shared ABIs + addresses"| router
  app -->|"claim"| hook
  app -->|"getTokenInfo / getWalletLocks"| lens
```

## The five contracts

They live in `contracts/src/`. Shared numbers (supply, tick spacing, fee units, opening-tick checks) live in `contracts/src/libraries/LaunchConstants.sol`.

| Contract | Role |
| --- | --- |
| `LaunchFactory` | One transaction to launch. Takes the launch fee, clones the token, registers the pool, initializes it, seeds it, and can do a first buy. Also deploys `LaunchRouter`. |
| `LaunchToken` | The ERC-20 master. Every coin is a clone of it. Fixed supply, minted once to the hook. |
| `LaunchHook` | The Uniswap v4 hook on every Vouch pool. Holds the seed, takes fees, and (in No-jeet mode) holds the coin-fee vault. |
| `LaunchRouter` | The buy and sell path the web app uses. The buyer is always the wallet that calls it. |
| `LaunchLens` | Read-only views for price, seed size, graduation progress, and No-jeet locks. It holds no funds and cannot change anything. |

### LaunchToken

`LaunchToken` is an OpenZeppelin ERC-20 used as an EIP-1167 master. The factory deploys the master. Each launch clones it.

- Supply is 1,000,000,000 tokens, 18 decimals. `initialize` mints that supply once, to the hook.
- Name (1–64 bytes), symbol (1–16 bytes), and metadata URI (up to 512 bytes, empty allowed) are set once.
- The master itself is locked in its constructor and cannot be initialized. Only the factory can initialize a clone.
- There is no owner, no second mint, no tax, no pause, and no blacklist on the token.
- A holder can `burn` their own tokens. Nobody can burn tokens they do not hold.
- In No-jeet mode the hook can set `lockedUntil` on a wallet. A transfer out of that wallet with value greater than 0 notifies the hook. The transfer still goes through. Incoming transfers do not notify the hook.

### LaunchFactory

`launch(name, symbol, uri, salt, firstBuyMinOut, mode)` is payable. `mode` is `Plain` (0) or `NoJeet` (1).

In that one transaction the factory:

1. Checks `msg.value` is at least the launch fee. New launches revert while the factory is paused.
2. Clones the token with salt `keccak256(creator, salt)`, so another wallet cannot take the address you predicted. It initializes the clone and mints 1,000,000,000 tokens to the hook.
3. Asks the hook to `register` the pool, calls `PoolManager.initialize` at the opening tick, then asks the hook to `seed`.
4. Sends the launch fee in HYPE to the hook's treasury.
5. If you sent more than the fee, spends the extra as a first buy for you and refunds anything unspent. `firstBuyMinOut` is the minimum tokens you accept from that buy. In No-jeet mode the first buy's coin fee is locked for you, the same way a router buy is.

It emits `TokenLaunchMode`, then `TokenLaunched`.

The pool key is fixed: `currency0` is native HYPE (`address(0)`), `currency1` is the coin, the fee flag is the Uniswap dynamic-fee flag (the pool LP fee stays 0), tick spacing is 200, and the hook is `LaunchHook`.

The opening tick is chosen at deploy time (`OPENING_TICK`, default `169800`). It must be a multiple of 200 and pass `LaunchConstants.validateOpeningTick`. The default is about a 42 HYPE fully diluted value on 1,000,000,000 tokens.

The factory's constructor also deploys `LaunchRouter`. The hook already computed that router's address from the factory address. If it does not match, deployment reverts with `HookMismatch`.

### LaunchHook

The hook address is mined with CREATE2 so its permission bits are `0x28EC` (`beforeInitialize`, `beforeAddLiquidity`, `beforeSwap`, `afterSwap`, `beforeDonate`, and both swap return-delta flags).

On each pool it:

- Allows `initialize` only from the factory, and only for a pool the factory just registered, at the opening price.
- Seeds one position from tick `-887200` to the opening tick. The price starts on the top of that range, so the position holds tokens and no HYPE. The hook owns that position. There is no function that removes it. Rounding dust from the seed is burned.
- Takes the platform HYPE fee on buys and sells (next section).
- Blocks donations.
- Blocks sells that would move the price above the opening price. The seed has no liquidity above that tick.
- After the seed is in, Plain pools can take more liquidity. No-jeet pools reject any other liquidity (`OutsideLiquidityDisabled`).
- Emits `Graduated` once, when the tick is at or below the graduation tick. That is cosmetic (below).

Buys are HYPE in, coin out. In this pool, a buy moves the tick down. Sells move it up, and they stop at the opening price.

### LaunchRouter

`LaunchRouter` is a native-HYPE router for coins this hook has registered and seeded. It does not keep funds between calls.

| Call | What you send | What you get |
| --- | --- | --- |
| `buyExactIn(token, minTokensOut, deadline)` | exactly `msg.value` HYPE, gross of the 1% HYPE fee | at least `minTokensOut` coins |
| `buyExactOut(token, tokensOut, deadline)` | at most `msg.value` HYPE | exactly `tokensOut` coins, net of any No-jeet coin fee; leftover HYPE is refunded |
| `sellExactIn(token, tokensIn, minHypeOut, deadline)` | up to `tokensIn` coins (fewer if the price would pass the opening) | at least `minHypeOut` HYPE, net of the 1% fee |
| `sellExactOut(token, hypeOut, maxTokensIn, deadline)` | at most `maxTokensIn` coins | exactly `hypeOut` HYPE net |

Every call has a deadline. The buyer and the seller are `msg.sender`. On a buy, the router passes that address to the hook in `hookData` and delivers the coins to the same wallet. That is the only route, besides the factory's own first buy, whose No-jeet coin fee is locked for the buyer. A sell needs an ERC-20 approval for the router first. The router pulls the coins with `transferFrom`.

Plain pools ignore `hookData`. The same four calls work for them.

### LaunchLens

`LaunchLens` is constructed with the factory and reads the factory, the hook, and the PoolManager. It has no admin functions.

`getTokenInfo(token)` returns name, symbol, URI, creator, price, HYPE market cap, seed HYPE, seed tokens, whether the pool is No-jeet, the current coin-fee rate, coins sitting in the lock vault, and graduation progress. An unknown token comes back as an empty struct.

`getWalletLocks(token, wallet)` returns active locked coins, coins you can claim now, the next and last unlock times, and how many slices are still active. Plain coins return zeros.

`globals()` returns treasury, swap fee, un-swept HYPE fees, launch fee, whether new launches are paused, launch count, and the opening tick.

`buyFee` and `sellFee` return the platform HYPE fee for an exact-in size at the current rate.

There is no function that lists coins. Forfeited coins are not in these views.

## What happens on launch

You call `LaunchFactory.launch` and send HYPE.

The launch fee is an amount of HYPE stored on the factory, not a dollar price. The default in `.env.example` is `LAUNCH_FEE_WEI=29000000000000000` (0.029 HYPE). The hard cap is 0.5 HYPE. The fee is anti-spam and platform revenue. It goes straight to the treasury. Set `LAUNCH_FEE_WEI=0` and launches are free until the owner changes it.

The rest of the call creates the clone, registers the pool, initializes Uniswap v4 at the opening tick, and seeds the full supply as a token-only position. The creator does not have to supply HYPE as liquidity.

Any HYPE above the launch fee is an optional first buy in the same transaction. It pays the normal swap fee. If the tokens out are below `firstBuyMinOut`, the whole launch reverts. Extra HYPE that the swap does not spend is refunded.

The web launch form calls `launch(name, symbol, "", salt, 0, mode)` with value equal to the current `launchFee()` (or 0.029 HYPE while the factory address is still zero). The URI is empty. The image stays in the browser. `firstBuyMinOut` is 0, and the form does not attach a first buy on top of the fee.

## Buying and selling

A buy spends HYPE and receives coins. A sell spends coins and receives HYPE. Both go through the PoolManager. The hook runs on the way in and the way out.

Through `LaunchRouter`:

- A buy sends HYPE as `msg.value`. `buyExactIn` spends all of it. You set `minTokensOut` so a worse price reverts.
- A sell first approves the router for the coin, then calls `sellExactIn`. You set `minHypeOut`.
- Both calls revert after `deadline`.

The hook also takes its fee on swaps that do not use `LaunchRouter` (for example Uniswap's Universal Router). On a No-jeet coin, during the first 24 hours, that outside-router coin fee is not locked for the buyer. It is forfeited at once. After 24 hours the flat 1% coin fee goes to the treasury on every route.

The smoke test buys and sells through the Universal Router on purpose. The web app does not. It calls `LaunchRouter` from the connected wallet.

## The 1% HYPE swap fee

Every buy and every sell pays a platform fee in HYPE. It starts at 10,000 pips (`1_000_000` pips = 100%), which is 1%. The owner can lower it and cannot raise it again.

On an exact-in buy the fee is that share of the gross HYPE you send, taken before the swap. On an exact-in sell the fee is that share of the HYPE the pool outputs. The hook records it as an ERC-6909 claim on native HYPE inside the PoolManager (`FeeTaken`). The coins and the HYPE in the seed are separate from this.

`sweep()` turns those claims into HYPE and sends them only to `treasury`. Anyone can call `sweep()`. Creators do not receive a share of this fee.

The No-jeet coin fee below is extra. It does not replace the 1% HYPE fee.

## Plain and No-jeet

You pick the mode in `launch(..., mode)`. Plain is the behaviour above: 1% HYPE fee, seed, no coin-fee vault.

No-jeet adds a buy fee paid in the coin. The clock is `elapsed = block.timestamp - poolCreatedAt`, stored when the pool is registered.

- Before 86,400 seconds (24 hours): `fee_bps = 5000 - (4900 * elapsed) / 86400`, integer division.
- From 24 hours on: `fee_bps = 100` (1%), and it stays there.

Whole basis points only. 5000 bps is 50%. 100 bps is 1%. One swap uses one timestamp, so one buy does not cross a boundary in the middle.

| Time since launch | Coin buy fee |
| --- | --- |
| 0 | 50.00% |
| 6 hours | 37.75% |
| 12 hours | 25.50% |
| 24 hours and after | 1.00% |

At 6 hours, a buy whose pool output is 1,000,000 coins puts 377,500 in the vault and leaves the buyer 622,500. The 1% HYPE fee is still charged on the HYPE side.

The hook does not pull coins from the buyer's wallet. It changes the swap balances: `afterSwap` when you specify the HYPE in, `beforeSwap` when you specify the coins out.

Where the skimmed coins go:

- During the first 24 hours, a buy through `LaunchRouter` or the factory's first buy locks that slice for the buyer. `hookData` is trusted only when the swap sender is the router or the factory, and the address inside it is the wallet that receives the coins.
- During the first 24 hours, any other sender pays the same coin fee and it is forfeited immediately. There is nothing to claim.
- From 24 hours on, the flat 1% is sent straight to the treasury for every route. It is not locked and cannot be claimed.

Each locked slice unlocks 24 hours after its own buy. `hook.claim(token)` pays every slice that has matured to the wallet that calls it. You claim from the wallet that bought.

If that wallet sends coins out with value greater than 0 before a slice unlocks — sell, transfer, `transferFrom`, or burn — the hook forfeits all of that wallet's still-active slices. Slices that have already matured stay claimable. Incoming transfers do not change locks. A zero-value transfer does not forfeit.

A wallet can have at most 16 active slices per coin. A further buy is merged into the newest slice, and that slice then unlocks on the new buy's clock.

Forfeited coins stay in the hook. Only the owner can `burnForfeited` or `sweepForfeited` (to the treasury), and only up to the forfeited amount. Active and claimable locks cannot be taken that way. Those two functions are not in `LaunchLens`. They are still visible on the deployed contract. No web page calls them.

No-jeet pools also reject liquidity from anyone but the hook's own seed. A range order would be a way to receive coins without the coin fee.

The coin fee applies to trades in this pool. It is enforced by the hook, not by a transfer tax on the token.

## Graduation is cosmetic

`Graduated` fires once when the tick is at least 28,200 ticks through the seed from the opening tick (`openingTick - 28200`). `1.0001^28200` is about 16.8 times the opening price. Nothing moves to another pool. The fee does not change. Trading does not stop.

`LaunchLens.graduationProgressBps` is the HYPE now in the seed divided by the HYPE the seed would hold at that 16.8× line, scaled from 0 to 10,000. It is not a dollar market cap. The hook has no "about to graduate" state. That label exists only on sample coins in the web app.

## What the owner can do

`OWNER_ADDRESS` should be a Gnosis Safe (2-of-3 or more). The treasury should be a Safe too. The deploy script only warns if either address is an EOA, a contract that is not a Safe, or a Safe whose threshold is 1. Ownership is OpenZeppelin `Ownable2Step`: the new owner must `acceptOwnership()`. `renounceOwnership` is disabled on the factory and the hook.

The owner can:

- `LaunchFactory.setLaunchFee` up to 0.5 HYPE
- `pause` and `unpause` new launches (trades on existing pools keep working)
- `LaunchHook.lowerSwapFee` (a strictly lower pip count)
- `LaunchHook.setTreasury`
- `transferOwnership` on the factory and the hook
- `burnForfeited` and `sweepForfeited` for forfeited No-jeet coins

The owner cannot remove the seed, mint more tokens, stop trading, raise the swap fee, or upgrade these contracts. They are not proxies. A later factory would be a new deployment. Coins already launched stay on the hook they were created with.

## How the web app reads and writes

`shared/` is the only address and ABI book:

| File | What it is |
| --- | --- |
| `shared/addresses.ts` | Vouch addresses (zero until a deploy) and the Uniswap v4 addresses checked on 1 December 2026 |
| `shared/abi/*.json` and `shared/abis.ts` | Foundry ABIs for the five contracts, plus the quoter function used for quotes |
| `shared/constants.ts` | Chain id `99901`, supply, fee units, name limits, No-jeet window, graduation multiple |
| `shared/fee.ts` | The same coin-fee formula as the hook, and the HYPE fee split, for display |

`web/tsconfig.json` maps `@shared/*` to `../shared/*`. Pages do not hard-code contract addresses.

Writes, from the connected wallet on chain 99901:

- Launch: `LaunchFactory.launch` (`web/src/components/LaunchForm.tsx`). While the factory address is zero, the form shows the call it would send and does not send it.
- Buy: `LaunchRouter.buyExactIn` with the HYPE amount as value (`web/src/components/TradeTicket.tsx`).
- Sell: `LaunchToken.approve` the router, then `LaunchRouter.sellExactIn`.
- Claim: `LaunchHook.claim(token)` (`web/src/components/LocksPanel.tsx`).

Reads:

- `launchFee()` on the factory, when the factory address is set.
- `V4Quoter.quoteExactInputSingle` for a real pool (`web/src/lib/quoter.ts`). The fork test checks that this quote includes the hook fee. Sample coins have no pool, so the quote is skipped and `shared/fee.ts` splits the displayed amounts the same way.
- `LaunchLens.getTokenInfo` and `getWalletLocks` in `web/src/lib/data/chain.ts`, when `shared/addresses.ts` is filled and the ABIs are marked ready.

`web/src/lib/data/index.ts` is the catalog the pages read. `LaunchLens` cannot return a list of coins, so the home page and coin pages use the sample list in `web/src/lib/data/mock.ts`. `loadCoinsFromChain` throws if something asks it for a list. WalletConnect is not wired. The connect button uses the injected browser wallet.
