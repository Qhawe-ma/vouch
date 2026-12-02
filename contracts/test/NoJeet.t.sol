// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

import {LaunchToken} from "../src/LaunchToken.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchFactory} from "../src/LaunchFactory.sol";
import {LaunchRouter} from "../src/LaunchRouter.sol";
import {LaunchLens} from "../src/LaunchLens.sol";
import {LaunchpadTestBase} from "./utils/LaunchpadTestBase.sol";

contract NoJeetTest is LaunchpadTestBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    LaunchRouter router;
    address token;
    PoolKey key;
    LaunchToken coin;
    uint256 t0;
    address carol = makeAddr("carol");

    uint256 constant PIPS = 1_000_000;

    function setUp() public override {
        super.setUp();
        router = factory.router();
        (token, key,) = _launchMode(creator, "nj", 0, LaunchFactory.LaunchMode.NoJeet);
        coin = LaunchToken(token);
        t0 = block.timestamp;
        vm.deal(carol, 1_000_000 ether);
    }

    // ------------------------------------------------------------ helpers

    function _rbuy(address who, uint256 hype) internal returns (uint256 out) {
        vm.prank(who);
        out = router.buyExactIn{value: hype}(token, 0, block.timestamp);
    }

    function _rsell(address who, uint256 amt) internal returns (uint256 hypeOut) {
        vm.startPrank(who);
        coin.approve(address(router), amt);
        hypeOut = router.sellExactIn(token, amt, 0, block.timestamp);
        vm.stopPrank();
    }

    function _active(address w) internal view returns (uint256 a) {
        (a,,,,) = hook.lockInfo(token, w);
    }

    function _claimable(address w) internal view returns (uint256 c) {
        (, c,,,) = hook.lockInfo(token, w);
    }

    function _checkVault() internal view {
        assertEq(coin.balanceOf(address(hook)), hook.lockedTotal(token) + hook.forfeited(token), "vault balance");
    }

    // ------------------------------------------------------------ mode wiring

    function test_mode_stored_and_emitted() public {
        LaunchHook.PoolState memory s = hook.poolState(key.toId());
        assertTrue(s.noJeet);
        assertEq(s.poolCreatedAt, t0);
        assertEq(hook.router(), address(router));
        assertEq(address(router.hook()), address(hook));

        vm.recordLogs();
        (address plain, PoolKey memory pk,) = _launch(creator, "plain", 0);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == LaunchFactory.TokenLaunchMode.selector) {
                assertEq(address(uint160(uint256(logs[i].topics[1]))), plain);
                assertEq(abi.decode(logs[i].data, (uint8)), 0);
                seen = true;
            }
        }
        assertTrue(seen);
        assertFalse(hook.poolState(pk.toId()).noJeet);
        assertEq(hook.coinFeeBps(pk.toId()), 0);

        LaunchLens.TokenInfo memory info = lens.getTokenInfo(token);
        assertTrue(info.noJeet);
        assertEq(info.coinFeeBps, 5000);
    }

    // ------------------------------------------------------------ fee decay

    /// plan 2.4.1: fee_bps = 5000 - (4900 * elapsed) / 86400 for elapsed < 86400, else 100
    function test_fee_decay_schedule_exact_values() public {
        PoolId id = key.toId();
        assertEq(hook.coinFeeBps(id), 5000, "t=0");
        vm.warp(t0 + 1 hours);
        assertEq(hook.coinFeeBps(id), 4796, "1h");
        vm.warp(t0 + 21_600);
        assertEq(hook.coinFeeBps(id), 3775, "6h");
        vm.warp(t0 + 43_200);
        assertEq(hook.coinFeeBps(id), 2550, "12h");
        vm.warp(t0 + 23 hours);
        assertEq(hook.coinFeeBps(id), 305, "23h");
        vm.warp(t0 + 86_399);
        assertEq(hook.coinFeeBps(id), 101, "24h - 1s");
        vm.warp(t0 + 86_400);
        assertEq(hook.coinFeeBps(id), 100, "24h");
        vm.warp(t0 + 86_401);
        assertEq(hook.coinFeeBps(id), 100, "24h + 1s");
        vm.warp(t0 + 365 days);
        assertEq(hook.coinFeeBps(id), 100, "1y");
    }

    function testFuzz_fee_matches_plan_formula(uint256 elapsed) public {
        elapsed = bound(elapsed, 0, 10 days);
        vm.warp(t0 + elapsed);
        uint256 expected = elapsed < 86_400 ? 5000 - (4900 * elapsed) / 86_400 : 100;
        assertEq(hook.coinFeeBps(key.toId()), expected);
        assertGe(expected, 100);
        assertLe(expected, 5000);
    }

    /// plan 2.4.1 worked example: 1,000,000 coins bought at exactly 6h => 377,500 to the vault, 622,500 to the buyer.
    /// Done as an exact-out router buy of 622,500 net so the pool output is exactly 1,000,000 (no rounding involved).
    function test_worked_example_6h_1M_coins() public {
        vm.warp(t0 + 21_600);
        assertEq(hook.coinFeeBps(key.toId()), 3775);
        uint256 seedBefore = coin.balanceOf(address(manager));
        uint256 pend = hook.pendingTreasury();
        vm.prank(alice);
        uint256 paid = router.buyExactOut{value: 10 ether}(token, 622_500e18, block.timestamp);
        assertEq(seedBefore - coin.balanceOf(address(manager)), 1_000_000e18, "pool out");
        assertEq(coin.balanceOf(address(hook)), 377_500e18, "vault");
        assertEq(coin.balanceOf(alice), 622_500e18, "buyer");
        assertEq(_active(alice), 377_500e18);
        // the 1% HYPE treasury fee is charged separately, on the HYPE side
        assertApproxEqAbs(hook.pendingTreasury() - pend, paid / 100, 1);
    }

    /// same example on the exact-HYPE-in path: skim = ceil(poolOut * 3775 / 10000); with poolOut = 1M it is 377,500
    function test_worked_example_6h_exact_in_formula() public {
        vm.warp(t0 + 21_600);
        assertEq(_feeUp(1_000_000e18, 377_500), 377_500e18);
        _assertExactInSkim(377_500);
    }

    function _assertExactInSkim(uint256 cf) internal {
        uint256 before = coin.balanceOf(address(hook));
        uint256 out = _rbuy(alice, 1 ether);
        uint256 skim = coin.balanceOf(address(hook)) - before;
        assertEq(coin.balanceOf(alice), out);
        assertEq(skim, _feeUp(out + skim, cf), "skim = ceil(poolOut * cf)");
        _checkVault();
    }

    function test_exact_in_skim_t0() public {
        _assertExactInSkim(5000 * 100);
        assertApproxEqAbs(_active(alice), coin.balanceOf(alice), 1); // 50%: skim ~= received
    }

    function test_exact_in_skim_12h() public {
        vm.warp(t0 + 12 hours);
        _assertExactInSkim(2550 * 100);
    }

    /// decided: once the coin is 24h+ old the flat 1% coin fee goes straight to the treasury (no lock, no claim)
    function test_flat_fee_after_24h_goes_to_treasury_exact_in() public {
        vm.warp(t0 + 86_400);
        uint256 vault = coin.balanceOf(address(hook));
        uint256 out = _rbuy(alice, 1 ether);
        uint256 fee = coin.balanceOf(treasury);
        assertGt(fee, 0);
        assertEq(fee, _feeUp(out + fee, 100 * 100), "1% of pool out");
        assertEq(coin.balanceOf(address(hook)), vault, "vault untouched");
        assertEq(_active(alice) + _claimable(alice), 0);
        assertEq(coin.lockedUntil(alice), 0);
        // selling right away forfeits nothing
        _rsell(alice, out / 2);
        assertEq(hook.forfeited(token), 0);
        _checkVault();
    }

    function test_flat_fee_after_24h_goes_to_treasury_exact_out_and_outside() public {
        vm.warp(t0 + 30 hours);
        vm.prank(alice);
        router.buyExactOut{value: 10 ether}(token, 990_000e18, block.timestamp);
        assertEq(coin.balanceOf(alice), 990_000e18);
        assertEq(coin.balanceOf(treasury), 10_000e18, "1% of 1M pool out");
        // outside-router buys pay the same 1% to the treasury
        vm.prank(bob);
        swapRouter.swap{value: 10 ether}(
            key, IPoolManager.SwapParams(true, int256(990_000e18), TickMath.MIN_SQRT_PRICE + 1), _settings(), ""
        );
        assertEq(coin.balanceOf(treasury), 20_000e18);
        assertEq(hook.lockedTotal(token) + hook.forfeited(token), 0);
        _checkVault();
    }

    function test_fee_destination_switches_exactly_at_24h() public {
        vm.warp(t0 + 86_399); // last second of the decay: 1.01%, locked
        _rbuy(alice, 1 ether);
        assertGt(_active(alice), 0);
        assertEq(coin.balanceOf(treasury), 0);
        vm.warp(t0 + 86_400); // flat phase: treasury
        _rbuy(bob, 1 ether);
        assertEq(_active(bob), 0);
        assertGt(coin.balanceOf(treasury), 0);
        // alice's slice still follows its own per-buy clock (unlocks at t0 + 86399 + 24h)
        vm.warp(t0 + 86_399 + 24 hours - 1);
        vm.prank(alice);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);
        vm.warp(t0 + 86_399 + 24 hours);
        vm.prank(alice);
        assertGt(hook.claim(token), 0);
    }

    function test_hype_fee_unchanged_on_nojeet_buy() public {
        uint256 pend = hook.pendingTreasury();
        _rbuy(alice, 1 ether);
        assertEq(hook.pendingTreasury() - pend, _feeUp(1 ether, 10_000));
    }

    function test_exact_out_buy_via_router() public {
        vm.warp(t0 + 12 hours);
        uint256 want = 1_000_000e18;
        uint256 balBefore = alice.balance;
        uint256 pend = hook.pendingTreasury();
        vm.prank(alice);
        uint256 paid = router.buyExactOut{value: 10 ether}(token, want, block.timestamp);
        assertEq(coin.balanceOf(alice), want, "exact net out");
        assertEq(balBefore - alice.balance, paid, "refund");
        uint256 skim = (want * 2550 + (10_000 - 2550) - 1) / (10_000 - 2550);
        assertEq(_active(alice), skim);
        assertEq(hook.lockedTotal(token), skim);
        assertApproxEqAbs(hook.pendingTreasury() - pend, paid / 100, 2);
        _checkVault();
    }

    function test_exact_out_buy_outside_router_skim_forfeited() public {
        uint256 want = 1_000_000e18;
        vm.prank(alice);
        swapRouter.swap{value: 10 ether}(
            key, IPoolManager.SwapParams(true, int256(want), TickMath.MIN_SQRT_PRICE + 1), _settings(), abi.encode(alice)
        );
        assertEq(coin.balanceOf(alice), want);
        assertEq(hook.forfeited(token), want); // 50% => skim == net
        assertEq(hook.lockedTotal(token), 0);
        _checkVault();
    }

    // ------------------------------------------------------------ locking / claiming

    function test_skim_accounting_and_lock_info() public {
        _rbuy(alice, 1 ether);
        _rbuy(bob, 2 ether);
        uint256 a = _active(alice);
        uint256 b = _active(bob);
        assertEq(hook.lockedTotal(token), a + b);
        assertEq(coin.lockedUntil(alice), t0 + 24 hours);
        (, , uint64 next, uint64 last, uint256 slices) = hook.lockInfo(token, alice);
        assertEq(next, t0 + 24 hours);
        assertEq(last, t0 + 24 hours);
        assertEq(slices, 1);
        LaunchLens.WalletLocks memory w = lens.getWalletLocks(token, alice);
        assertEq(w.active, a);
        _checkVault();
    }

    function test_claim_after_holding() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        uint256 bal = coin.balanceOf(alice);

        vm.warp(t0 + 24 hours - 1);
        vm.prank(alice);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);

        vm.warp(t0 + 24 hours); // exactly at unlock
        assertEq(_claimable(alice), locked);
        vm.prank(alice);
        assertEq(hook.claim(token), locked);
        assertEq(coin.balanceOf(alice), bal + locked);
        assertEq(hook.lockedTotal(token), 0);
        _checkVault();

        // after maturity, selling is free of forfeits
        _rsell(alice, coin.balanceOf(alice) / 2);
        assertEq(hook.forfeited(token), 0);
    }

    function test_matured_then_transfer_keeps_claim() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        vm.warp(t0 + 25 hours);
        vm.prank(alice);
        coin.transfer(bob, 1);
        assertEq(hook.forfeited(token), 0);
        vm.prank(alice);
        assertEq(hook.claim(token), locked);
    }

    function test_forfeit_on_sell_before_24h() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        vm.warp(t0 + 23 hours);
        _rsell(alice, 1e18);
        assertEq(_active(alice), 0);
        assertEq(hook.forfeited(token), locked);
        assertEq(hook.lockedTotal(token), 0);
        assertEq(coin.lockedUntil(alice), 0);
        vm.warp(t0 + 48 hours);
        vm.prank(alice);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);
        _checkVault();
    }

    function test_forfeit_on_transfer_and_transferFrom() public {
        _rbuy(alice, 1 ether);
        _rbuy(bob, 1 ether);
        uint256 la = _active(alice);
        uint256 lb = _active(bob);
        vm.prank(alice);
        coin.transfer(carol, 1);
        assertEq(hook.forfeited(token), la);
        // transferFrom by an approved spender also counts as the wallet sending
        vm.prank(bob);
        coin.approve(carol, 1);
        vm.prank(carol);
        coin.transferFrom(bob, carol, 1);
        assertEq(hook.forfeited(token), la + lb);
        _checkVault();
    }

    function test_forfeit_on_outside_sell() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        _sell(alice, key, 1e18); // PoolSwapTest pulls with transferFrom
        assertEq(hook.forfeited(token), locked);
    }

    function test_incoming_transfers_never_forfeit() public {
        _rbuy(alice, 1 ether);
        _rbuy(bob, 1 ether);
        uint256 la = _active(alice);
        // dust / griefing transfers INTO a locked wallet do nothing
        vm.prank(bob);
        vm.warp(t0 + 25 hours); // bob's own locks are matured now => no forfeit for bob either
        coin.transfer(alice, 1);
        assertEq(_active(alice) + _claimable(alice), la);
        assertEq(hook.forfeited(token), 0);
    }

    function test_partial_sell_forfeits_active_keeps_matured() public {
        _rbuy(alice, 1 ether); // slice 1, unlock t0+24h
        uint256 s1 = _active(alice);
        vm.warp(t0 + 13 hours);
        _rbuy(alice, 1 ether); // slice 2, unlock t0+37h
        uint256 s2 = _active(alice) - s1;
        vm.warp(t0 + 30 hours); // slice 1 matured, slice 2 active
        _rsell(alice, coin.balanceOf(alice) / 10); // a 10% partial sell
        assertEq(_claimable(alice), s1);
        assertEq(_active(alice), 0);
        assertEq(hook.forfeited(token), s2);
        vm.prank(alice);
        assertEq(hook.claim(token), s1);
        _checkVault();
    }

    function test_rebuy_after_forfeit_starts_fresh() public {
        _rbuy(alice, 1 ether);
        _rsell(alice, 1e18);
        vm.warp(t0 + 1 hours);
        _rbuy(alice, 1 ether);
        uint256 fresh = _active(alice);
        assertGt(fresh, 0);
        assertEq(coin.lockedUntil(alice), t0 + 25 hours);
        vm.warp(t0 + 25 hours);
        vm.prank(alice);
        assertEq(hook.claim(token), fresh);
    }

    function test_claim_by_wrong_wallet() public {
        _rbuy(alice, 1 ether);
        vm.warp(t0 + 25 hours);
        vm.prank(bob);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);
        // coins sent to someone else do not carry the lock with them
        uint256 all = coin.balanceOf(alice);
        vm.prank(alice);
        coin.transfer(bob, all);
        vm.prank(bob);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);
        assertGt(_claimable(alice), 0);
    }

    function test_creator_first_buy_locked_for_creator() public {
        (address t2,,uint256 out) = _launchMode(creator, "nj2", 1 ether, LaunchFactory.LaunchMode.NoJeet);
        (uint256 active,,,,) = hook.lockInfo(t2, creator);
        assertGt(active, 0);
        assertEq(LaunchToken(t2).balanceOf(creator), out);
        assertApproxEqAbs(active, out, 1); // 50% at t=0
        vm.warp(block.timestamp + 24 hours);
        vm.prank(creator);
        assertEq(hook.claim(t2), active);
    }

    // ------------------------------------------------------------ decided: per-buy claim clock

    function test_per_buy_claim_clock() public {
        _rbuy(alice, 1 ether); // slice 1 unlocks t0 + 24h
        uint256 s1 = _active(alice);
        vm.warp(t0 + 13 hours);
        _rbuy(alice, 1 ether); // slice 2 unlocks t0 + 37h (not launch + 24h)
        uint256 s2 = _active(alice) - s1;
        (,, uint64 next, uint64 last,) = hook.lockInfo(token, alice);
        assertEq(next, t0 + 24 hours);
        assertEq(last, t0 + 37 hours);
        vm.warp(t0 + 24 hours);
        vm.prank(alice);
        assertEq(hook.claim(token), s1, "only slice 1");
        vm.warp(t0 + 37 hours - 1);
        vm.prank(alice);
        vm.expectRevert(LaunchHook.NothingToClaim.selector);
        hook.claim(token);
        vm.warp(t0 + 37 hours);
        vm.prank(alice);
        assertEq(hook.claim(token), s2);
        _checkVault();
    }

    // ------------------------------------------------------------ outside router / spoofing

    function test_outside_router_exact_in_skim_forfeited_even_with_spoofed_hookdata() public {
        uint256 before = coin.balanceOf(address(hook));
        vm.prank(alice);
        swapRouter.swap{value: 1 ether}(
            key, IPoolManager.SwapParams(true, -1 ether, TickMath.MIN_SQRT_PRICE + 1), _settings(), abi.encode(alice)
        );
        uint256 skim = coin.balanceOf(address(hook)) - before;
        assertGt(skim, 0);
        assertEq(hook.forfeited(token), skim);
        assertEq(_active(alice), 0);
        assertEq(coin.lockedUntil(alice), 0);
        // same economics as a router buy (no bypass discount)
        assertApproxEqAbs(coin.balanceOf(alice), skim, 1);
    }

    function test_router_buyer_is_always_msg_sender() public {
        _rbuy(alice, 1 ether);
        assertEq(_active(bob), 0);
        assertEq(coin.balanceOf(address(router)), 0);
        assertEq(address(router).balance, 0);
    }

    function test_onLockedTransfer_only_nojeet_token_itself() public {
        vm.expectRevert(LaunchHook.NotNoJeetToken.selector);
        hook.onLockedTransfer(alice);
        (address plain,,) = _launch(creator, "p", 0);
        vm.prank(plain);
        vm.expectRevert(LaunchHook.NotNoJeetToken.selector);
        hook.onLockedTransfer(alice);
        vm.expectRevert(LaunchToken.NotHook.selector);
        coin.setLockedUntil(alice, block.timestamp + 1 days);
    }

    function test_outside_liquidity_blocked_on_nojeet() public {
        vm.expectRevert();
        lpRouter.modifyLiquidity{value: 1 ether}(
            key, IPoolManager.ModifyLiquidityParams(-887_200, 0, 1e18, 0), ""
        );
    }

    // ------------------------------------------------------------ forfeited burn / sweep

    function test_owner_burn_and_sweep_forfeited_only() public {
        _rbuy(alice, 1 ether);
        _rbuy(bob, 1 ether);
        uint256 lb = _active(bob);
        _rsell(alice, 1e18);
        uint256 f = hook.forfeited(token);
        assertGt(f, 0);

        vm.prank(safe);
        vm.expectRevert(LaunchHook.ExceedsForfeited.selector);
        hook.burnForfeited(token, f + 1);
        vm.prank(safe);
        vm.expectRevert(LaunchHook.ExceedsForfeited.selector);
        hook.sweepForfeited(token, f + 1);

        uint256 supply = coin.totalSupply();
        vm.prank(safe);
        hook.burnForfeited(token, f / 2);
        assertEq(coin.totalSupply(), supply - f / 2);
        vm.prank(safe);
        hook.sweepForfeited(token, f - f / 2);
        assertEq(coin.balanceOf(treasury), f - f / 2);
        assertEq(hook.forfeited(token), 0);
        _checkVault();

        // active locks still fully backed and claimable
        vm.warp(t0 + 24 hours);
        vm.prank(bob);
        assertEq(hook.claim(token), lb);
        _checkVault();
    }

    function test_non_owner_and_creator_cannot_burn_or_sweep() public {
        _rbuy(alice, 1 ether);
        _rsell(alice, 1e18);
        address[3] memory who = [creator, alice, address(factory)];
        for (uint256 i; i < 3; i++) {
            vm.startPrank(who[i]);
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who[i]));
            hook.burnForfeited(token, 1);
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who[i]));
            hook.sweepForfeited(token, 1);
            vm.stopPrank();
        }
        // the creator has no path to the vault: burn() only burns the caller's own balance
        uint256 vault = coin.balanceOf(address(hook));
        vm.prank(creator);
        vm.expectRevert();
        coin.burn(vault); // creator holds nothing => ERC20InsufficientBalance
        assertEq(coin.balanceOf(address(hook)), vault);
    }

    function test_self_burn_is_an_outgoing_transfer_and_forfeits() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        vm.prank(alice);
        coin.burn(1);
        assertEq(hook.forfeited(token), locked);
        _checkVault();
    }

    function test_owner_cannot_touch_locked_when_nothing_forfeited() public {
        _rbuy(alice, 1 ether);
        vm.startPrank(safe);
        vm.expectRevert(LaunchHook.ExceedsForfeited.selector);
        hook.burnForfeited(token, 1);
        vm.expectRevert(LaunchHook.ExceedsForfeited.selector);
        hook.sweepForfeited(token, 1);
        vm.stopPrank();
    }

    // ------------------------------------------------------------ cap / gas bounds

    function test_lock_cap_merges_and_gas_bounded() public {
        for (uint256 i; i < 20; i++) {
            vm.warp(t0 + i * 10 minutes);
            _rbuy(alice, 0.01 ether);
        }
        (uint256 active,, uint64 next, uint64 last, uint256 slices) = hook.lockInfo(token, alice);
        assertEq(slices, 16);
        assertEq(next, t0 + 24 hours);
        assertEq(last, t0 + 19 * 10 minutes + 24 hours, "merged slice takes the newest unlock");
        assertEq(active, hook.lockedTotal(token));

        // worst-case forfeiting transfer stays bounded
        vm.prank(alice);
        uint256 g = gasleft();
        coin.transfer(bob, 1);
        uint256 used = g - gasleft();
        emit log_named_uint("forfeit-all transfer gas (16 slices)", used);
        assertLt(used, 200_000); // ~150k incl. cold slots + fresh balance/forfeited writes

        // ordinary transfer (no active lock): one extra SLOAD only
        vm.prank(alice);
        g = gasleft();
        coin.transfer(bob, 1);
        emit log_named_uint("plain transfer gas", g - gasleft());
        _checkVault();
    }

    function test_claim_gas_with_full_book_bounded() public {
        for (uint256 i; i < 16; i++) {
            vm.warp(t0 + i * 1 minutes);
            _rbuy(alice, 0.01 ether);
        }
        vm.warp(t0 + 24 hours + 30 minutes); // all 16 matured
        vm.prank(alice);
        uint256 g = gasleft();
        hook.claim(token);
        uint256 used = g - gasleft();
        emit log_named_uint("claim gas, 16 matured slices", used);
        assertLt(used, 200_000);
        (uint256 a, uint256 c,,, uint256 slices) = hook.lockInfo(token, alice);
        assertEq(a + c + slices, 0);
        _checkVault();
    }

    /// NJ-01: OZ transferFrom accepts value 0 with zero allowance; that must not let a stranger forfeit locks
    function test_zero_value_transferFrom_by_stranger_cannot_forfeit() public {
        _rbuy(alice, 1 ether);
        uint256 locked = _active(alice);
        vm.prank(bob);
        coin.transferFrom(alice, bob, 0);
        vm.prank(alice);
        coin.transfer(bob, 0);
        assertEq(_active(alice), locked);
        assertEq(hook.forfeited(token), 0);
        assertEq(coin.lockedUntil(alice), t0 + 24 hours);
    }

    // ------------------------------------------------------------ router

    function test_router_slippage_deadline_and_unknown_token() public {
        vm.prank(alice);
        vm.expectRevert(LaunchRouter.Expired.selector);
        router.buyExactIn{value: 1 ether}(token, 0, block.timestamp - 1);
        vm.prank(alice);
        vm.expectRevert(LaunchRouter.TooLittleReceived.selector);
        router.buyExactIn{value: 1 ether}(token, type(uint256).max, block.timestamp);
        vm.prank(alice);
        vm.expectRevert(LaunchRouter.TooMuchRequested.selector);
        router.buyExactOut{value: 1 wei}(token, 1_000_000e18, block.timestamp);
        vm.prank(alice);
        vm.expectRevert(LaunchRouter.UnknownToken.selector);
        router.buyExactIn{value: 1 ether}(address(0xdead), 0, block.timestamp);
        vm.expectRevert(LaunchRouter.NotPoolManager.selector);
        router.unlockCallback("");
    }

    function test_router_sells_exact_in_and_out() public {
        vm.warp(t0 + 25 hours);
        _rbuy(alice, 5 ether);
        uint256 bal = coin.balanceOf(alice);
        uint256 h0 = alice.balance;
        uint256 got = _rsell(alice, bal / 4);
        assertEq(alice.balance - h0, got);
        assertEq(coin.balanceOf(alice), bal - bal / 4);

        vm.startPrank(alice);
        coin.approve(address(router), type(uint256).max);
        vm.expectRevert(LaunchRouter.TooLittleReceived.selector);
        router.sellExactIn(token, 1e18, type(uint256).max, block.timestamp);
        h0 = alice.balance;
        uint256 b0 = coin.balanceOf(alice);
        uint256 spent = router.sellExactOut(token, 0.5 ether, type(uint256).max, block.timestamp);
        assertEq(alice.balance - h0, 0.5 ether);
        assertEq(b0 - coin.balanceOf(alice), spent);
        vm.expectRevert(LaunchRouter.TooMuchRequested.selector);
        router.sellExactOut(token, 0.5 ether, 1, block.timestamp);
        vm.stopPrank();
    }

    function test_router_works_for_plain_pools_without_coin_fee() public {
        (address plain, PoolKey memory pk,) = _launch(creator, "plainR", 0);
        vm.prank(alice);
        uint256 out = router.buyExactIn{value: 1 ether}(plain, 0, block.timestamp);
        assertEq(LaunchToken(plain).balanceOf(alice), out);
        assertEq(LaunchToken(plain).balanceOf(address(hook)), 0);
        assertEq(hook.coinFeeBps(pk.toId()), 0);
        // same output as a direct v4 swap of the same size from the same state is checked by plain-mode tests
        vm.startPrank(alice);
        LaunchToken(plain).approve(address(router), out);
        router.sellExactIn(plain, out, 0, block.timestamp);
        vm.stopPrank();
        assertEq(LaunchToken(plain).lockedUntil(alice), 0);
    }

    // ------------------------------------------------------------ fuzz

    function testFuzz_skim_conservation(uint256 hype, uint256 dt) public {
        hype = bound(hype, 1e9, 50 ether);
        dt = bound(dt, 0, 3 days);
        vm.warp(t0 + dt);
        uint256 cf = hook.coinFeeBps(key.toId()) * 100;
        uint256 seedBefore = coin.balanceOf(address(manager));
        uint256 out = _rbuy(alice, hype);
        uint256 skim = hook.lockedTotal(token) + coin.balanceOf(treasury);
        if (dt >= 86_400) assertEq(hook.lockedTotal(token), 0, "flat phase: nothing locked");
        else assertEq(coin.balanceOf(treasury), 0, "decay phase: nothing to treasury");
        assertEq(seedBefore - coin.balanceOf(address(manager)), out + skim, "pool out = buyer + vault");
        assertEq(skim, _feeUp(out + skim, cf));
        _checkVault();
    }

    function testFuzz_exact_out_net(uint256 want, uint256 dt) public {
        want = bound(want, 1e12, 50_000_000e18);
        dt = bound(dt, 0, 2 days);
        vm.warp(t0 + dt);
        uint256 cf = hook.coinFeeBps(key.toId()) * 100;
        vm.prank(alice);
        router.buyExactOut{value: 100 ether}(token, want, block.timestamp);
        assertEq(coin.balanceOf(alice), want);
        assertEq(hook.lockedTotal(token) + coin.balanceOf(treasury), (want * cf + (PIPS - cf) - 1) / (PIPS - cf));
        _checkVault();
    }

    function testFuzz_hold_or_forfeit(uint256 sellAt, uint256 hype) public {
        hype = bound(hype, 1e12, 10 ether);
        sellAt = bound(sellAt, 1, 2 days);
        _rbuy(alice, hype);
        uint256 locked = _active(alice);
        vm.warp(t0 + sellAt);
        vm.prank(alice);
        coin.transfer(bob, 1);
        if (sellAt < 24 hours) {
            assertEq(hook.forfeited(token), locked);
            assertEq(_claimable(alice), 0);
        } else {
            assertEq(hook.forfeited(token), 0);
            assertEq(_claimable(alice), locked);
        }
        _checkVault();
    }
}
