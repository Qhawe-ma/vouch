// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint96} from "v4-core/libraries/FixedPoint96.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

import {LaunchToken} from "./LaunchToken.sol";
import {LaunchHook} from "./LaunchHook.sol";
import {LaunchFactory} from "./LaunchFactory.sol";
import {LaunchConstants} from "./libraries/LaunchConstants.sol";

/// @title LaunchLens
/// @notice Read-only views for the frontend and indexers. Holds no funds and has no state-changing functions.
contract LaunchLens {
    using StateLibrary for IPoolManager;

    IPoolManager public immutable poolManager;
    LaunchHook public immutable hook;
    LaunchFactory public immutable factory;

    struct TokenInfo {
        address token;
        PoolId poolId;
        address creator;
        string name;
        string symbol;
        string uri;
        uint256 totalSupply;
        uint160 sqrtPriceX96;
        int24 tick;
        int24 openingTick;
        int24 graduationTick;
        uint128 activeLiquidity;
        /// HYPE wei per 1e18 token base units (i.e. per whole token)
        uint256 priceHypePerToken;
        /// fully diluted value in HYPE wei (totalSupply * price)
        uint256 marketCapHype;
        /// HYPE (wei) and tokens held by the locked seed position at the current price
        uint256 seedHype;
        uint256 seedTokens;
        /// HYPE the seed holds exactly at the 16.8x line
        uint256 seedHypeAtGraduation;
        /// 0..10000; Montra-style progress = HYPE collected / HYPE at the graduation line
        uint256 graduationProgressBps;
        bool graduated;
        /// NoJeet mode (decaying coin buy fee, locked per buyer for 24h of holding)
        bool noJeet;
        uint64 poolCreatedAt;
        /// current NoJeet coin buy fee in basis points (5000 = 50%); 0 for Plain coins
        uint256 coinFeeBps;
        /// coins the vault currently holds in active + claimable locks
        uint256 lockedInVault;
    }

    struct WalletLocks {
        uint256 active;
        uint256 claimableNow;
        uint64 nextUnlockAt;
        uint64 lastUnlockAt;
        uint256 activeSlices;
    }

    struct Globals {
        address treasury;
        uint24 swapFeePips;
        uint256 pendingTreasury;
        uint256 launchFee;
        uint256 maxLaunchFee;
        bool launchesPaused;
        uint256 launchCount;
        int24 openingTick;
    }

    constructor(LaunchFactory _factory) {
        factory = _factory;
        hook = _factory.hook();
        poolManager = _factory.poolManager();
    }

    function globals() external view returns (Globals memory g) {
        g.treasury = hook.treasury();
        g.swapFeePips = hook.swapFeePips();
        g.pendingTreasury = hook.pendingTreasury();
        g.launchFee = factory.launchFee();
        g.maxLaunchFee = factory.MAX_LAUNCH_FEE();
        g.launchesPaused = factory.paused();
        g.launchCount = factory.launchCount();
        g.openingTick = factory.openingTick();
    }

    function getTokenInfo(address token) external view returns (TokenInfo memory info) {
        PoolId id = hook.poolIdOf(token);
        LaunchHook.PoolState memory s = hook.poolState(id);
        if (!s.registered) return info; // unknown token => empty struct

        info.token = token;
        info.poolId = id;
        info.creator = factory.creatorOf(token);
        info.name = LaunchToken(token).name();
        info.symbol = LaunchToken(token).symbol();
        info.uri = LaunchToken(token).metadataURI();
        info.totalSupply = LaunchToken(token).totalSupply();
        (info.sqrtPriceX96, info.tick,,) = poolManager.getSlot0(id);
        info.activeLiquidity = poolManager.getLiquidity(id);
        info.openingTick = s.openingTick;
        info.graduationTick = s.graduationTick;
        info.graduated = s.graduated;
        info.noJeet = s.noJeet;
        info.poolCreatedAt = s.poolCreatedAt;
        info.coinFeeBps = hook.coinFeeBps(id);
        info.lockedInVault = hook.lockedTotal(token);

        info.priceHypePerToken = hypePerToken(info.sqrtPriceX96);
        info.marketCapHype = FullMath.mulDiv(
            FullMath.mulDiv(info.totalSupply, FixedPoint96.Q96, info.sqrtPriceX96), FixedPoint96.Q96, info.sqrtPriceX96
        );

        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(LaunchConstants.SEED_TICK_LOWER);
        uint160 sqrtOpen = s.openingSqrtPriceX96;
        uint160 sqrtGrad = TickMath.getSqrtPriceAtTick(s.graduationTick);
        uint160 p = info.sqrtPriceX96;
        if (p > sqrtOpen) p = sqrtOpen; // cannot happen (hook blocks it); defensive
        if (p < sqrtLower) p = sqrtLower;
        uint128 L = s.seedLiquidity;
        // currency0 = HYPE lives between the current price and the top of the range; currency1 = tokens below it
        info.seedHype = SqrtPriceMath.getAmount0Delta(p, sqrtOpen, L, false);
        info.seedTokens = SqrtPriceMath.getAmount1Delta(sqrtLower, p, L, false);
        info.seedHypeAtGraduation = SqrtPriceMath.getAmount0Delta(sqrtGrad, sqrtOpen, L, false);
        if (info.seedHypeAtGraduation != 0) {
            uint256 bps = FullMath.mulDiv(info.seedHype, 10_000, info.seedHypeAtGraduation);
            info.graduationProgressBps = bps > 10_000 ? 10_000 : bps;
        }
    }

    /// @notice HYPE wei per whole token (1e18 base units) at a given sqrt price (tokens per HYPE).
    /// @notice NoJeet lock summary of `wallet` for `token` (all zero for Plain coins).
    function getWalletLocks(address token, address wallet) external view returns (WalletLocks memory w) {
        (w.active, w.claimableNow, w.nextUnlockAt, w.lastUnlockAt, w.activeSlices) = hook.lockInfo(token, wallet);
    }

    function hypePerToken(uint160 sqrtPriceX96) public pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(1e18, FixedPoint96.Q96, sqrtPriceX96), FixedPoint96.Q96, sqrtPriceX96);
    }

    /// @notice The platform fee on a buy of `grossHypeIn` (exact input) at the current fee rate.
    function buyFee(uint256 grossHypeIn) external view returns (uint256) {
        return FullMath.mulDivRoundingUp(grossHypeIn, hook.swapFeePips(), LaunchConstants.PIPS);
    }

    /// @notice The platform fee on a sell whose pool output is `grossHypeOut` (exact input) at the current fee rate.
    function sellFee(uint256 grossHypeOut) external view returns (uint256) {
        return FullMath.mulDivRoundingUp(grossHypeOut, hook.swapFeePips(), LaunchConstants.PIPS);
    }
}
