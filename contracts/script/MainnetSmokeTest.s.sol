// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Script.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";

import {LaunchFactory} from "../src/LaunchFactory.sol";
import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchToken} from "../src/LaunchToken.sol";
import {LaunchpadConfig} from "./utils/LaunchpadDeployer.sol";
import {Preflight} from "./utils/Preflight.sol";

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
}

interface IPermit2 {
    function approve(address token, address spender, uint160 amount, uint48 expiration) external;
}

interface IV4Quoter {
    struct QuoteExactSingleParams {
        PoolKey poolKey;
        bool zeroForOne;
        uint128 exactAmount;
        bytes hookData;
    }

    function quoteExactInputSingle(QuoteExactSingleParams memory params)
        external
        returns (uint256 amountOut, uint256 gasEstimate);
}

/// @notice Small-funds MAINNET smoke test against an already deployed factory:
///   1. launch one coin (pays launchFee, optional tiny first buy)
///   2. tiny BUY through the real Universal Router 2.2.0 (native HYPE in)
///   3. SELL part of the bag back through the Universal Router (Permit2)
///   4. optional sweep() of the 1% fees to the treasury
///
///   forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT            # simulate
///   forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast # for real
///
/// Env: FACTORY (required); TOKEN_NAME / TOKEN_SYMBOL / TOKEN_URI; FIRST_BUY_WEI (default 0.001 HYPE);
///      BUY_WEI (default 0.002 HYPE); SELL_BPS (default 5000 = half the bag); SLIPPAGE_BPS (default 300); DO_SWEEP (default true)
/// Quotes come from the real V4Quoter and are evaluated OUTSIDE the broadcast (simulation only, never sent).
contract MainnetSmokeTest is Preflight {
    // UR 2.2.0 V4Router single-swap params (per-hop price check field included; verified on a mainnet fork)
    struct ExactInputSingleParams {
        PoolKey poolKey;
        bool zeroForOne;
        uint128 amountIn;
        uint128 amountOutMinimum;
        uint256 minHopPriceX36;
        bytes hookData;
    }

    uint8 constant V4_SWAP = 0x10;
    uint8 constant SWAP_EXACT_IN_SINGLE = 0x06;
    uint8 constant SETTLE_ALL = 0x0c;
    uint8 constant TAKE_ALL = 0x0f;

    IUniversalRouter constant UR = IUniversalRouter(LaunchpadConfig.UNIVERSAL_ROUTER);
    IV4Quoter constant QUOTER = IV4Quoter(LaunchpadConfig.QUOTER);

    LaunchFactory factory;
    address me;
    uint256 slip;

    function run() external {
        _requireMainnet();
        _checkV4Mainnet();
        factory = LaunchFactory(vm.envAddress("FACTORY"));
        _requireCode(address(factory), "FACTORY");
        require(address(factory.poolManager()) == LaunchpadConfig.POOL_MANAGER, "factory points at another PoolManager");

        uint256 firstBuy = vm.envOr("FIRST_BUY_WEI", uint256(0.001 ether));
        uint256 buyWei = vm.envOr("BUY_WEI", uint256(0.002 ether));
        uint256 sellBps = vm.envOr("SELL_BPS", uint256(5000));
        slip = vm.envOr("SLIPPAGE_BPS", uint256(300));
        require(sellBps <= 10_000 && slip < 10_000, "bad SELL_BPS / SLIPPAGE_BPS");

        PoolKey memory key = _launch(firstBuy, buyWei);
        if (buyWei > 0) _buy(key, buyWei);
        _sell(key, sellBps);
        _sweep();
        console2.log("token balance left", LaunchToken(Currency.unwrap(key.currency1)).balanceOf(me));
        console2.log("wallet HYPE after (wei)", me.balance);
    }

    function _launch(uint256 firstBuy, uint256 buyWei) internal returns (PoolKey memory key) {
        uint256 fee = factory.launchFee();
        vm.startBroadcast();
        (, me,) = vm.readCallers();
        console2.log("wallet           ", me);
        console2.log("wallet HYPE (wei)", me.balance);
        console2.log("launchFee (wei)  ", fee);
        require(me.balance > fee + firstBuy + buyWei, "wallet balance below launchFee + FIRST_BUY_WEI + BUY_WEI");
        (address token, PoolId poolId, uint256 firstOut) = factory.launch{value: fee + firstBuy}(
            vm.envOr("TOKEN_NAME", string("Launchpad Smoke Test")),
            vm.envOr("TOKEN_SYMBOL", string("SMOKE")),
            vm.envOr("TOKEN_URI", string("")),
            keccak256(abi.encode(me, block.timestamp, block.number)),
            0,
            LaunchFactory.LaunchMode.Plain
        );
        vm.stopBroadcast();
        key = factory.poolKeyFor(token);
        console2.log("token            ", token);
        console2.log("poolId:");
        console2.logBytes32(PoolId.unwrap(poolId));
        console2.log("first-buy tokens ", firstOut);
    }

    function _buy(PoolKey memory key, uint256 buyWei) internal {
        (uint256 q,) = QUOTER.quoteExactInputSingle(IV4Quoter.QuoteExactSingleParams(key, true, uint128(buyWei), ""));
        uint128 minOut = uint128((q * (10_000 - slip)) / 10_000);
        bytes[] memory inputs = _inputs(key, true, uint128(buyWei), minOut);
        vm.startBroadcast();
        UR.execute{value: buyWei}(abi.encodePacked(V4_SWAP), inputs, block.timestamp + 600);
        vm.stopBroadcast();
        console2.log("UR buy: HYPE in / quoted tokens", buyWei, q);
    }

    function _sell(PoolKey memory key, uint256 sellBps) internal {
        address token = Currency.unwrap(key.currency1);
        uint256 sellAmt = (LaunchToken(token).balanceOf(me) * sellBps) / 10_000;
        if (sellAmt == 0) return;
        (uint256 q,) = QUOTER.quoteExactInputSingle(IV4Quoter.QuoteExactSingleParams(key, false, uint128(sellAmt), ""));
        bytes[] memory inputs = _inputs(key, false, uint128(sellAmt), uint128((q * (10_000 - slip)) / 10_000));
        uint256 hypeBefore = me.balance;
        vm.startBroadcast();
        LaunchToken(token).approve(LaunchpadConfig.PERMIT2, sellAmt);
        IPermit2(LaunchpadConfig.PERMIT2).approve(token, address(UR), uint160(sellAmt), uint48(block.timestamp + 3600));
        UR.execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp + 600);
        vm.stopBroadcast();
        console2.log("UR sell: tokens in / quoted HYPE out", sellAmt, q);
        console2.log("UR sell: wallet HYPE delta (simulated, before gas)", me.balance - hypeBefore);
    }

    function _sweep() internal {
        LaunchHook hook = factory.hook();
        uint256 pending = hook.pendingTreasury();
        console2.log("hook pendingTreasury (wei)", pending);
        if (vm.envOr("DO_SWEEP", true) && pending > 0) {
            vm.startBroadcast();
            hook.sweep();
            vm.stopBroadcast();
            console2.log("swept to treasury", hook.treasury());
        }
    }

    function _inputs(PoolKey memory key, bool zeroForOne, uint128 amountIn, uint128 minOut)
        internal
        pure
        returns (bytes[] memory inputs)
    {
        bytes memory actions = abi.encodePacked(SWAP_EXACT_IN_SINGLE, SETTLE_ALL, TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(ExactInputSingleParams(key, zeroForOne, amountIn, minOut, 0, ""));
        (Currency cin, Currency cout) = zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        params[1] = abi.encode(cin, uint256(amountIn));
        params[2] = abi.encode(cout, uint256(minOut));
        inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
    }
}
