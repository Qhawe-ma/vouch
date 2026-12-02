// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {LaunchToken} from "../src/LaunchToken.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchRouter} from "../src/LaunchRouter.sol";
import {LaunchFactory} from "../src/LaunchFactory.sol";
import {LaunchpadTestBase} from "./utils/LaunchpadTestBase.sol";

contract NoJeetHandler is Test {
    LaunchRouter router;
    LaunchHook hook;
    PoolSwapTest outside;
    PoolKey key;
    LaunchToken token;
    address safe;
    address[4] public actors;
    uint256 public burned;

    constructor(LaunchRouter _router, LaunchHook _hook, PoolSwapTest _outside, PoolKey memory _key, address _safe) {
        router = _router;
        hook = _hook;
        outside = _outside;
        key = _key;
        safe = _safe;
        token = LaunchToken(address(uint160(_key.currency1.toId())));
        actors = [makeAddr("j1"), makeAddr("j2"), makeAddr("j3"), makeAddr("j4")];
        for (uint256 i; i < 4; i++) {
            vm.deal(actors[i], 1e30);
            vm.startPrank(actors[i]);
            token.approve(address(router), type(uint256).max);
            token.approve(address(outside), type(uint256).max);
            vm.stopPrank();
        }
    }

    function buyIn(uint256 a, uint256 amt) external {
        amt = bound(amt, 1e9, 100 ether);
        vm.prank(actors[a % 4]);
        router.buyExactIn{value: amt}(address(token), 0, block.timestamp);
    }

    function buyOut(uint256 a, uint256 amt) external {
        uint256 cap = token.balanceOf(address(router.poolManager())) / 20;
        if (cap < 1e12) return;
        amt = bound(amt, 1e12, cap);
        vm.prank(actors[a % 4]);
        router.buyExactOut{value: 1e28}(address(token), amt, block.timestamp);
    }

    function outsideBuy(uint256 a, uint256 amt) external {
        amt = bound(amt, 1e9, 10 ether);
        vm.prank(actors[a % 4]);
        outside.swap{value: amt}(
            key,
            IPoolManager.SwapParams(true, -int256(amt), TickMath.MIN_SQRT_PRICE + 1),
            PoolSwapTest.TestSettings(false, false),
            abi.encode(actors[a % 4])
        );
    }

    function sell(uint256 a, uint256 frac) external {
        address w = actors[a % 4];
        uint256 amt = (token.balanceOf(w) * bound(frac, 1, 10_000)) / 10_000;
        if (amt == 0) return;
        vm.prank(w);
        router.sellExactIn(address(token), amt, 0, block.timestamp);
    }

    function transfer(uint256 a, uint256 b, uint256 amt) external {
        address w = actors[a % 4];
        amt = bound(amt, 0, token.balanceOf(w));
        vm.prank(w);
        token.transfer(actors[b % 4], amt);
    }

    function claim(uint256 a) external {
        address w = actors[a % 4];
        (, uint256 c,,,) = hook.lockInfo(address(token), w);
        if (c == 0) return;
        vm.prank(w);
        hook.claim(address(token));
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 1, 8 hours));
    }

    function ownerBurnOrSweep(uint256 amt, bool doBurn) external {
        uint256 f = hook.forfeited(address(token));
        if (f == 0) return;
        amt = bound(amt, 1, f);
        vm.prank(safe);
        if (doBurn) {
            hook.burnForfeited(address(token), amt);
            burned += amt;
        } else {
            hook.sweepForfeited(address(token), amt);
        }
    }
}

contract NoJeetInvariantTest is LaunchpadTestBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    NoJeetHandler handler;
    PoolKey key;
    LaunchToken coin;
    uint128 seedL;
    uint256 supplyAfterSeed;

    function setUp() public override {
        super.setUp();
        address t;
        (t, key,) = _launchMode(creator, bytes32("njinv"), 0, LaunchFactory.LaunchMode.NoJeet);
        coin = LaunchToken(t);
        seedL = hook.poolState(key.toId()).seedLiquidity;
        supplyAfterSeed = coin.totalSupply();
        handler = new NoJeetHandler(factory.router(), hook, swapRouter, key, safe);
        targetContract(address(handler));
    }

    /// vault balance = active + claimable (lockedTotal) + forfeited
    function invariant_vault_balance_equals_books() public view {
        assertEq(coin.balanceOf(address(hook)), hook.lockedTotal(address(coin)) + hook.forfeited(address(coin)));
    }

    /// lockedTotal = sum over wallets of (active + claimable)
    function invariant_locked_total_equals_sum_of_wallets() public view {
        uint256 sum;
        for (uint256 i; i < 4; i++) {
            (uint256 a, uint256 c,,,) = hook.lockInfo(address(coin), handler.actors(i));
            sum += a + c;
        }
        assertEq(sum, hook.lockedTotal(address(coin)));
    }

    /// a wallet with active slices is flagged on the token until (at least) its newest unlock
    function invariant_flag_covers_active_locks() public view {
        for (uint256 i; i < 4; i++) {
            address w = handler.actors(i);
            (uint256 a,,, uint64 last, uint256 n) = hook.lockInfo(address(coin), w);
            assertLe(n, 16);
            if (a != 0) assertEq(coin.lockedUntil(w), last);
        }
    }

    function invariant_seed_never_changes() public view {
        (uint128 L,,) = manager.getPositionInfo(key.toId(), address(hook), -887_200, OPEN, bytes32(0));
        assertEq(L, seedL);
    }

    function invariant_supply_only_drops_by_owner_burns() public view {
        assertEq(coin.totalSupply(), supplyAfterSeed - handler.burned());
    }

    function invariant_fees_fully_backed_by_claims() public view {
        assertEq(hook.pendingTreasury(), manager.balanceOf(address(hook), 0));
    }

    function invariant_router_holds_nothing() public view {
        assertEq(coin.balanceOf(address(factory.router())), 0);
        assertEq(address(factory.router()).balance, 0);
    }
}
