// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {LaunchpadTestBase} from "./utils/LaunchpadTestBase.sol";
import {LaunchpadConfig} from "../script/utils/LaunchpadDeployer.sol";

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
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

interface IPermit2Approve {
    function approve(address token, address spender, uint160 amount, uint48 expiration) external;
}

/// @notice Fork-only: trades through the REAL Universal Router 2.2.0 deployed on Elysium (native HYPE in/out),
///         proving the hook's return-delta fees work with the production router path used by wallets/terminals.
contract UniversalRouterForkTest is LaunchpadTestBase {
    // newer V4Router single-swap params (with per-hop slippage)
    struct ExactInputSingleParamsV2 {
        PoolKey poolKey;
        bool zeroForOne;
        uint128 amountIn;
        uint128 amountOutMinimum;
        uint256 minHopPriceX36;
        bytes hookData;
    }
    // original v4 V4Router single-swap params

    struct ExactInputSingleParamsV1 {
        PoolKey poolKey;
        bool zeroForOne;
        uint128 amountIn;
        uint128 amountOutMinimum;
        bytes hookData;
    }

    uint8 constant V4_SWAP = 0x10;
    uint8 constant SWAP_EXACT_IN_SINGLE = 0x06;
    uint8 constant SETTLE_ALL = 0x0c;
    uint8 constant TAKE_ALL = 0x0f;

    IUniversalRouter ur = IUniversalRouter(LaunchpadConfig.UNIVERSAL_ROUTER);

    function _input(PoolKey memory key, bool zeroForOne, uint128 amountIn, bool v2)
        internal
        pure
        returns (bytes memory)
    {
        bytes memory actions = abi.encodePacked(SWAP_EXACT_IN_SINGLE, SETTLE_ALL, TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = v2
            ? abi.encode(ExactInputSingleParamsV2(key, zeroForOne, amountIn, 0, 0, ""))
            : abi.encode(ExactInputSingleParamsV1(key, zeroForOne, amountIn, 0, ""));
        (Currency cin, Currency cout) = zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        params[1] = abi.encode(cin, uint256(amountIn));
        params[2] = abi.encode(cout, uint256(0));
        return abi.encode(actions, params);
    }

    function _exec(PoolKey memory key, bool zeroForOne, uint128 amountIn, uint256 value) internal returns (bool ok) {
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = _input(key, zeroForOne, amountIn, true);
        vm.prank(alice);
        try ur.execute{value: value}(abi.encodePacked(V4_SWAP), inputs, block.timestamp + 60) {
            return true;
        } catch {
            inputs[0] = _input(key, zeroForOne, amountIn, false);
            vm.prank(alice);
            try ur.execute{value: value}(abi.encodePacked(V4_SWAP), inputs, block.timestamp + 60) {
                console2.log("UR accepted the v1 (no minHopPrice) param layout");
                return true;
            } catch {
                return false;
            }
        }
    }

    function test_fork_universal_router_buy_and_sell() public {
        if (!forked) {
            console2.log("skipped: not on an Elysium fork");
            return;
        }
        (, PoolKey memory key,) = _launch(creator, bytes32("ur"), 0);

        uint256 before = alice.balance;
        assertTrue(_exec(key, true, 1 ether, 1 ether), "UR buy failed");
        assertEq(before - alice.balance, 1 ether);
        assertEq(hook.pendingTreasury(), 0.01 ether, "1% buy fee via UR");
        uint256 bal = _token(key).balanceOf(alice);
        assertGt(bal, 0);

        // sell half via Permit2 -> UR
        vm.startPrank(alice);
        _token(key).approve(LaunchpadConfig.PERMIT2, type(uint256).max);
        IPermit2Approve(LaunchpadConfig.PERMIT2)
            .approve(address(_token(key)), address(ur), type(uint160).max, uint48(block.timestamp + 3600));
        vm.stopPrank();
        uint256 h0 = alice.balance;
        uint256 p0 = hook.pendingTreasury();
        assertTrue(_exec(key, false, uint128(bal / 2), 0), "UR sell failed");
        uint256 received = alice.balance - h0;
        uint256 fee = hook.pendingTreasury() - p0;
        assertGt(received, 0);
        assertEq(fee, _feeUp(received + fee, 10_000), "1% sell fee via UR");
        assertEq(_token(key).balanceOf(alice), bal - bal / 2);
    }

    function test_fork_quoter_matches_real_buy() public {
        if (!forked) {
            console2.log("skipped: not on an Elysium fork");
            return;
        }
        (, PoolKey memory key,) = _launch(creator, bytes32("q"), 0);
        IV4Quoter q = IV4Quoter(0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5);
        (uint256 quoted,) = q.quoteExactInputSingle(IV4Quoter.QuoteExactSingleParams(key, true, 1 ether, ""));
        BalanceDelta d = _buy(alice, key, 1 ether);
        assertEq(quoted, uint256(int256(d.amount1())), "quoter includes the hook fee");
    }
}
