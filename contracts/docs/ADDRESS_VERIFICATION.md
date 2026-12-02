# Elysium mainnet (99901) Uniswap v4 address verification — 1 Dec 2026

Checked live via `https://rpc.elysium.kinetiq.xyz` (chainId 99901, block ~14.35M) and against Uniswap's official
v4 deployments page (https://developers.uniswap.org/docs/protocols/v4/deployments, section "Elysium: 99901").

| Contract | Address | Code (bytes) | On-chain identity checks | Uniswap docs | Status |
|---|---|---|---|---|---|
| PoolManager | `0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1` | 24,009 | `owner()` = `0xA9aE0c5eb238a519b7f5Af27415eb6Dd0744Da8D` (a 7,310-byte contract, not a Safe); `protocolFeeController()` = `0x0` (no Uniswap protocol fee possible until set); every other v4 contract below points to it | listed | **Confirmed** |
| PositionManager | `0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518` | 19,965 | `poolManager()` = PoolManager ✔; `permit2()` = Permit2 ✔; `name()` = "Uniswap v4 Positions NFT"; `WETH9()` = `0xbA876237…5E81` | listed | **Confirmed** |
| V4Quoter | `0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5` | 6,118 | `poolManager()` = PoolManager ✔; fork test: quote == executed buy | listed | **Confirmed** |
| StateView | `0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE` | 3,531 | `poolManager()` = PoolManager ✔ | listed | **Confirmed** |
| Universal Router 2.2.0 | `0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a` | 23,233 | `poolManager()` = PoolManager ✔; `V4_POSITION_MANAGER()` = PositionManager ✔; fork test buy+sell with the 6-field `ExactInputSingleParams` (incl. `minHopPriceX36`) ✔ | listed (2.1.2 also listed at `0xA13f…4b45`, unused) | **Confirmed** |
| Permit2 | `0x000000000022D473030F116dDEE9F6B43aC78BA3` | 9,152 | `DOMAIN_SEPARATOR()` = `0x64ccb4b3…0330` = EIP-712("Permit2", chainId 99901, this address) recomputed locally ✔ | listed | **Confirmed** |
| CREATE2 Deployer Proxy | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | 69 | standard 69-byte deterministic deployer; used to deploy the hook (mainnet-fork dry run succeeded) | n/a (not Uniswap) | **Confirmed** |

Also seen: Safe contracts exist on Elysium (SafeProxyFactory 1.4.1 `0x4e1D…ec67`, SafeL2 1.4.1 `0x29fc…C762`, Safe 1.3.0 singletons),
so a Gnosis Safe can be used as owner/treasury. Kinetiq's own docs were not found to list Uniswap addresses; third-party pages
(Ascend docs, Bitquery, Envio indexer) list the same addresses.

These checks are automated in `script/utils/Preflight.sol` and run before every deploy/smoke-test (and in `test/Preflight.t.sol`).
