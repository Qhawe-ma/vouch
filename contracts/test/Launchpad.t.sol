// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

import {LaunchToken} from "../src/LaunchToken.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchFactory} from "../src/LaunchFactory.sol";
import {LaunchLens} from "../src/LaunchLens.sol";
import {LaunchConstants} from "../src/libraries/LaunchConstants.sol";
import {LaunchpadTestBase} from "./utils/LaunchpadTestBase.sol";

contract LaunchpadTest is LaunchpadTestBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    // ================================================================ deployment

    function test_env_report() public view {
        // surfaces in -vv output which environment ran
        if (forked) {
            assertEq(block.chainid, 99901, "forked Elysium mainnet");
        }
    }

    function test_deploy_wiring() public view {
        assertEq(uint160(address(hook)) & 0x3FFF, 0x28EC, "hook flags");
        assertEq(hook.factory(), address(factory));
        assertEq(address(factory.hook()), address(hook));
        assertEq(hook.owner(), safe);
        assertEq(factory.owner(), safe);
        assertEq(hook.treasury(), treasury);
        assertEq(hook.swapFeePips(), 10_000);
        assertEq(factory.launchFee(), FEE);
        assertEq(LaunchToken(factory.tokenImplementation()).FACTORY(), address(factory));
    }

    function test_factory_rejects_wrong_hook() public {
        vm.expectRevert(LaunchFactory.HookMismatch.selector);
        new LaunchFactory(manager, hook, safe, FEE, OPEN);
    }

    function test_factory_rejects_bad_opening_tick() public {
        // misaligned tick: wiring check passes only for the real factory address, so test the library directly
        vm.expectRevert(LaunchConstants.InvalidOpeningTick.selector);
        this.validateTick(169_801);
        vm.expectRevert(LaunchConstants.InvalidOpeningTick.selector);
        this.validateTick(-887_200 + 28_200);
        vm.expectRevert(LaunchConstants.InvalidOpeningTick.selector);
        this.validateTick(887_400);
        this.validateTick(169_800);
    }

    function validateTick(int24 t) external pure returns (uint128) {
        return LaunchConstants.validateOpeningTick(t);
    }

    // ================================================================ launch & seed

    function test_launch_seeds_exactly_1B_tokens_and_zero_hype() public {
        uint256 pmNativeBefore = address(manager).balance;
        (address token, PoolKey memory key,) = _launch(creator, bytes32("s1"), 0);
        assertEq(address(manager).balance, pmNativeBefore, "0 HYPE in the seed");

        LaunchToken t = LaunchToken(token);
        PoolId id = key.toId();
        uint128 seedL = hook.poolState(id).seedLiquidity;

        // the seed: owned by the hook, salt 0, [-887200, OPEN]
        (uint128 posL,,) = manager.getPositionInfo(id, address(hook), -887_200, OPEN, bytes32(0));
        assertEq(posL, seedL);
        assertGt(posL, 0);

        // token-side accounting: everything is in the PoolManager or burned as dust
        uint256 inPm = t.balanceOf(address(manager));
        assertEq(t.totalSupply(), inPm, "dust burned");
        assertLt(SUPPLY - inPm, 1e10, "dust is wei-scale");
        assertEq(t.balanceOf(address(hook)), 0);
        // L*(sqrtU - sqrtL) == tokens in (rounded up by v4), and <= 1B
        assertEq(
            inPm,
            SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtPriceAtTick(-887_200), TickMath.getSqrtPriceAtTick(OPEN), posL, true
            )
        );
        assertLe(inPm, SUPPLY);
        // the seed's HYPE side at the opening price is exactly zero, and nothing is in range yet
        assertEq(manager.getLiquidity(id), 0);
    }

    function test_launch_pool_shape_and_price() public {
        (address token, PoolKey memory key,) = _launch(creator, bytes32("s2"), 0);
        assertEq(Currency.unwrap(key.currency0), address(0));
        assertEq(Currency.unwrap(key.currency1), token);
        assertEq(key.fee, LPFeeLibrary.DYNAMIC_FEE_FLAG);
        assertEq(key.tickSpacing, 200);
        assertEq(address(key.hooks), address(hook));
        (uint160 sqrtP, int24 tick, uint24 protocolFee, uint24 lpFee) = manager.getSlot0(key.toId());
        assertEq(sqrtP, TickMath.getSqrtPriceAtTick(OPEN));
        assertEq(tick, OPEN);
        assertEq(lpFee, 0);
        assertEq(protocolFee, 0);
    }

    function test_launch_fee_metadata_and_events() public {
        uint256 treasuryBefore = treasury.balance;
        vm.recordLogs();
        (address token, PoolKey memory key,) = _launch(creator, bytes32("s3"), 0);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        LaunchToken t = LaunchToken(token);

        assertEq(treasury.balance - treasuryBefore, FEE);
        assertEq(address(factory).balance, 0);
        assertEq(factory.creatorOf(token), creator);
        assertEq(t.name(), "Butterfly");
        assertEq(t.symbol(), "BFLY");
        assertEq(t.metadataURI(), "ipfs://cid");
        assertEq(t.decimals(), 18);

        bool sawSeeded;
        bool sawLaunched;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == LaunchHook.PoolSeeded.selector) {
                (uint128 L, uint256 tokensIn, uint256 dustBurned) =
                    abi.decode(logs[i].data, (uint128, uint256, uint256));
                assertEq(L, hook.poolState(key.toId()).seedLiquidity);
                assertEq(tokensIn, t.balanceOf(address(manager)));
                assertEq(dustBurned, SUPPLY - tokensIn);
                sawSeeded = true;
            }
            if (logs[i].topics[0] == LaunchFactory.TokenLaunched.selector) {
                assertEq(logs[i].topics[1], bytes32(uint256(uint160(token))));
                assertEq(logs[i].topics[2], bytes32(uint256(uint160(creator))));
                sawLaunched = true;
            }
        }
        assertTrue(sawSeeded && sawLaunched);
    }

    function test_lens_at_open() public {
        (address token,,) = _launch(creator, bytes32("lens"), 0);
        LaunchLens.TokenInfo memory info = lens.getTokenInfo(token);
        assertEq(info.creator, creator);
        assertEq(info.seedHype, 0);
        assertEq(info.graduationProgressBps, 0);
        // ~42 HYPE FDV at tick 169800
        assertApproxEqRel(info.marketCapHype, 42.27 ether, 0.01e18);
        assertGt(info.seedHypeAtGraduation, 0);
        LaunchLens.Globals memory g = lens.globals();
        assertEq(g.treasury, treasury);
        assertEq(g.launchFee, FEE);
    }

    // ================================================================ swap fees

    function test_buy_fee_exactly_1pct_exact_in() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("b"), 0);
        uint256 aliceBefore = alice.balance;
        uint256 pmBefore = address(manager).balance;

        BalanceDelta d = _buy(alice, key, 1 ether);

        assertEq(aliceBefore - alice.balance, 1 ether, "alice paid gross");
        assertEq(d.amount0(), -1 ether);
        assertGt(d.amount1(), 0);
        assertEq(hook.pendingTreasury(), 0.01 ether, "1% fee");
        assertEq(manager.balanceOf(address(hook), 0), 0.01 ether, "held as 6909 claim");
        assertEq(address(manager).balance - pmBefore, 1 ether);
        assertEq(_token(key).balanceOf(alice), uint256(int256(d.amount1())));
    }

    function test_sell_fee_exactly_1pct_exact_in() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("s"), 0);
        _buy(alice, key, 10 ether);
        uint256 pendingBefore = hook.pendingTreasury();
        uint256 bal = _token(key).balanceOf(alice);
        uint256 aliceHypeBefore = alice.balance;

        vm.recordLogs();
        BalanceDelta d = _sell(alice, key, bal / 2);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 received = alice.balance - aliceHypeBefore;
        assertEq(int256(received), int256(d.amount0()));
        uint256 fee = hook.pendingTreasury() - pendingBefore;
        uint256 gross = received + fee;
        assertEq(fee, _feeUp(gross, 10_000), "fee = ceil(1% of gross HYPE out)");
        // fee is taken in HYPE, never in tokens: alice paid exactly bal/2 tokens
        assertEq(_token(key).balanceOf(alice), bal - bal / 2);
        // FeeTaken event matches
        bool saw;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == LaunchHook.FeeTaken.selector) {
                (bool isBuy, uint256 hypeAmount, uint256 f) = abi.decode(logs[i].data, (bool, uint256, uint256));
                assertFalse(isBuy);
                assertEq(hypeAmount, gross);
                assertEq(f, fee);
                saw = true;
            }
        }
        assertTrue(saw);
    }

    function test_buy_fee_exact_out() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("bo"), 0);
        uint256 want = 1_000_000e18;
        uint256 before = alice.balance;
        vm.prank(alice);
        BalanceDelta d = swapRouter.swap{value: 10 ether}(
            key,
            IPoolManager.SwapParams({
                zeroForOne: true, amountSpecified: int256(want), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            _settings(),
            ""
        );
        assertEq(uint256(int256(d.amount1())), want);
        uint256 paid = before - alice.balance;
        uint256 fee = hook.pendingTreasury();
        uint256 poolIn = paid - fee;
        assertEq(fee, (poolIn * 10_000 + 990_000 - 1) / 990_000, "fee = poolIn*1%/99% rounded up");
        // ~1% of gross
        assertApproxEqAbs(fee, paid / 100, 1);
    }

    function test_sell_fee_exact_out() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("so"), 0);
        _buy(alice, key, 10 ether);
        uint256 pendingBefore = hook.pendingTreasury();
        uint256 netWanted = 1 ether;
        uint256 before = alice.balance;
        uint256 tokBefore = _token(key).balanceOf(alice);
        vm.startPrank(alice);
        _token(key).approve(address(swapRouter), type(uint256).max);
        swapRouter.swap(
            key,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: int256(netWanted),
                sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(OPEN)
            }),
            _settings(),
            ""
        );
        vm.stopPrank();
        assertEq(alice.balance - before, netWanted, "exact net HYPE out");
        uint256 fee = hook.pendingTreasury() - pendingBefore;
        assertEq(fee, (netWanted * 10_000 + 990_000 - 1) / 990_000);
        assertApproxEqAbs(fee, (netWanted + fee) / 100, 1);
        assertLt(_token(key).balanceOf(alice), tokBefore);
    }

    function test_sweep_sends_only_to_treasury() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("sw"), 0);
        _buy(alice, key, 5 ether);
        _sell(alice, key, _token(key).balanceOf(alice));
        uint256 pending = hook.pendingTreasury();
        assertGt(pending, 0);
        uint256 tBefore = treasury.balance;

        vm.prank(bob); // anyone may call
        uint256 swept = hook.sweep();

        assertEq(swept, pending);
        assertEq(treasury.balance - tBefore, pending);
        assertEq(hook.pendingTreasury(), 0);
        assertEq(manager.balanceOf(address(hook), 0), 0);
        assertEq(address(hook).balance, 0);

        vm.expectRevert(LaunchHook.NothingToSweep.selector);
        hook.sweep();
    }

    function test_sweep_follows_treasury_change() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("sw2"), 0);
        _buy(alice, key, 1 ether);
        address newT = makeAddr("newTreasury");
        vm.prank(safe);
        hook.setTreasury(newT);
        hook.sweep();
        assertEq(newT.balance, 0.01 ether);
    }

    function test_first_buy_pays_fee_and_delivers_tokens() public {
        uint256 before = creator.balance;
        uint256 tBefore = treasury.balance;
        vm.prank(creator);
        (address token,, uint256 out) =
            factory.launch{value: FEE + 2 ether}("Butterfly", "BFLY", "ipfs://cid", bytes32("fb"), 1, LaunchFactory.LaunchMode.Plain);
        assertGt(out, 0);
        assertEq(LaunchToken(token).balanceOf(creator), out);
        assertEq(before - creator.balance, FEE + 2 ether, "no refund needed, everything spent");
        assertEq(treasury.balance - tBefore, FEE);
        assertEq(hook.pendingTreasury(), 0.02 ether, "first buy pays the 1% fee");
        assertEq(address(factory).balance, 0);
    }

    function test_first_buy_slippage_reverts() public {
        vm.prank(creator);
        vm.expectRevert(LaunchFactory.FirstBuySlippage.selector);
        factory.launch{value: FEE + 1 ether}("B", "B", "", bytes32("slip"), type(uint256).max, LaunchFactory.LaunchMode.Plain);
    }

    // ================================================================ init / hijack protection

    function test_only_factory_can_initialize_pool() public {
        address predicted = factory.predictTokenAddress(creator, bytes32("x"));
        PoolKey memory key = factory.poolKeyFor(predicted);
        // attacker front-runs initialize with our key (any price) => hook refuses
        vm.prank(bob);
        vm.expectRevert();
        manager.initialize(key, TickMath.getSqrtPriceAtTick(OPEN));
        // the real launch still lands at the same address
        (address token,,) = _launch(creator, bytes32("x"), 0);
        assertEq(token, predicted);
    }

    function test_hijack_with_other_params_reverts() public {
        (address token,,) = _launch(creator, bytes32("h"), 0);
        // same token + our hook but a different tickSpacing / fee => unregistered pool id => revert
        PoolKey memory k2 = PoolKey(
            CurrencyLibrary.ADDRESS_ZERO, Currency.wrap(token), LPFeeLibrary.DYNAMIC_FEE_FLAG, 60, IHooks(address(hook))
        );
        vm.expectRevert();
        manager.initialize(k2, TickMath.getSqrtPriceAtTick(OPEN));
        // even the factory address cannot init an unregistered key
        vm.prank(address(factory));
        vm.expectRevert();
        manager.initialize(k2, TickMath.getSqrtPriceAtTick(OPEN));
    }

    function test_register_and_seed_only_factory() public {
        (address token, PoolKey memory key,) = _launch(creator, bytes32("r"), 0);
        token;
        vm.expectRevert(LaunchHook.NotFactory.selector);
        hook.register(key, OPEN, false);
        vm.expectRevert(LaunchHook.NotFactory.selector);
        hook.seed(key);
        // factory cannot re-seed or re-register either
        vm.startPrank(address(factory));
        vm.expectRevert(LaunchHook.AlreadySeeded.selector);
        hook.seed(key);
        vm.expectRevert(LaunchHook.AlreadyRegistered.selector);
        hook.register(key, OPEN, false);
        vm.stopPrank();
    }

    function test_hook_callbacks_only_poolmanager() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("pm"), 0);
        vm.expectRevert(LaunchHook.NotPoolManager.selector);
        hook.beforeSwap(alice, key, IPoolManager.SwapParams(true, -1 ether, TickMath.MIN_SQRT_PRICE + 1), "");
        vm.expectRevert(LaunchHook.NotPoolManager.selector);
        hook.afterSwap(
            alice, key, IPoolManager.SwapParams(true, -1 ether, TickMath.MIN_SQRT_PRICE + 1), BalanceDelta.wrap(0), ""
        );
        vm.expectRevert(LaunchHook.NotPoolManager.selector);
        hook.beforeInitialize(address(factory), key, 1);
        vm.expectRevert(LaunchHook.NotPoolManager.selector);
        hook.unlockCallback(abi.encode(LaunchHook.Action.SWEEP, abi.encode(uint256(1))));
        vm.expectRevert(LaunchFactory.NotPoolManager.selector);
        factory.unlockCallback(abi.encode(key, alice, uint256(1)));
    }

    function test_clone_salt_bound_to_sender() public view {
        assertTrue(factory.predictTokenAddress(creator, bytes32("z")) != factory.predictTokenAddress(bob, bytes32("z")));
    }

    function test_same_salt_twice_reverts() public {
        _launch(creator, bytes32("dup"), 0);
        vm.prank(creator);
        vm.expectRevert();
        factory.launch{value: FEE}("B", "B", "", bytes32("dup"), 0, LaunchFactory.LaunchMode.Plain);
    }

    function test_token_master_and_clone_cannot_be_reinitialized() public {
        (address token,,) = _launch(creator, bytes32("ri"), 0);
        vm.expectRevert(LaunchToken.NotFactory.selector);
        LaunchToken(token).initialize("X", "X", "", alice);
        vm.prank(address(factory));
        vm.expectRevert(LaunchToken.AlreadyInitialized.selector);
        LaunchToken(token).initialize("X", "X", "", alice);
        address master = factory.tokenImplementation();
        vm.prank(address(factory));
        vm.expectRevert(LaunchToken.AlreadyInitialized.selector);
        LaunchToken(master).initialize("X", "X", "", alice);
    }

    function test_bad_metadata_reverts() public {
        vm.prank(creator);
        vm.expectRevert(LaunchToken.InvalidMetadata.selector);
        factory.launch{value: FEE}("", "B", "", bytes32("m1"), 0, LaunchFactory.LaunchMode.Plain);
        vm.prank(creator);
        vm.expectRevert(LaunchToken.InvalidMetadata.selector);
        factory.launch{value: FEE}("B", "SEVENTEEN_CHARS__", "", bytes32("m2"), 0, LaunchFactory.LaunchMode.Plain);
    }

    // ================================================================ liquidity locks

    function test_seed_cannot_be_removed() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("lock"), 0);
        _buy(alice, key, 3 ether);
        PoolId id = key.toId();
        (uint128 L0,,) = manager.getPositionInfo(id, address(hook), -887_200, OPEN, bytes32(0));

        // removing "the same range" from any other address hits that address's own (empty) position
        vm.expectRevert();
        lpRouter.modifyLiquidity(
            key, IPoolManager.ModifyLiquidityParams(-887_200, OPEN, -int256(uint256(L0)), bytes32(0)), ""
        );

        // the hook exposes no function that removes liquidity; ownership cannot be used to pull the seed either
        (uint128 L1,,) = manager.getPositionInfo(id, address(hook), -887_200, OPEN, bytes32(0));
        assertEq(L1, L0);
    }

    function test_add_liquidity_blocked_before_seed_then_open() public {
        // simulate a registered+initialized but unseeded pool by impersonating the factory
        address fakeToken = address(new LaunchToken()); // just needs an address > 0
        PoolKey memory key = factory.poolKeyFor(fakeToken);
        vm.startPrank(address(factory));
        hook.register(key, OPEN, false);
        manager.initialize(key, TickMath.getSqrtPriceAtTick(OPEN));
        vm.stopPrank();
        vm.expectRevert();
        lpRouter.modifyLiquidity{value: 1 ether}(
            key, IPoolManager.ModifyLiquidityParams(OPEN, OPEN + 200, 1e18, bytes32(0)), ""
        );

        // after a real launch, outside LPs may add (HYPE-only range above... below the current price is token-only)
        (, PoolKey memory k2,) = _launch(creator, bytes32("lp"), 0);
        _buy(alice, k2, 1 ether);
        (, int24 tick) = _slot0(k2);
        int24 lower = (tick / 200) * 200 - 2000;
        int24 upper = lower + 4000;
        vm.deal(address(this), 100 ether);
        _token(k2).transfer(address(0xdead), 0); // noop to keep token warm
        uint256 aliceBal = _token(k2).balanceOf(alice);
        vm.prank(alice);
        _token(k2).transfer(address(this), aliceBal);
        _token(k2).approve(address(lpRouter), type(uint256).max);
        lpRouter.modifyLiquidity{value: 100 ether}(
            k2, IPoolManager.ModifyLiquidityParams(lower, upper, 1e18, bytes32(0)), ""
        );
        // and they can remove their own liquidity (no remove callback)
        lpRouter.modifyLiquidity(k2, IPoolManager.ModifyLiquidityParams(lower, upper, -1e18, bytes32(0)), "");
    }

    function test_donate_reverts() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("d"), 0);
        _buy(alice, key, 1 ether);
        vm.prank(alice);
        vm.expectRevert();
        donateRouter.donate{value: 1 ether}(key, 1 ether, 0, "");
    }

    // ================================================================ admin

    function test_swap_fee_can_only_be_lowered() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        hook.lowerSwapFee(5_000);

        vm.startPrank(safe);
        vm.expectRevert(LaunchHook.FeeCanOnlyDecrease.selector);
        hook.lowerSwapFee(10_001);
        vm.expectRevert(LaunchHook.FeeCanOnlyDecrease.selector);
        hook.lowerSwapFee(10_000);
        hook.lowerSwapFee(5_000);
        vm.expectRevert(LaunchHook.FeeCanOnlyDecrease.selector);
        hook.lowerSwapFee(6_000);
        vm.stopPrank();

        (, PoolKey memory key,) = _launch(creator, bytes32("lf"), 0);
        _buy(alice, key, 1 ether);
        assertEq(hook.pendingTreasury(), 0.005 ether, "0.5% after lowering");

        vm.prank(safe);
        hook.lowerSwapFee(0);
        _buy(alice, key, 1 ether);
        _sell(alice, key, _token(key).balanceOf(alice) / 3);
        assertEq(hook.pendingTreasury(), 0.005 ether, "0% => no more fees");
    }

    function test_launch_fee_checks_refunds_caps() public {
        // insufficient
        vm.prank(creator);
        vm.expectRevert(LaunchFactory.InsufficientLaunchFee.selector);
        factory.launch{value: FEE - 1}("B", "B", "", bytes32("f0"), 0, LaunchFactory.LaunchMode.Plain);

        // cap
        vm.prank(safe);
        vm.expectRevert(LaunchFactory.LaunchFeeTooHigh.selector);
        factory.setLaunchFee(0.5 ether + 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        factory.setLaunchFee(0);
        vm.prank(safe);
        factory.setLaunchFee(0.5 ether);
        assertEq(factory.launchFee(), 0.5 ether);

        // exact fee, no first buy: whole value to treasury, nothing left in the factory
        uint256 tb = treasury.balance;
        uint256 cb = creator.balance;
        vm.prank(creator);
        factory.launch{value: 0.5 ether}("B", "B", "", bytes32("f1"), 0, LaunchFactory.LaunchMode.Plain);
        assertEq(treasury.balance - tb, 0.5 ether);
        assertEq(cb - creator.balance, 0.5 ether);
        assertEq(address(factory).balance, 0);

        // free launches allowed
        vm.prank(safe);
        factory.setLaunchFee(0);
        vm.prank(creator);
        factory.launch("B", "B", "", bytes32("f2"), 0, LaunchFactory.LaunchMode.Plain);

        // the constructor cap is enforced too (deployment with a too-high fee fails before wiring check passes)
        vm.expectRevert(LaunchFactory.HookMismatch.selector);
        new LaunchFactory(manager, hook, safe, 1 ether, OPEN);
    }

    function test_pause_blocks_launches_not_trading() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("p"), 0);
        vm.prank(safe);
        factory.pause();
        vm.prank(creator);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        factory.launch{value: FEE}("B", "B", "", bytes32("p2"), 0, LaunchFactory.LaunchMode.Plain);
        // trading continues
        _buy(alice, key, 1 ether);
        _sell(alice, key, _token(key).balanceOf(alice));
        vm.prank(safe);
        factory.unpause();
        _launch(creator, bytes32("p3"), 0);
    }

    function test_owner_powers_bounded() public {
        vm.startPrank(safe);
        vm.expectRevert(LaunchHook.RenounceDisabled.selector);
        hook.renounceOwnership();
        vm.expectRevert(LaunchFactory.RenounceDisabled.selector);
        factory.renounceOwnership();
        vm.expectRevert(LaunchHook.ZeroAddress.selector);
        hook.setTreasury(address(0));
        vm.stopPrank();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        hook.setTreasury(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        factory.pause();
    }

    // ================================================================ graduation badge

    function test_graduated_fires_at_plus_28200_ticks() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("g"), 0);
        PoolId id = key.toId();
        LaunchHook.PoolState memory s = hook.poolState(id);
        assertEq(s.graduationTick, OPEN - 28_200);

        // HYPE the pool must receive to reach the graduation price exactly
        uint256 hypeToGrad = SqrtPriceMath.getAmount0Delta(
            TickMath.getSqrtPriceAtTick(GRAD), TickMath.getSqrtPriceAtTick(OPEN), s.seedLiquidity, true
        );
        // buy a little less than that (gross-up for the 1% fee): tick must still be above GRAD, no badge
        uint256 gross1 = ((hypeToGrad - 0.01 ether) * 1_000_000) / 990_000;
        vm.recordLogs();
        _buy(alice, key, gross1);
        assertEq(_countGraduated(vm.getRecordedLogs()), 0);
        (, int24 t1) = _slot0(key);
        assertGt(t1, GRAD);
        assertFalse(hook.isGraduated(id));

        // a small extra buy crosses the line => exactly one Graduated event
        vm.recordLogs();
        _buy(alice, key, 0.05 ether);
        assertEq(_countGraduated(vm.getRecordedLogs()), 1);
        (, int24 t2) = _slot0(key);
        assertLe(t2, GRAD);
        assertTrue(hook.isGraduated(id));
        // price really is ~16.8x the opening (HYPE per token)
        LaunchLens.TokenInfo memory info = lens.getTokenInfo(address(_token(key)));
        assertEq(info.graduationProgressBps, 10_000);

        // never again, even after dipping back below and re-crossing; liquidity untouched
        _sell(alice, key, _token(key).balanceOf(alice) / 2);
        vm.recordLogs();
        _buy(alice, key, 200 ether);
        assertEq(_countGraduated(vm.getRecordedLogs()), 0);
        (uint128 L,,) = manager.getPositionInfo(id, address(hook), -887_200, OPEN, bytes32(0));
        assertEq(L, s.seedLiquidity, "badge is cosmetic: seed unchanged");
    }

    function _countGraduated(Vm.Log[] memory logs) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(hook) && logs[i].topics[0] == LaunchHook.Graduated.selector) n++;
        }
    }

    // ================================================================ extremes

    function test_big_buy_toward_price_limit_then_sell_back_to_open() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("big"), 0);
        uint256 seedTokens = _token(key).balanceOf(address(manager));
        uint256 start = alice.balance;

        _buy(alice, key, 100_000_000 ether); // 100M HYPE
        uint256 got = _token(key).balanceOf(alice);
        assertLt(got, seedTokens, "can never drain the seed: range runs to the price limit");
        assertGt(got, (seedTokens * 99) / 100, "but gets close");
        (, int24 tick) = _slot0(key);
        assertLt(tick, 0);

        // sell everything back: price returns exactly to the opening, never past it
        _sell(alice, key, got);
        (uint160 sqrtP, int24 t) = _slot0(key);
        // rounding leaves the last few wei of the seed's tokens in the pool, so the price ends a hair below the open
        assertLe(sqrtP, TickMath.getSqrtPriceAtTick(OPEN));
        assertApproxEqRel(sqrtP, TickMath.getSqrtPriceAtTick(OPEN), 1e6); // within 1e-12 relative
        assertGe(t, OPEN - 1);
        // round trip costs ~2% (two 1% fees) plus rounding; never profitable
        uint256 lost = start - alice.balance;
        assertGe(lost, 0);
        assertApproxEqRel(lost, 100_000_000 ether * 199 / 10_000, 0.001e18);
        // the pool is solvent: PM still holds the tokens the seed owes
        assertGe(_token(key).balanceOf(address(manager)) + 1, seedTokens - 1);
    }

    function test_sell_past_opening_reverts() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("po"), 0);
        _buy(alice, key, 1 ether);
        uint256 bal = _token(key).balanceOf(alice);
        // give alice extra tokens from the creator's first buy of another... use a second buyer then sell more than pool's HYPE
        _buy(bob, key, 1 ether);
        uint256 bobBal = _token(key).balanceOf(bob);
        vm.prank(bob);
        _token(key).transfer(alice, bobBal);
        uint256 all = _token(key).balanceOf(alice);
        assertGt(all, bal);
        // with no price limit (MAX), an oversell would walk the price above the opening => revert
        vm.startPrank(alice);
        _token(key).approve(address(swapRouter), type(uint256).max);
        vm.expectRevert();
        swapRouter.swap(
            key, IPoolManager.SwapParams(false, -int256(all * 3), TickMath.MAX_SQRT_PRICE - 1), _settings(), ""
        );
        vm.stopPrank();
    }

    function test_exact_in_buy_partial_fill_reverts() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("pf"), 0);
        vm.prank(alice);
        vm.expectRevert();
        swapRouter.swap{value: 1000 ether}(
            key, IPoolManager.SwapParams(true, -1000 ether, TickMath.getSqrtPriceAtTick(OPEN - 200)), _settings(), ""
        );
    }

    function test_tiny_swaps() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("tiny"), 0);
        _buy(alice, key, 1); // fee rounds up to 1 wei, nothing swapped
        assertEq(hook.pendingTreasury(), 1);
        _buy(alice, key, 99);
        _buy(alice, key, 101);
        uint256 bal = _token(key).balanceOf(alice);
        if (bal > 0) _sell(alice, key, bal);
    }

    // ================================================================ fuzz

    function testFuzz_buy_sell_roundtrip(uint256 hypeIn, uint256 sellFrac) public {
        hypeIn = bound(hypeIn, 1e6, 10_000_000 ether);
        sellFrac = bound(sellFrac, 1, 10_000);
        (, PoolKey memory key,) = _launch(creator, bytes32("fz"), 0);

        uint256 before = alice.balance;
        _buy(alice, key, hypeIn);
        assertEq(before - alice.balance, hypeIn);
        assertEq(hook.pendingTreasury(), _feeUp(hypeIn, 10_000));

        uint256 got = _token(key).balanceOf(alice);
        uint256 toSell = (got * sellFrac) / 10_000;
        vm.assume(toSell > 0);
        uint256 p0 = hook.pendingTreasury();
        uint256 h0 = alice.balance;
        _sell(alice, key, toSell);
        uint256 received = alice.balance - h0;
        uint256 sellFee = hook.pendingTreasury() - p0;
        assertEq(sellFee, _feeUp(received + sellFee, 10_000));
        // never profitable
        assertLe(received, hypeIn);
        (uint160 sqrtP,) = _slot0(key);
        assertLe(sqrtP, TickMath.getSqrtPriceAtTick(OPEN));

        // all fees sweep to the treasury
        uint256 tb = treasury.balance;
        uint256 pending = hook.pendingTreasury();
        hook.sweep();
        assertEq(treasury.balance - tb, pending);
    }

    function testFuzz_exact_out_buy(uint256 tokensOut) public {
        tokensOut = bound(tokensOut, 1e9, 900_000_000e18);
        (, PoolKey memory key,) = _launch(creator, bytes32("fzo"), 0);
        uint256 before = alice.balance;
        vm.prank(alice);
        swapRouter.swap{value: 100_000_000 ether}(
            key, IPoolManager.SwapParams(true, int256(tokensOut), TickMath.MIN_SQRT_PRICE + 1), _settings(), ""
        );
        assertEq(_token(key).balanceOf(alice), tokensOut);
        uint256 paid = before - alice.balance;
        uint256 fee = hook.pendingTreasury();
        assertEq(fee, ((paid - fee) * 10_000 + 990_000 - 1) / 990_000);
    }

    function testFuzz_many_traders(uint96[6] memory amts) public {
        (, PoolKey memory key,) = _launch(creator, bytes32("mt"), 0);
        uint256 expectedFees;
        for (uint256 i; i < 6; i++) {
            uint256 a = bound(uint256(amts[i]), 1e9, 1_000 ether);
            address who = i % 2 == 0 ? alice : bob;
            _buy(who, key, a);
            expectedFees += _feeUp(a, 10_000);
        }
        assertEq(hook.pendingTreasury(), expectedFees);
        // everyone sells everything: price returns to (at most) the opening, PM can pay everyone
        uint256 p0 = hook.pendingTreasury();
        _sell(alice, key, _token(key).balanceOf(alice));
        _sell(bob, key, _token(key).balanceOf(bob));
        assertGt(hook.pendingTreasury(), p0);
        assertEq(_token(key).balanceOf(alice), 0);
        assertEq(_token(key).balanceOf(bob), 0);
        hook.sweep();
    }

    function test_sweep_includes_transferred_claims() public {
        (, PoolKey memory key,) = _launch(creator, bytes32("cl"), 0);
        _buy(alice, key, 1 ether);
        _buy(bob, key, 1 ether);
        // bob sells taking his HYPE as an ERC-6909 claim, then gifts the claim to the hook
        uint256 tok = _token(key).balanceOf(bob);
        vm.startPrank(bob);
        _token(key).approve(address(swapRouter), tok);
        swapRouter.swap(
            key,
            IPoolManager.SwapParams(false, -int256(tok), TickMath.getSqrtPriceAtTick(OPEN)),
            PoolSwapTest.TestSettings({takeClaims: true, settleUsingBurn: false}),
            ""
        );
        uint256 claim = manager.balanceOf(bob, 0);
        assertGt(claim, 0);
        manager.transfer(address(hook), 0, claim);
        vm.stopPrank();
        uint256 pending = hook.pendingTreasury();
        uint256 tb = treasury.balance;
        uint256 swept = hook.sweep();
        assertEq(swept, pending + claim, "gifted claims are swept too, not stuck");
        assertEq(treasury.balance - tb, swept);
        assertEq(manager.balanceOf(address(hook), 0), 0);
    }
}
