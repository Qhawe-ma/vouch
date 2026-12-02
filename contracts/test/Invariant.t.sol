// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {LaunchToken} from "../src/LaunchToken.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchpadTestBase} from "./utils/LaunchpadTestBase.sol";

contract SwapHandler is Test {
    PoolSwapTest router;
    PoolKey key;
    LaunchToken token;
    address[3] actors;
    int24 open;
    uint256 public buys;
    uint256 public sells;

    constructor(PoolSwapTest _router, PoolKey memory _key, int24 _open) {
        router = _router;
        key = _key;
        open = _open;
        token = LaunchToken(address(uint160(_key.currency1.toId())));
        actors = [makeAddr("i1"), makeAddr("i2"), makeAddr("i3")];
        for (uint256 i; i < 3; i++) {
            vm.deal(actors[i], 1e30);
            vm.prank(actors[i]);
            token.approve(address(router), type(uint256).max);
        }
    }

    function buy(uint256 actor, uint256 amount, bool exactOut) external {
        address a = actors[actor % 3];
        PoolSwapTest.TestSettings memory st = PoolSwapTest.TestSettings(false, false);
        if (exactOut) {
            // keep requests well inside what the pool can deliver (v4 itself overflows int128 near the price limit)
            uint256 cap = token.balanceOf(address(router.manager())) / 10;
            if (cap < 1e6) return;
            amount = bound(amount, 1e6, cap);
            vm.prank(a);
            router.swap{value: 1e28}(
                key, IPoolManager.SwapParams(true, int256(amount), TickMath.MIN_SQRT_PRICE + 1), st, ""
            );
        } else {
            amount = bound(amount, 1, 1e24);
            vm.prank(a);
            router.swap{value: amount}(
                key, IPoolManager.SwapParams(true, -int256(amount), TickMath.MIN_SQRT_PRICE + 1), st, ""
            );
        }
        buys++;
    }

    function sell(uint256 actor, uint256 frac, bool exactOut) external {
        address a = actors[actor % 3];
        uint256 bal = token.balanceOf(a);
        if (bal == 0) return;
        PoolSwapTest.TestSettings memory st = PoolSwapTest.TestSettings(false, false);
        if (exactOut) {
            // ask for a small net HYPE amount; may revert if not enough liquidity => skip
            uint256 want = bound(frac, 1, 1e18);
            vm.prank(a);
            try router.swap(
                key, IPoolManager.SwapParams(false, int256(want), TickMath.getSqrtPriceAtTick(open)), st, ""
            ) {
                sells++;
            } catch {}
        } else {
            uint256 amt = (bal * bound(frac, 1, 10_000)) / 10_000;
            if (amt == 0) return;
            vm.prank(a);
            router.swap(key, IPoolManager.SwapParams(false, -int256(amt), TickMath.getSqrtPriceAtTick(open)), st, "");
            sells++;
        }
    }
}

contract LaunchpadInvariantTest is LaunchpadTestBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    SwapHandler handler;
    PoolKey key;
    uint128 seedL;
    uint256 supplyAfterSeed;

    function setUp() public override {
        super.setUp();
        (, key,) = _launch(creator, bytes32("inv"), 0);
        seedL = hook.poolState(key.toId()).seedLiquidity;
        supplyAfterSeed = _token(key).totalSupply();
        handler = new SwapHandler(swapRouter, key, OPEN);
        targetContract(address(handler));
    }

    function invariant_fees_fully_backed_by_claims() public view {
        assertEq(hook.pendingTreasury(), manager.balanceOf(address(hook), 0));
    }

    function invariant_seed_never_changes() public view {
        (uint128 L,,) = manager.getPositionInfo(key.toId(), address(hook), -887_200, OPEN, bytes32(0));
        assertEq(L, seedL);
    }

    function invariant_price_never_above_opening() public view {
        (uint160 sqrtP,) = _slot0(key);
        assertLe(sqrtP, TickMath.getSqrtPriceAtTick(OPEN));
    }

    function invariant_supply_fixed_and_hook_holds_nothing() public view {
        assertEq(_token(key).totalSupply(), supplyAfterSeed);
        assertEq(_token(key).balanceOf(address(hook)), 0);
        assertEq(address(hook).balance, 0);
    }
}
