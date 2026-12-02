// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary, toBeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {LaunchToken} from "./LaunchToken.sol";
import {ILockNotifier} from "./interfaces/ILockNotifier.sol";
import {LaunchConstants} from "./libraries/LaunchConstants.sol";

/// @title LaunchHook
/// @notice Uniswap v4 hook for the Elysium launchpad.
///         - Only the factory can initialize pools that use this hook, and only pools it registered first.
///         - Owns every coin's token-only seed position [-887200, openingTick]. There is NO code path that removes it.
///         - Takes a platform swap fee (max 1%, can only be lowered) in native HYPE on every buy and sell, via
///           return deltas, held as PoolManager ERC-6909 claims and swept only to the treasury.
///         - Emits a cosmetic `Graduated` event once the price is 28,200 ticks above the opening price.
///         - Blocks donations, blocks adding liquidity before the seed is in, blocks sells that push the price
///           above the opening (where the seed has no liquidity).
///         - Optional per-pool NoJeet mode: an extra buy fee skimmed IN THE COIN (50% at launch, linear to 1% at 24h,
///           1% after). Buys through our LaunchRouter (or the factory's first buy) lock the slice for the buyer for 24h;
///           it is claimable only if the buying wallet makes no outgoing transfer meanwhile. Buys from any other
///           sender pay the same skim with no claim (forfeited). Forfeited coins can only be burned or swept to the
///           treasury by the owner (Safe); active and claimable locks can never be touched.
/// @dev Pool layout: currency0 = native HYPE (address(0)), currency1 = coin, fee = dynamic flag (LP fee stays 0),
///      tickSpacing = 200. v4 price = currency1 per currency0 = tokens per HYPE, so BUYS (zeroForOne) move the tick DOWN.
contract LaunchHook is IHooks, IUnlockCallback, ILockNotifier, Ownable2Step {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using SafeCast for uint256;
    using SafeCast for int128;
    using SafeERC20 for IERC20;

    // ---------------------------------------------------------------- types

    struct PoolState {
        address token;
        int24 openingTick;
        int24 graduationTick;
        uint160 openingSqrtPriceX96;
        uint128 seedLiquidity;
        bool registered;
        bool seeded;
        bool graduated;
        bool noJeet;
        uint64 poolCreatedAt; // NoJeet fee clock: the launch block timestamp
    }

    /// @dev One NoJeet lock slice. Locks of a wallet are kept in time order (oldest first).
    struct Lock {
        uint128 amount;
        uint64 unlockAt;
    }

    /// @dev Per (coin, wallet) lock book. At most MAX_LOCKS active slices; matured slices are folded into `claimable`.
    struct LockBook {
        uint128 claimable;
        uint8 count;
        Lock[16] locks;
    }

    enum Action {
        SEED,
        SWEEP
    }

    // ---------------------------------------------------------------- constants / immutables

    /// @notice ERC-6909 id of native HYPE inside the PoolManager (CurrencyLibrary.ADDRESS_ZERO.toId()).
    uint256 internal constant NATIVE_ID = 0;

    /// @notice NoJeet coin fee (plan 2.4.1), whole basis points:
    ///         elapsed < 86400: fee_bps = 5000 - (4900 * elapsed) / 86400 (integer division); afterwards 100 forever.
    uint256 public constant COIN_FEE_START_BPS = 5000;
    uint256 public constant COIN_FEE_END_BPS = 100;
    uint256 public constant COIN_FEE_DECAY = 86_400;
    /// @notice NoJeet holding period for each locked slice.
    uint256 public constant LOCK_DURATION = 24 hours;

    // Decided (Qhawe, 1 Dec 2026): per-buy claim clock (each slice unlocks LOCK_DURATION after its own buy), and once
    // a coin is COIN_FEE_DECAY old the flat 1% coin fee goes straight to the treasury (not locked, not claimable).
    /// @notice Max active lock slices per wallet per coin (gas bound). Extra buys merge into the newest slice.
    uint256 public constant MAX_LOCKS = 16;

    IPoolManager public immutable poolManager;
    address public immutable factory;
    /// @notice Our LaunchRouter: deployed by the factory as its 2nd CREATE (nonce 2). Its hookData is trusted.
    address public immutable router;

    // ---------------------------------------------------------------- storage

    /// @notice Recipient of all swap fees (a Gnosis Safe).
    address public treasury;
    /// @notice Current platform swap fee in pips. Starts at the 1% cap; can only go down.
    uint24 public swapFeePips;
    /// @notice Swap fees collected (as ERC-6909 native claims held by this hook) and not yet swept.
    uint256 public pendingTreasury;

    mapping(PoolId => PoolState) internal _pools;
    /// @notice Pool id of a launched token (zero if unknown).
    mapping(address token => PoolId) public poolIdOf;

    /// @dev NoJeet lock books.
    mapping(address token => mapping(address wallet => LockBook)) internal _books;
    /// @notice NoJeet: coins held by this hook for locks (active + matured-unclaimed + claimable), per coin.
    mapping(address token => uint256) public lockedTotal;
    /// @notice NoJeet: forfeited coins held by this hook, per coin. Only the owner can burn or sweep these.
    mapping(address token => uint256) public forfeited;

    // ---------------------------------------------------------------- events

    event PoolRegistered(PoolId indexed poolId, address indexed token, int24 openingTick);
    event PoolSeeded(PoolId indexed poolId, uint128 liquidity, uint256 tokensIn, uint256 dustBurned);
    event FeeTaken(PoolId indexed poolId, bool isBuy, uint256 hypeAmount, uint256 fee);
    event Graduated(PoolId indexed poolId);
    event TreasurySwept(uint256 amount);
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event SwapFeeLowered(uint24 oldFeePips, uint24 newFeePips);
    /// @notice NoJeet coin fee on a buy. `escrowed` = locked for `buyer` until `unlockAt`; otherwise forfeited.
    event CoinFeeTaken(
        PoolId indexed poolId, address indexed buyer, uint256 tokensBought, uint256 fee, uint64 unlockAt, bool escrowed
    );
    event CoinFeeToTreasury(PoolId indexed poolId, address indexed treasury, uint256 tokensBought, uint256 fee);
    event LocksForfeited(address indexed token, address indexed wallet, uint256 amount);
    event LockClaimed(address indexed token, address indexed wallet, uint256 amount);
    event ForfeitedBurned(address indexed token, uint256 amount);
    event ForfeitedSwept(address indexed token, address indexed to, uint256 amount);

    // ---------------------------------------------------------------- errors

    error NotPoolManager();
    error NotFactory();
    error UnknownPool();
    error InvalidPoolKey();
    error AlreadyRegistered();
    error AlreadySeeded();
    error NotSeeded();
    error WrongStartPrice();
    error PoolNotAtOpeningTick();
    error SeedNotSingleSided();
    error DonationsLocked();
    error PastOpening();
    error PartialFill();
    error FeeCanOnlyDecrease();
    error ZeroAddress();
    error NothingToSweep();
    error HookNotImplemented();
    error RenounceDisabled();
    error NotNoJeetToken();
    error OutsideLiquidityDisabled();
    error NothingToClaim();
    error ExceedsForfeited();

    // ---------------------------------------------------------------- modifiers

    modifier onlyPoolManager() {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        _;
    }

    modifier onlyFactory() {
        if (msg.sender != factory) revert NotFactory();
        _;
    }

    // ---------------------------------------------------------------- constructor

    constructor(IPoolManager _poolManager, address _factory, address _owner, address _treasury) Ownable(_owner) {
        if (address(_poolManager) == address(0) || _factory == address(0) || _treasury == address(0)) {
            revert ZeroAddress();
        }
        poolManager = _poolManager;
        factory = _factory;
        // address of the factory's 2nd CREATE (nonce 2): RLP([factory, 2]) = 0xd6 0x94 <factory> 0x02.
        // The factory constructor asserts its router lands here.
        router = address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xd6), bytes1(0x94), _factory, bytes1(0x02))))));
        treasury = _treasury;
        swapFeePips = LaunchConstants.MAX_SWAP_FEE_PIPS;
        // the deployed address must carry exactly these permission bits (mined with CREATE2)
        Hooks.validateHookPermissions(IHooks(address(this)), getHookPermissions());
    }

    function getHookPermissions() public pure returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: true,
            afterInitialize: false,
            beforeAddLiquidity: true,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: true,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: true,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    // ---------------------------------------------------------------- factory entry points

    /// @notice Records a pool as legitimate. Must be called before PoolManager.initialize.
    function register(PoolKey calldata key, int24 openingTick, bool noJeet) external onlyFactory {
        if (
            Currency.unwrap(key.currency0) != address(0) || Currency.unwrap(key.currency1) == address(0)
                || key.fee != LPFeeLibrary.DYNAMIC_FEE_FLAG || key.tickSpacing != LaunchConstants.TICK_SPACING
                || address(key.hooks) != address(this)
        ) revert InvalidPoolKey();
        LaunchConstants.validateOpeningTick(openingTick);

        PoolId id = key.toId();
        PoolState storage s = _pools[id];
        if (s.registered) revert AlreadyRegistered();

        address token = Currency.unwrap(key.currency1);
        s.token = token;
        s.openingTick = openingTick;
        s.graduationTick = openingTick - LaunchConstants.GRADUATION_TICK_DELTA;
        s.openingSqrtPriceX96 = TickMath.getSqrtPriceAtTick(openingTick);
        s.registered = true;
        s.noJeet = noJeet;
        s.poolCreatedAt = uint64(block.timestamp);
        poolIdOf[token] = id;

        emit PoolRegistered(id, token, openingTick);
    }

    /// @notice Adds the whole token balance as a token-only position [SEED_TICK_LOWER, openingTick], owned by
    ///         this hook (salt 0). Rounding dust is burned. Can run once per pool. There is no inverse function.
    function seed(PoolKey calldata key)
        external
        onlyFactory
        returns (uint128 liquidity, uint256 tokensIn, uint256 dustBurned)
    {
        PoolId id = key.toId();
        PoolState storage s = _pools[id];
        if (!s.registered) revert UnknownPool();
        if (s.seeded) revert AlreadySeeded();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(id);
        if (sqrtPriceX96 != s.openingSqrtPriceX96) revert PoolNotAtOpeningTick();

        s.seeded = true; // effects before the external unlock

        (liquidity, tokensIn, dustBurned) =
            abi.decode(poolManager.unlock(abi.encode(Action.SEED, abi.encode(key))), (uint128, uint256, uint256));

        emit PoolSeeded(id, liquidity, tokensIn, dustBurned);
    }

    // ---------------------------------------------------------------- treasury

    /// @notice Converts all pending fee claims to native HYPE and sends them to the treasury. Callable by anyone;
    ///         funds can only ever go to `treasury`.
    function sweep() external returns (uint256 amount) {
        // sweep the hook's whole native claim balance (== pendingTreasury unless someone transferred claims in)
        amount = poolManager.balanceOf(address(this), NATIVE_ID);
        if (amount == 0) revert NothingToSweep();
        pendingTreasury = 0;
        poolManager.unlock(abi.encode(Action.SWEEP, abi.encode(amount)));
        emit TreasurySwept(amount);
    }

    // ---------------------------------------------------------------- unlock callback

    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        // The PoolManager only calls back the address that called unlock(), i.e. this contract,
        // and this contract only calls unlock() from seed() and sweep().
        (Action action, bytes memory inner) = abi.decode(data, (Action, bytes));
        if (action == Action.SEED) {
            return _seedCallback(abi.decode(inner, (PoolKey)));
        } else {
            uint256 amount = abi.decode(inner, (uint256));
            // burn our native claims (credit) then take native HYPE straight to the treasury (debit) => net zero
            poolManager.burn(address(this), NATIVE_ID, amount);
            poolManager.take(CurrencyLibrary.ADDRESS_ZERO, treasury, amount);
            return "";
        }
    }

    function _seedCallback(PoolKey memory key) internal returns (bytes memory) {
        PoolState storage s = _pools[key.toId()];
        address token = s.token;
        uint256 supply = LaunchConstants.TOTAL_SUPPLY;

        uint128 liquidity = LaunchConstants.validateOpeningTick(s.openingTick);
        s.seedLiquidity = liquidity;

        // msg.sender of modifyLiquidity is this hook, so PoolManager skips our own beforeAddLiquidity check
        (BalanceDelta callerDelta,) = poolManager.modifyLiquidity(
            key,
            IPoolManager.ModifyLiquidityParams({
                tickLower: LaunchConstants.SEED_TICK_LOWER,
                tickUpper: s.openingTick,
                liquidityDelta: int256(uint256(liquidity)),
                salt: bytes32(0)
            }),
            ""
        );
        // price sits exactly on the upper edge => only currency1 (the token) is required
        if (callerDelta.amount0() != 0 || callerDelta.amount1() >= 0) revert SeedNotSingleSided();
        uint256 tokensIn = uint256(uint128(-callerDelta.amount1()));
        if (tokensIn > supply) revert SeedNotSingleSided();
        // (tokensIn <= supply is also guaranteed by getLiquidityForAmount1 rounding down)

        poolManager.sync(key.currency1);
        IERC20(token).safeTransfer(address(poolManager), tokensIn);
        poolManager.settle();

        uint256 dust = supply - tokensIn;
        if (dust > 0) LaunchToken(token).burn(dust);

        return abi.encode(liquidity, tokensIn, dust);
    }

    // ---------------------------------------------------------------- hook callbacks

    function beforeInitialize(address sender, PoolKey calldata key, uint160 sqrtPriceX96)
        external
        view
        onlyPoolManager
        returns (bytes4)
    {
        if (sender != factory) revert NotFactory();
        PoolState storage s = _pools[key.toId()];
        // PoolId commits to every PoolKey field, so a registered id implies the exact validated key
        if (!s.registered) revert UnknownPool();
        if (sqrtPriceX96 != s.openingSqrtPriceX96) revert WrongStartPrice();
        return IHooks.beforeInitialize.selector;
    }

    function beforeAddLiquidity(
        address,
        PoolKey calldata key,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external view onlyPoolManager returns (bytes4) {
        // outside LPs may add depth only once the seed is in (the hook's own seeding skips this callback)
        PoolState storage s = _pools[key.toId()];
        if (!s.seeded) revert NotSeeded();
        // NoJeet pools: no outside liquidity at all. Range orders would let buyers acquire coins from sellers
        // without paying the coin fee (LP fee is 0, so outside LPs earn nothing anyway).
        if (s.noJeet) revert OutsideLiquidityDisabled();
        return IHooks.beforeAddLiquidity.selector;
    }

    function beforeSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata params, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        bool exactIn = params.amountSpecified < 0;
        if (params.zeroForOne && !exactIn) {
            // BUY, exact output (specified = coins out). NoJeet: skim the coin fee on top via the specified delta,
            // so the pool outputs net + skim and the buyer receives exactly `net`. (HYPE fee is taken in afterSwap.)
            PoolState storage s = _pools[key.toId()];
            if (s.noJeet) {
                // forge-lint: disable-next-line(unsafe-typecast)
                uint256 net = uint256(params.amountSpecified); // amountSpecified > 0 here
                uint256 cf = _coinFeePips(s);
                uint256 skim = FullMath.mulDivRoundingUp(net, cf, LaunchConstants.PIPS - cf);
                if (skim != 0) return (IHooks.beforeSwap.selector, toBeforeSwapDelta(skim.toInt128(), 0), 0);
            }
            return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        uint24 feePips = swapFeePips;
        if (feePips != 0) {
            if (params.zeroForOne) {
                // BUY, exact input: specified currency is HYPE in. fee = 1% of the gross HYPE paid.
                // forge-lint: disable-next-line(unsafe-typecast)
                uint256 gross = uint256(-params.amountSpecified); // amountSpecified < 0 here
                uint256 fee = FullMath.mulDivRoundingUp(gross, feePips, LaunchConstants.PIPS);
                if (fee != 0) {
                    _collect(key, true, gross, fee);
                    return (IHooks.beforeSwap.selector, toBeforeSwapDelta(fee.toInt128(), 0), 0);
                }
            } else if (!exactIn) {
                // SELL, exact output: specified currency is HYPE out (net to the seller).
                // Pool must output net + fee, with fee = 1% of that gross output.
                // forge-lint: disable-next-line(unsafe-typecast)
                uint256 net = uint256(params.amountSpecified); // amountSpecified > 0 here
                uint256 fee = FullMath.mulDivRoundingUp(net, feePips, LaunchConstants.PIPS - feePips);
                if (fee != 0) {
                    _collect(key, false, net + fee, fee);
                    return (IHooks.beforeSwap.selector, toBeforeSwapDelta(fee.toInt128(), 0), 0);
                }
            }
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(
        address sender,
        PoolKey calldata key,
        IPoolManager.SwapParams calldata params,
        BalanceDelta delta, // raw pool delta, from the swapper's perspective, before hook deltas
        bytes calldata hookData
    ) external onlyPoolManager returns (bytes4, int128) {
        // fee rates cannot change between beforeSwap and afterSwap (no external calls in between, same timestamp)
        if (params.zeroForOne) {
            int128 hookDelta = _afterBuy(sender, key, params, delta, hookData);
            _checkGraduation(key.toId());
            return (IHooks.afterSwap.selector, hookDelta);
        }
        return (IHooks.afterSwap.selector, _afterSell(key, params, delta));
    }

    /// @dev BUY (HYPE -> coin), tick moves down.
    function _afterBuy(
        address sender,
        PoolKey calldata key,
        IPoolManager.SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata hookData
    ) internal returns (int128 hookDeltaUnspecified) {
        uint24 feePips = swapFeePips;
        bool noJeet = _pools[key.toId()].noJeet;
        if (params.amountSpecified < 0) {
            if (feePips != 0) {
                // forge-lint: disable-next-line(unsafe-typecast)
                uint256 gross = uint256(-params.amountSpecified); // amountSpecified < 0 here
                uint256 fee = FullMath.mulDivRoundingUp(gross, feePips, LaunchConstants.PIPS);
                // fee was charged on the full input in beforeSwap: refuse partial fills
                if ((-delta.amount0()).toUint128() != gross - fee) revert PartialFill();
            }
            if (noJeet) {
                // coins out are the unspecified side: keep the coin fee from them
                uint256 poolOut = delta.amount1().toUint128();
                uint256 skim = FullMath.mulDivRoundingUp(poolOut, _coinFeePips(_pools[key.toId()]), LaunchConstants.PIPS);
                if (skim != 0) {
                    _skim(key, sender, hookData, poolOut, skim);
                    hookDeltaUnspecified = skim.toInt128();
                }
            }
        } else {
            if (noJeet) {
                // forge-lint: disable-next-line(unsafe-typecast)
                uint256 net = uint256(params.amountSpecified); // amountSpecified > 0 here
                uint256 cf = _coinFeePips(_pools[key.toId()]);
                uint256 skim = FullMath.mulDivRoundingUp(net, cf, LaunchConstants.PIPS - cf);
                if (skim != 0) {
                    // skim was charged on the full requested output in beforeSwap: refuse partial fills
                    if (delta.amount1().toUint128() != net + skim) revert PartialFill();
                    _skim(key, sender, hookData, net + skim, skim);
                }
            }
            if (feePips != 0) {
                // exact output: HYPE in is the unspecified side; charge it on top so fee = 1% of gross paid
                uint256 poolIn = (-delta.amount0()).toUint128();
                uint256 fee = FullMath.mulDivRoundingUp(poolIn, feePips, LaunchConstants.PIPS - feePips);
                if (fee != 0) {
                    _collect(key, true, poolIn + fee, fee);
                    hookDeltaUnspecified = fee.toInt128();
                }
            }
        }
    }

    function _checkGraduation(PoolId id) internal {
        PoolState storage s = _pools[id];
        if (!s.graduated) {
            (, int24 tick,,) = poolManager.getSlot0(id);
            if (tick <= s.graduationTick) {
                s.graduated = true;
                emit Graduated(id);
            }
        }
    }

    /// @dev SELL (coin -> HYPE), tick moves up.
    function _afterSell(PoolKey calldata key, IPoolManager.SwapParams calldata params, BalanceDelta delta)
        internal
        returns (int128 hookDeltaUnspecified)
    {
        uint24 feePips = swapFeePips;
        if (params.amountSpecified < 0) {
            if (feePips != 0) {
                // HYPE out is the unspecified side; keep 1% of it
                uint256 poolOut = delta.amount0().toUint128();
                uint256 fee = FullMath.mulDivRoundingUp(poolOut, feePips, LaunchConstants.PIPS);
                if (fee != 0) {
                    _collect(key, false, poolOut, fee);
                    hookDeltaUnspecified = fee.toInt128();
                }
            }
        } else if (feePips != 0) {
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 net = uint256(params.amountSpecified); // amountSpecified > 0 here
            uint256 fee = FullMath.mulDivRoundingUp(net, feePips, LaunchConstants.PIPS - feePips);
            // fee was charged on the full output in beforeSwap: refuse partial fills
            if (delta.amount0().toUint128() != net + fee) revert PartialFill();
        }
        // the seed has no liquidity above the opening price; never let the price leave the seed range upwards
        PoolId id = key.toId();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(id);
        if (sqrtPriceX96 > _pools[id].openingSqrtPriceX96) revert PastOpening();
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        external
        view
        onlyPoolManager
        returns (bytes4)
    {
        revert DonationsLocked();
    }

    /// @dev Mint the fee as an ERC-6909 native claim to this hook. This debits the hook in the PoolManager, which is
    ///      exactly offset by the +fee hook delta the PoolManager credits after the swap.
    function _collect(PoolKey calldata key, bool isBuy, uint256 hypeAmount, uint256 fee) internal {
        pendingTreasury += fee;
        emit FeeTaken(key.toId(), isBuy, hypeAmount, fee);
        poolManager.mint(address(this), NATIVE_ID, fee);
    }

    // ---------------------------------------------------------------- NoJeet vault

    /// @dev Current NoJeet coin fee in bps (plan 2.4.1). One rate per block timestamp, so beforeSwap and afterSwap of
    ///      the same swap always see the same rate.
    function _coinFeeBps(PoolState storage s) internal view returns (uint256) {
        uint256 elapsed = block.timestamp - s.poolCreatedAt;
        if (elapsed >= COIN_FEE_DECAY) return COIN_FEE_END_BPS;
        return COIN_FEE_START_BPS - ((COIN_FEE_START_BPS - COIN_FEE_END_BPS) * elapsed) / COIN_FEE_DECAY;
    }

    /// @dev Same fee in pips (1e6 = 100%), the unit the swap math uses. Exact: bps * 100.
    function _coinFeePips(PoolState storage s) internal view returns (uint256) {
        return _coinFeeBps(s) * 100;
    }

    /// @dev The buyer named in hookData, trusted ONLY when the swap comes from our LaunchRouter (which always sets
    ///      it to its own msg.sender and delivers the coins to that same wallet) or from the factory's first buy.
    function _trustedBuyer(address sender, bytes calldata hookData) internal view returns (address buyer) {
        if ((sender != router && sender != factory) || hookData.length != 32) return address(0);
        buyer = abi.decode(hookData, (address));
        if (
            buyer == address(this) || buyer == address(poolManager) || buyer == router || buyer == factory
                || buyer == address(0)
        ) return address(0);
    }

    /// @dev Takes the skimmed coins from the PoolManager into this hook (offsets the +skim hook delta) and either
    ///      locks them for the trusted buyer or books them as forfeited.
    function _skim(
        PoolKey calldata key,
        address sender,
        bytes calldata hookData,
        uint256 tokensBought,
        uint256 skim
    ) internal {
        address token = Currency.unwrap(key.currency1);
        // flat phase (coin 24h+ old): the 1% coin fee goes straight to the treasury, for every buyer and route
        if (block.timestamp - _pools[key.toId()].poolCreatedAt >= COIN_FEE_DECAY) {
            address to = treasury;
            emit CoinFeeToTreasury(key.toId(), to, tokensBought, skim);
            poolManager.take(key.currency1, to, skim);
            return;
        }
        // decay phase: lock for the trusted router buyer (per-buy clock), otherwise forfeited at once
        address buyer = _trustedBuyer(sender, hookData);
        uint64 unlockAt;
        if (buyer != address(0)) {
            unlockAt = uint64(block.timestamp + LOCK_DURATION);
            lockedTotal[token] += skim;
            _addLock(token, buyer, skim.toUint128(), unlockAt);
        } else {
            forfeited[token] += skim;
        }
        emit CoinFeeTaken(key.toId(), buyer, tokensBought, skim, unlockAt, buyer != address(0));
        poolManager.take(key.currency1, address(this), skim);
    }

    function _addLock(address token, address wallet, uint128 amount, uint64 unlockAt) internal {
        LockBook storage book = _books[token][wallet];
        _mature(book);
        uint256 n = book.count;
        if (n == MAX_LOCKS) {
            // cap reached: merge into the newest slice (keeps order; that slice now unlocks at the new time)
            Lock storage last = book.locks[n - 1];
            last.amount += amount;
            last.unlockAt = unlockAt;
        } else {
            book.locks[n] = Lock(amount, unlockAt);
            book.count = uint8(n + 1);
        }
        LaunchToken(token).setLockedUntil(wallet, unlockAt); // newest slice always has the latest unlock
    }

    /// @dev Folds matured slices (a prefix, since slices are time-ordered) into `claimable`. Bounded by MAX_LOCKS.
    function _mature(LockBook storage book) internal {
        uint256 n = book.count;
        uint256 k;
        uint256 matured;
        while (k < n && book.locks[k].unlockAt <= block.timestamp) {
            matured += book.locks[k].amount;
            k++;
        }
        if (k == 0) return;
        for (uint256 i = k; i < n; i++) {
            book.locks[i - k] = book.locks[i];
        }
        // slots at index >= count are stale and never read (cheaper than deleting; re-writes cost 2.9k not 20k)
        book.count = uint8(n - k);
        book.claimable += uint128(matured);
    }

    /// @notice Called by a NoJeet coin when a wallet with an active lock sends coins (any transfer or sell).
    ///         Matured slices are kept (claimable); ALL still-active slices of that wallet are forfeited.
    /// @dev Never reverts for a registered NoJeet coin; only bounded storage writes, no external calls.
    function onLockedTransfer(address wallet) external {
        address token = msg.sender;
        PoolState storage s = _pools[poolIdOf[token]];
        if (!s.registered || !s.noJeet || s.token != token) revert NotNoJeetToken();
        LockBook storage book = _books[token][wallet];
        _mature(book);
        uint256 n = book.count;
        uint256 lost;
        for (uint256 i; i < n; i++) {
            lost += book.locks[i].amount;
        }
        book.count = 0; // stale slots are never read (see _mature)
        if (lost != 0) {
            lockedTotal[token] -= lost;
            forfeited[token] += lost;
            emit LocksForfeited(token, wallet, lost);
        }
    }

    /// @notice Claim every matured lock slice of `token` held for msg.sender.
    function claim(address token) external returns (uint256 amount) {
        LockBook storage book = _books[token][msg.sender];
        _mature(book);
        amount = book.claimable;
        if (amount == 0) revert NothingToClaim();
        book.claimable = 0;
        lockedTotal[token] -= amount;
        emit LockClaimed(token, msg.sender, amount);
        IERC20(token).safeTransfer(msg.sender, amount);
    }

    /// @notice Lock summary for a wallet: still-active amount, claimable-now amount, next and last unlock times.
    function lockInfo(address token, address wallet)
        external
        view
        returns (uint256 active, uint256 claimableNow, uint64 nextUnlockAt, uint64 lastUnlockAt, uint256 activeSlices)
    {
        LockBook storage book = _books[token][wallet];
        claimableNow = book.claimable;
        uint256 n = book.count;
        for (uint256 i; i < n; i++) {
            Lock storage l = book.locks[i];
            if (l.unlockAt <= block.timestamp) {
                claimableNow += l.amount;
            } else {
                active += l.amount;
                activeSlices++;
                if (nextUnlockAt == 0) nextUnlockAt = l.unlockAt;
                lastUnlockAt = l.unlockAt;
            }
        }
    }

    /// @notice Current NoJeet coin buy fee of a pool in basis points (0 for Plain pools).
    function coinFeeBps(PoolId id) external view returns (uint256) {
        PoolState storage s = _pools[id];
        return s.noJeet ? _coinFeeBps(s) : 0;
    }

    // ---------------------------------------------------------------- unused callbacks (permission bits off)

    function afterInitialize(address, PoolKey calldata, uint160, int24) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function beforeRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    // ---------------------------------------------------------------- admin (Safe)

    function setTreasury(address newTreasury) external onlyOwner {
        if (newTreasury == address(0)) revert ZeroAddress();
        emit TreasuryUpdated(treasury, newTreasury);
        treasury = newTreasury;
    }

    /// @notice Lower the platform swap fee. It can never be raised again.
    function lowerSwapFee(uint24 newFeePips) external onlyOwner {
        uint24 old = swapFeePips;
        if (newFeePips >= old) revert FeeCanOnlyDecrease();
        swapFeePips = newFeePips;
        emit SwapFeeLowered(old, newFeePips);
    }

    /// @notice Owner-only: burn FORFEITED coins held by the vault. Active/claimable locks are untouchable
    ///         (bounded by `forfeited[token]`). Deliberately not exposed in LaunchLens or the public interface;
    ///         note that every public function is still visible on-chain.
    function burnForfeited(address token, uint256 amount) external onlyOwner {
        if (amount > forfeited[token]) revert ExceedsForfeited();
        forfeited[token] -= amount;
        emit ForfeitedBurned(token, amount);
        LaunchToken(token).burn(amount);
    }

    /// @notice Owner-only: send FORFEITED coins to the treasury (never anywhere else).
    function sweepForfeited(address token, uint256 amount) external onlyOwner {
        if (amount > forfeited[token]) revert ExceedsForfeited();
        forfeited[token] -= amount;
        address to = treasury;
        emit ForfeitedSwept(token, to, amount);
        IERC20(token).safeTransfer(to, amount);
    }

    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    // ---------------------------------------------------------------- views

    function poolState(PoolId id) external view returns (PoolState memory) {
        return _pools[id];
    }

    function isGraduated(PoolId id) external view returns (bool) {
        return _pools[id].graduated;
    }
}
