// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";
import {PoolDonateTest} from "v4-core/test/PoolDonateTest.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";

import {LaunchToken} from "../../src/LaunchToken.sol";
import {LaunchHook} from "../../src/LaunchHook.sol";
import {LaunchFactory} from "../../src/LaunchFactory.sol";
import {LaunchLens} from "../../src/LaunchLens.sol";
import {HookMiner} from "../../script/utils/HookMiner.sol";
import {LaunchpadConfig} from "../../script/utils/LaunchpadDeployer.sol";

abstract contract LaunchpadTestBase is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager manager;
    LaunchHook hook;
    LaunchFactory factory;
    LaunchLens lens;
    PoolSwapTest swapRouter;
    PoolModifyLiquidityTest lpRouter;
    PoolDonateTest donateRouter;

    bool forked;
    address safe = makeAddr("safe");
    address treasury = makeAddr("treasury");
    address creator = makeAddr("creator");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    int24 constant OPEN = LaunchpadConfig.DEFAULT_OPENING_TICK;
    int24 constant GRAD = OPEN - 28_200;
    uint256 constant FEE = LaunchpadConfig.DEFAULT_LAUNCH_FEE;
    uint256 constant SUPPLY = 1_000_000_000e18;

    receive() external payable {}

    function setUp() public virtual {
        _selectChain();
        _deployLaunchpad();
        swapRouter = new PoolSwapTest(manager);
        lpRouter = new PoolModifyLiquidityTest(manager);
        donateRouter = new PoolDonateTest(manager);
        vm.deal(creator, 1_000_000 ether);
        vm.deal(alice, 1_000_000_000 ether);
        vm.deal(bob, 1_000_000 ether);
    }

    function _selectChain() internal {
        bool useFork = vm.envOr("USE_FORK", true);
        string memory url = vm.envOr("ELYSIUM_RPC_URL", string("https://rpc.elysium.kinetiq.xyz"));
        if (useFork) {
            try vm.createSelectFork(url) returns (uint256) {
                if (LaunchpadConfig.POOL_MANAGER.code.length > 0) {
                    forked = true;
                    manager = IPoolManager(LaunchpadConfig.POOL_MANAGER);
                    return;
                }
            } catch {}
        }
        // fallback: fresh local PoolManager (v4-core v4.0.0)
        manager = new PoolManager(address(this));
    }

    function _deployLaunchpad() internal {
        // hook is deployed (CREATE2) first, factory right after (CREATE) => factory nonce = current + 1
        address predictedFactory = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        bytes memory args = abi.encode(manager, predictedFactory, safe, treasury);
        (address hookAddr, bytes32 salt) =
            HookMiner.find(address(this), LaunchpadConfig.HOOK_FLAGS, type(LaunchHook).creationCode, args, 0);
        hook = new LaunchHook{salt: salt}(manager, predictedFactory, safe, treasury);
        require(address(hook) == hookAddr, "hook addr");
        factory = new LaunchFactory(manager, hook, safe, FEE, OPEN);
        require(address(factory) == predictedFactory, "factory addr");
        lens = new LaunchLens(factory);
    }

    // ------------------------------------------------------------ helpers

    function _launch(address who, bytes32 salt, uint256 firstBuy)
        internal
        returns (address token, PoolKey memory key, uint256 out)
    {
        return _launchMode(who, salt, firstBuy, LaunchFactory.LaunchMode.Plain);
    }

    function _launchMode(address who, bytes32 salt, uint256 firstBuy, LaunchFactory.LaunchMode mode)
        internal
        returns (address token, PoolKey memory key, uint256 out)
    {
        PoolId id;
        vm.prank(who);
        (token, id, out) = factory.launch{value: FEE + firstBuy}("Butterfly", "BFLY", "ipfs://cid", salt, 0, mode);
        key = factory.poolKeyFor(token);
        assertEq(PoolId.unwrap(key.toId()), PoolId.unwrap(id));
    }

    function _settings() internal pure returns (PoolSwapTest.TestSettings memory) {
        return PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false});
    }

    /// exact-in buy (HYPE -> token)
    function _buy(address who, PoolKey memory key, uint256 hypeIn) internal returns (BalanceDelta d) {
        vm.prank(who);
        d = swapRouter.swap{value: hypeIn}(
            key,
            IPoolManager.SwapParams({
                zeroForOne: true, amountSpecified: -int256(hypeIn), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            _settings(),
            ""
        );
    }

    /// exact-in sell (token -> HYPE), limited to the opening price
    function _sell(address who, PoolKey memory key, uint256 tokensIn) internal returns (BalanceDelta d) {
        vm.startPrank(who);
        LaunchToken(address(uint160(key.currency1.toId()))).approve(address(swapRouter), tokensIn);
        d = swapRouter.swap(
            key,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -int256(tokensIn),
                sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(OPEN)
            }),
            _settings(),
            ""
        );
        vm.stopPrank();
    }

    function _slot0(PoolKey memory key) internal view returns (uint160 sqrtP, int24 tick) {
        (sqrtP, tick,,) = manager.getSlot0(key.toId());
    }

    function _token(PoolKey memory key) internal pure returns (LaunchToken) {
        return LaunchToken(address(uint160(key.currency1.toId())));
    }

    function _feeUp(uint256 x, uint256 pips) internal pure returns (uint256) {
        return (x * pips + 1_000_000 - 1) / 1_000_000;
    }
}
