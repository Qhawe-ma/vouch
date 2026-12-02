# Vouch design plan

Written 1 December 2026, before the rebuild. The palette stays the dark render of [elysium.kinetiq.xyz/stats](https://elysium.kinetiq.xyz/stats#overview). Density is studied from [montramarkets.xyz](https://montramarkets.xyz/) and from current fintech dashboard work, including the Outcrowd financial dashboard on Dribbble. None of those products is copied.

## What the references actually do

**Kinetiq stats, dark color scheme.** The page background is `#04181C`. Cards sit a step lighter, about `#071E22`, with a hairline near `#21363A`. Numbers are `#FAFAFA` in a mono face. Labels are a cool grey around `#8B9192`. The connect button and chart line are the same cyan family, `#65C0DA` to `#8FD3E8`. Positive moves are `#3C9A87`. The header is one quiet row: mark, text links, a search field, a chain control, a cyan connect button. Under it, a tab row, then one KPI strip, then two chart cards. Nothing shouts.

**Montra.** The useful part is not the black marketing hero. It is the markets block: a title, a search, stage tabs (Top, New, About to graduate, Graduated), a count, a sort, a tight table, and a right rail of “Moving now” and “Live trades”. Trending coins are image-led cards with a name, a ticker, a figure, and a one-line spark. The header carries a lot of destinations and still reads as one bar. Mobile keeps the wordmark and connect, and lets the nav scroll.

**Dribbble fintech dashboards**, including shot 26990340. They put one large figure next to a chart, then a side panel and a short list. Radius is generous. Depth comes from a border and a soft shadow, not from glass. We take that structure for the coin page. We do not take the rainbow charts, the purple, or the icon-only left rail.

## What we will not do

- No copy of Montra’s black canvas, serif headline, ticker of other markets, or fee routes we do not have.
- No volume, holders, 24h percent, or dollar volume. The contracts and the plan do not give those, and there is no indexer.
- No bridge logic. The Bridge page is a shell.
- No owner-only burn or sweep, anywhere, including How it works.

## Palette

Locked. Do not drift back to warm paper.

| Role | Hex |
| --- | --- |
| Canvas | `#04181C` |
| Card | `#071E22` |
| Card raised | `#0C262C` |
| Line | `#1E383E` |
| Line strong | `#2A4A50` |
| Ink | `#FAFAFA` |
| Ink soft | `#D4D7D8` |
| Muted | `#8B9192` |
| Cyan | `#65C0DA` |
| Cyan bright | `#8FD3E8` |
| Cyan ink (on the button) | `#04181C` |
| Soft pill | `#112E35` |
| Positive | `#3C9A87` |

Type stays DM Sans for words and Geist Mono for prices, addresses, fees, and ages.

## Information architecture

| Path | Job |
| --- | --- |
| `/` | Find a coin. Sample catalog, filters, search, a stat strip of facts we can count, a sample activity rail. |
| `/coin/[id]` | One coin: price, chart, stats, trade, and for no-jeet the fee and locks. |
| `/launch` | Name, symbol, image, Plain or No-jeet, launch fee. |
| `/how-it-works` | The whole mechanism in plain language, with diagrams and an FAQ. |
| `/bridge` | A designed empty state. Coming soon. No logic. |

Search in the header always filters coins. From another page it goes to `/?q=`.

## Header

This is the first thing to get right. One component, every page.

**Desktop, 64px, sticky, canvas colour, 1px bottom line.**

Left to right:

1. Mark (24px) and the word Vouch, 16px medium, tracking tight. The mark is a small rising-bar tile so it stays visible on `#04181C`.
2. Four links: Coins, Launch, How it works, Bridge. 14px. Inactive is muted. Active is ink, with a 2px cyan underline sitting on the header’s bottom edge, not a pill.
3. Search, flexible, max 280px, 36px tall, radius 10px, line border, placeholder “Search coins”.
4. Chain pill: a 6px cyan dot, “Elysium”, then `99901` in mono. Not a button that changes chains by itself. The wallet sheet does the switch.
5. Wallet. Cyan fill, dark ink, radius 10px, 36px tall. Address when connected.

**Mobile, under 768px.**

The bar keeps mark, wordmark, chain dot (no word), and wallet. A menu button opens a drawer from the right, full height, canvas background, 24px padding. Inside: the search field, then the four links at 22px with 20px of vertical room, the active one with a cyan rule, then the chain line “Elysium · 99901”. Close is a text button, and the backdrop click closes it. Focus moves into the drawer. Escape closes it.

There is no second bottom bar. One nav, so the thumb target is the drawer, and the header stays the thing you recognise.

## Type scale

| Token | Size / line | Use |
| --- | --- | --- |
| Kicker | 11 / 1.2, tracking 0.08em, uppercase, muted | Labels |
| Meta | 12 / 1.4, muted, mono when numeric | Age, fee, address |
| Body | 14 / 1.5 | Prose |
| Nav | 14 / 1 | Header links |
| Title | 15 / 1.3, medium | Card names |
| Section | 20 / 1.3, medium | Block headings |
| Page | 32 / 1.15, medium, tracking -0.03em | Page title |
| Stat | 28 / 1, mono | Strip figures |

Do not set a page title larger than 32px. Montra’s display headline is theirs.

## Spacing

Base unit 4px.

- Page inset: 16px under 640px, 24px above. Content max 1180px.
- Header contents align to that same inset.
- Section gap: 24px mobile, 32px desktop.
- Card padding: 16px. Card gap in the grid: 12px mobile, 16px desktop.
- Inside a card, 8px between the name row and the progress, 12px between progress and the figures.
- Stat strip is one card, four cells, divided by the line colour. Not four separate cards.

## Card system

Radius 16px. Border 1px `#1E383E`. Background `#071E22`. A 1px inner top edge of `rgba(255,255,255,0.04)` so the card is not a flat fill. Shadow at rest: `0 10px 28px rgba(0,0,0,0.28)`.

Hover and tap, 160ms ease:

- translateY(-4px)
- border `#2C5560`
- shadow `0 18px 40px rgba(0,0,0,0.45)`
- active: translateY(-1px) scale(0.985)

`prefers-reduced-motion: reduce` removes the transform.

**Coin card contents, in this order only.**

1. Image mark, 44px, radius 12px.
2. Name (15px) and ticker (mono, muted) on one line. Mode badge on the right: “No-jeet” in the soft pill, or “Plain” in muted text.
3. Stage, 13px, ink-soft.
4. Progress bar, 4px track `#112E35`, fill `#67C2DC`, percent in mono.
5. Two figures: price in HYPE, market cap in HYPE, with the reference-rate dollar under the cap only.
6. A meta row: age from `poolCreatedAt`, and for no-jeet the live coin fee from the linear formula.

No sparkline. We do not have a trade series from an indexer. The coin page chart stays labelled sample.

## Motion

- Cards, as above.
- Drawer: 200ms, translateX from 16px and opacity. Reduced motion: appear at once.
- Sheets (wallet, trade confirm): already a centered dialog on desktop and a bottom sheet under 640px. Keep that. Radius 16px, or 18px on the top corners of the sheet.
- Fee readout on a no-jeet card updates once a second. No animation on the digit change.
- Focus ring: 2px `#67C2DC`, offset 2px.

## Components

| Component | Role |
| --- | --- |
| `Header` | The bar and the mobile drawer. Search state lives here and writes `?q=` on Coins. |
| `ChainPill` | Dot, name, id. |
| `WalletButton` | Opens the existing wallet sheet. |
| `CoinCard` | The grid item. |
| `StatStrip` | Four facts. |
| `FilterTabs` | All, New, About to graduate, Graduated, No-jeet. |
| `SampleActivity` | A short list built only from the sample coins’ launch times and current fees. Labelled sample. |
| `Sheet` | Confirm and wallet. |
| `FeeCurve` | The 50% to 1% line, used on the coin page and on How it works. |
| `Diagram` | A small labelled stack of boxes for How it works. Not an illustration library. |

## Page layouts

### Coins

Page title “Coins” and one sentence: the pool a coin launches into is its pool, and Graduated is a label at about 16.8×.

Stat strip:

- Sample coins (the length of the catalog)
- No-jeet (count)
- Graduated (count of the hook flag, which on the sample is progress at 10,000)
- Launch fee, 0.029 HYPE, marked as the plan fallback until `factory.launchFee()` can be read

Then the filter tabs and the result count. The header search is the only search field. Do not repeat a second search in the page.

Grid: 1 column under 640px, 2 from 640, 3 from 1024, 4 from 1280.

From 1100px, a 280px right column holds Sample activity. Below that width the activity sits under the grid. Each row is a sample coin: “Launched”, the name, the age, and the no-jeet fee if it has one. The heading says “Sample”. No invented trade sizes.

Empty search: “No coins match.” Loading and error stay as they are.

The About to graduate tab keeps the sentence that the contracts do not define that stage. The Graduated tab keeps the sentence that nothing migrates.

### Coin

Back link “Coins”. Identity row: mark, name, ticker, mode, stage, short address.

Price in HYPE at 32px mono. One line under it: dollars use $69.65 per HYPE, the plan’s 1 December 2026 reference.

Then a 12-column grid. The chart and the stat strip (market cap, progress, supply, seed HYPE) take 8. The trade ticket takes 4 and sticks below the header. Under 1024px the ticket follows the stats.

No-jeet continues with the fee panel (percent, bps, hours into 24h, the curve, the formula) and the lock summary from `getWalletLocks`: active, claimable now, active slices, next unlock, last unlock. The forfeit warning stays in the warm-raised panel, in ink-soft, not in red.

Plain coins get one card: no coin fee, no locks, 1% HYPE only.

### Launch

Two columns from 1024px. The form is the left card. The mode explanation is the right card. Under that, they stack, form first.

Fields keep the byte counters: name 1–64, symbol 1–16. The fee card states whether the number is `factory.launchFee()` or the 0.029 HYPE fallback. The image stays in the browser. The button is the cyan primary.

### How it works

A narrow reading column, 720px, on the canvas. No hero art.

Sections, each a card with a kicker, a heading, two or three sentences, and where it helps a diagram:

1. What Vouch is. Coins on Elysium. Gas is HYPE. One transaction launches a coin.
2. Launching. Name, symbol, image, Plain or No-jeet. Fee about $2, 0.029 HYPE in the plan, cap 0.5 HYPE. The whole 1,000,000,000 supply is minted once to the hook.
3. The pool. A one-sided Uniswap v4 range. It opens with the coins and no HYPE. Buying moves the price. There is no bonding curve and no migration. The pool it launches into is its pool.
4. Stages. Progress is seed HYPE against the seed HYPE at the 16.8× line, 0 to 10,000. Graduated is cosmetic. The hook sets it. The fee does not change. About to graduate is not in the contracts.
5. The 1% HYPE fee. On an exact-in buy it is taken from the HYPE you send, before the swap. On an exact-in sell it is taken from the HYPE the pool outputs. It starts at 1% and the treasury can only lower it. Creators do not take a share.
6. Plain and No-jeet, side by side in two cards.
7. The coin fee. Formula `fee_bps = 5000 − 4900 × elapsed / 86400` until 24 hours, then 100. The curve and the checkpoint table (0h, 1h, 6h, 12h, 24h), computed by the same function as the contracts.
8. Locks. Each buy through Vouch has its own 24-hour clock. At most 16 slices. Further buys fold into the newest.
9. Claim. `claim` pays every matured slice to that wallet.
10. Forfeit. Any sell or transfer with value above zero, before unlock, forfeits all still-locked slices. Matured slices stay.
11. After 24 hours. The flat 1% coin fee goes to the treasury. It is not locked.
12. Other routers. They pay the same coin fee. In the first 24 hours that fee is forfeited at once, because the lock is only for a buy through Vouch’s router, from the buyer’s own wallet. After 24 hours it goes to the treasury on every route. No-jeet pools refuse other people’s liquidity.
13. Safety. Internal review only. Not professionally audited. Nothing is deployed. Do not mention burn or sweep.

FAQ, six questions, the answers already in the sections: what Graduated changes, whether you can sell a no-jeet coin, what the launch fee is, why an aggregator is a bad idea, what “about to graduate” means, whether the dollar prices are live.

### Bridge

Same page title scale. One card, max 560px, left aligned.

Kicker “Coming soon”. Heading “Bridge”. Three sentences: this is where a bridge will live, it is not built, no funds move here. A row of three inert steps — choose a route, review, confirm — each marked “Not built”, so the later design has a place to land. No inputs that submit. No addresses. No amounts.

## Sample data rules

Every number on Coins that is not a contract constant is from the sample catalog, and the page says so in the existing line under the header.

Age and the no-jeet fee are computed from `poolCreatedAt` and the formula. They are not stored as a second made-up field.

The activity rail only restates those launches. It does not invent buyers, sizes, or prices beyond the coin’s own sample price.

## Build order

1. Header and drawer, on every page.
2. Card metrics, then the richer coin card and the stat strip.
3. Coins layout with the activity rail.
4. How it works.
5. Bridge shell.
6. Pass the coin and launch pages so their panels use the same radius, shadow, and type.
7. Screenshots at 1440 and 375, and the mobile drawer open.
