// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {Pool} from "v4-core/libraries/Pool.sol";
import {LiquidityAmounts} from "v4-periphery/libraries/LiquidityAmounts.sol";

/// @title LaunchConstants
/// @notice Shared constants and the opening-tick validation used by both the factory and the hook.
library LaunchConstants {
    /// @notice Fixed supply of every launched coin (18 decimals).
    uint256 internal constant TOTAL_SUPPLY = 1_000_000_000e18;
    /// @notice Pool tick spacing.
    int24 internal constant TICK_SPACING = 200;
    /// @notice Lowest usable tick for spacing 200 (TickMath.MIN_TICK = -887272 rounded towards zero).
    int24 internal constant SEED_TICK_LOWER = -887200;
    /// @notice Highest usable tick for spacing 200.
    int24 internal constant MAX_USABLE_TICK = 887200;
    /// @notice Cosmetic "Graduated" badge distance: 1.0001^28200 ~= 16.8x the opening price (HYPE per token).
    ///         Price is tokens-per-HYPE in v4 terms (currency1 per currency0), so a higher token price = a LOWER tick.
    int24 internal constant GRADUATION_TICK_DELTA = 28_200;
    /// @notice Swap fees are expressed in pips (1_000_000 = 100%).
    uint24 internal constant PIPS = 1_000_000;
    /// @notice Hard cap on the platform swap fee: 1%.
    uint24 internal constant MAX_SWAP_FEE_PIPS = 10_000;

    error InvalidOpeningTick();

    /// @notice Reverts unless `openingTick` is aligned to the spacing, leaves room for the graduation line above
    ///         the seed's lower bound, and produces a seed liquidity that fits the per-tick liquidity cap.
    /// @return liquidity The seed liquidity that TOTAL_SUPPLY produces over [SEED_TICK_LOWER, openingTick].
    function validateOpeningTick(int24 openingTick) internal pure returns (uint128 liquidity) {
        if (openingTick % TICK_SPACING != 0) revert InvalidOpeningTick();
        if (openingTick > MAX_USABLE_TICK) revert InvalidOpeningTick();
        // graduation tick must lie strictly inside the seed range
        if (openingTick - GRADUATION_TICK_DELTA <= SEED_TICK_LOWER) revert InvalidOpeningTick();
        liquidity = LiquidityAmounts.getLiquidityForAmount1(
            TickMath.getSqrtPriceAtTick(SEED_TICK_LOWER), TickMath.getSqrtPriceAtTick(openingTick), TOTAL_SUPPLY
        );
        if (liquidity == 0 || liquidity > Pool.tickSpacingToMaxLiquidityPerTick(TICK_SPACING)) {
            revert InvalidOpeningTick();
        }
    }
}
