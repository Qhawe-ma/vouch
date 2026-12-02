// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {LaunchHook} from "./LaunchHook.sol";
import {LaunchConstants} from "./libraries/LaunchConstants.sol";

/// @title LaunchRouter
/// @notice Native-HYPE router for launchpad coins only. The buyer is ALWAYS msg.sender: coins are delivered to
///         msg.sender and msg.sender is passed to the hook in hookData, so NoJeet coin fees are locked for the wallet
///         that actually bought (claimable after 24h of holding). Works for Plain pools too (hookData is ignored there).
/// @dev Holds no funds between transactions; unspent HYPE is refunded in the same call. Sells pull coins with
///      transferFrom (approve this router first).
contract LaunchRouter is IUnlockCallback, ReentrancyGuardTransient {
    using SafeCast for int128;
    using SafeCast for uint256;
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;

    enum Kind {
        BUY_EXACT_IN,
        BUY_EXACT_OUT,
        SELL_EXACT_IN,
        SELL_EXACT_OUT
    }

    struct Order {
        Kind kind;
        PoolKey key;
        address user;
        uint256 amount; // exact side
        uint256 limit; // min out (exact-in) or max in (exact-out)
    }

    IPoolManager public immutable poolManager;
    LaunchHook public immutable hook;

    error NotPoolManager();
    error Expired();
    error UnknownToken();
    error ZeroAmount();
    error TooLittleReceived();
    error TooMuchRequested();
    error NativeTransferFailed();

    constructor(IPoolManager _poolManager, LaunchHook _hook) {
        poolManager = _poolManager;
        hook = _hook;
    }

    modifier checkDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert Expired();
        _;
    }

    // ---------------------------------------------------------------- buys (native HYPE in)

    /// @notice Spend exactly msg.value HYPE (gross, incl. the 1% fee) on `token`.
    function buyExactIn(address token, uint256 minTokensOut, uint256 deadline)
        external
        payable
        nonReentrant
        checkDeadline(deadline)
        returns (uint256 tokensOut)
    {
        if (msg.value == 0) revert ZeroAmount();
        (, tokensOut) = _run(Order(Kind.BUY_EXACT_IN, _key(token), msg.sender, msg.value, minTokensOut));
    }

    /// @notice Receive exactly `tokensOut` (net of any NoJeet coin fee); pay at most msg.value HYPE, rest refunded.
    function buyExactOut(address token, uint256 tokensOut, uint256 deadline)
        external
        payable
        nonReentrant
        checkDeadline(deadline)
        returns (uint256 hypeIn)
    {
        if (tokensOut == 0) revert ZeroAmount();
        (hypeIn,) = _run(Order(Kind.BUY_EXACT_OUT, _key(token), msg.sender, tokensOut, msg.value));
        if (msg.value > hypeIn) _sendNative(msg.sender, msg.value - hypeIn);
    }

    // ---------------------------------------------------------------- sells (native HYPE out)

    /// @notice Sell up to `tokensIn` (fewer if the price would pass the opening) for at least `minHypeOut` net.
    function sellExactIn(address token, uint256 tokensIn, uint256 minHypeOut, uint256 deadline)
        external
        nonReentrant
        checkDeadline(deadline)
        returns (uint256 hypeOut)
    {
        if (tokensIn == 0) revert ZeroAmount();
        (hypeOut,) = _run(Order(Kind.SELL_EXACT_IN, _key(token), msg.sender, tokensIn, minHypeOut));
    }

    /// @notice Receive exactly `hypeOut` net HYPE, spending at most `maxTokensIn`.
    function sellExactOut(address token, uint256 hypeOut, uint256 maxTokensIn, uint256 deadline)
        external
        nonReentrant
        checkDeadline(deadline)
        returns (uint256 tokensIn)
    {
        if (hypeOut == 0) revert ZeroAmount();
        (, tokensIn) = _run(Order(Kind.SELL_EXACT_OUT, _key(token), msg.sender, hypeOut, maxTokensIn));
    }

    // ---------------------------------------------------------------- internals

    /// @return a buys: HYPE paid; sells: HYPE received.  b buys: coins received; sells: coins paid.
    function _run(Order memory o) internal returns (uint256 a, uint256 b) {
        (a, b) = abi.decode(poolManager.unlock(abi.encode(o)), (uint256, uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        Order memory o = abi.decode(data, (Order));
        bool buy = o.kind == Kind.BUY_EXACT_IN || o.kind == Kind.BUY_EXACT_OUT;
        bool exactIn = o.kind == Kind.BUY_EXACT_IN || o.kind == Kind.SELL_EXACT_IN;

        BalanceDelta d = poolManager.swap(
            o.key,
            IPoolManager.SwapParams({
                zeroForOne: buy,
                amountSpecified: exactIn ? -o.amount.toInt256() : o.amount.toInt256(),
                // buys: no limit (the seed runs to the price limit); sells: never past the opening price
                sqrtPriceLimitX96: buy
                    ? TickMath.MIN_SQRT_PRICE + 1
                    : hook.poolState(o.key.toId()).openingSqrtPriceX96
            }),
            buy ? abi.encode(o.user) : bytes("")
        );

        if (buy) {
            uint256 hypeIn = (-d.amount0()).toUint128();
            uint256 tokensOut = d.amount1().toUint128();
            if (o.kind == Kind.BUY_EXACT_IN) {
                if (tokensOut < o.limit) revert TooLittleReceived();
            } else {
                if (hypeIn > o.limit) revert TooMuchRequested();
                if (tokensOut != o.amount) revert TooLittleReceived();
            }
            poolManager.settle{value: hypeIn}();
            poolManager.take(o.key.currency1, o.user, tokensOut);
            return abi.encode(hypeIn, tokensOut);
        } else {
            uint256 hypeOut = d.amount0().toUint128();
            uint256 tokensIn = (-d.amount1()).toUint128();
            if (o.kind == Kind.SELL_EXACT_IN) {
                if (hypeOut < o.limit) revert TooLittleReceived();
            } else {
                if (tokensIn > o.limit) revert TooMuchRequested();
                if (hypeOut != o.amount) revert TooLittleReceived();
            }
            poolManager.sync(o.key.currency1);
            IERC20(Currency.unwrap(o.key.currency1)).safeTransferFrom(o.user, address(poolManager), tokensIn);
            poolManager.settle();
            if (hypeOut != 0) poolManager.take(CurrencyLibrary.ADDRESS_ZERO, o.user, hypeOut);
            return abi.encode(hypeOut, tokensIn);
        }
    }

    function _key(address token) internal view returns (PoolKey memory key) {
        PoolId id = hook.poolIdOf(token);
        LaunchHook.PoolState memory s = hook.poolState(id);
        if (!s.registered || !s.seeded || s.token != token) revert UnknownToken();
        key = PoolKey({
            currency0: CurrencyLibrary.ADDRESS_ZERO,
            currency1: Currency.wrap(token),
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: LaunchConstants.TICK_SPACING,
            hooks: IHooks(address(hook))
        });
    }

    function _sendNative(address to, uint256 amount) internal {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert NativeTransferFailed();
    }
}
