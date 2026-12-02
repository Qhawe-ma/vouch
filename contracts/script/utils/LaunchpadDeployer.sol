// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Hooks} from "v4-core/libraries/Hooks.sol";

/// @notice Elysium MAINNET (chain 99901) configuration. Mainnet is the default target.
/// @dev Every address below was verified on-chain on 1 Dec 2026 (code present, cross-links to the PoolManager)
///      and matches Uniswap's official v4 deployments page ("Elysium: 99901").
library LaunchpadConfig {
    uint256 internal constant MAINNET_CHAIN_ID = 99901;
    uint256 internal constant TESTNET_CHAIN_ID = 99801;
    string internal constant MAINNET_RPC = "https://rpc.elysium.kinetiq.xyz";

    /// @dev beforeInitialize | beforeAddLiquidity | beforeSwap | afterSwap | beforeDonate
    ///      | beforeSwapReturnDelta | afterSwapReturnDelta  == 0x28EC
    uint160 internal constant HOOK_FLAGS = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
        | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG;

    // Uniswap v4 on Elysium mainnet 99901
    address internal constant POOL_MANAGER = 0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1;
    address internal constant POSITION_MANAGER = 0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518;
    address internal constant QUOTER = 0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5;
    address internal constant STATE_VIEW = 0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE;
    address internal constant UNIVERSAL_ROUTER = 0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a; // 2.2.0
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    int24 internal constant DEFAULT_OPENING_TICK = 169_800; // ~42 HYPE FDV on 1B tokens
    uint256 internal constant DEFAULT_LAUNCH_FEE = 0.029 ether; // ~$2 at ~$69 / HYPE
}
