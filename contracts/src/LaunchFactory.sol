// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LPFeeLibrary} from "v4-core/libraries/LPFeeLibrary.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";

import {LaunchToken} from "./LaunchToken.sol";
import {LaunchHook} from "./LaunchHook.sol";
import {LaunchRouter} from "./LaunchRouter.sol";
import {LaunchConstants} from "./libraries/LaunchConstants.sol";

/// @title LaunchFactory
/// @notice One-transaction, zero-capital coin launch on Kinetiq Elysium:
///         launch fee -> treasury, clone + mint 1B to the hook, register, initialize the v4 pool at `openingTick`,
///         seed the token-only range, optional first buy for the creator (pays the normal swap fee), refund extra.
contract LaunchFactory is IUnlockCallback, Ownable2Step, Pausable, ReentrancyGuardTransient {
    using PoolIdLibrary for PoolKey;
    using SafeCast for int128;

    /// @notice Hard cap on the launch fee.
    uint256 public constant MAX_LAUNCH_FEE = 0.5 ether;

    IPoolManager public immutable poolManager;
    LaunchHook public immutable hook;
    /// @notice Launch modes. Plain = original behaviour. NoJeet = decaying coin buy fee with 24h holding locks.
    enum LaunchMode {
        Plain,
        NoJeet
    }

    /// @notice EIP-1167 master for every coin (deployed by this factory, so only this factory can initialize clones).
    address public immutable tokenImplementation;
    /// @notice Our router (the only sender whose hookData the hook trusts besides this factory).
    LaunchRouter public immutable router;
    int24 public immutable openingTick;
    uint160 public immutable openingSqrtPriceX96;

    /// @notice Launch fee in native HYPE wei (anti-spam). Paid to the hook's treasury.
    uint256 public launchFee;
    uint256 public launchCount;
    mapping(address token => address creator) public creatorOf;

    event TokenLaunched(
        address indexed token,
        address indexed creator,
        PoolId indexed poolId,
        string name,
        string symbol,
        string uri,
        uint256 supply,
        int24 openingTick,
        uint256 firstBuyIn,
        uint256 firstBuyOut
    );
    event LaunchFeeUpdated(uint256 oldFee, uint256 newFee);
    /// @notice Emitted with every launch (right before TokenLaunched).
    event TokenLaunchMode(address indexed token, PoolId indexed poolId, LaunchMode mode);

    error NotPoolManager();
    error HookMismatch();
    error LaunchFeeTooHigh();
    error InsufficientLaunchFee();
    error FirstBuySlippage();
    error NativeTransferFailed();
    error RenounceDisabled();

    constructor(IPoolManager _poolManager, LaunchHook _hook, address _owner, uint256 _launchFee, int24 _openingTick)
        Ownable(_owner)
    {
        if (_hook.factory() != address(this) || _hook.poolManager() != _poolManager) revert HookMismatch();
        if (_launchFee > MAX_LAUNCH_FEE) revert LaunchFeeTooHigh();
        LaunchConstants.validateOpeningTick(_openingTick);

        poolManager = _poolManager;
        hook = _hook;
        openingTick = _openingTick;
        openingSqrtPriceX96 = TickMath.getSqrtPriceAtTick(_openingTick);
        launchFee = _launchFee;
        tokenImplementation = address(new LaunchToken()); // CREATE nonce 1
        router = new LaunchRouter(_poolManager, _hook); //  CREATE nonce 2 (the hook pre-computed this address)
        if (address(router) != _hook.router()) revert HookMismatch();
        emit LaunchFeeUpdated(0, _launchFee);
    }

    // ---------------------------------------------------------------- launch

    /// @notice Launch a coin. Send `launchFee` plus any HYPE you want to spend on the first buy.
    /// @param salt Creator-chosen salt. The clone salt is keccak256(creator, salt), so nobody can squat your address.
    /// @param firstBuyMinOut Minimum tokens from the first buy (ignored when msg.value == launchFee).
    /// @param mode Plain or NoJeet. In NoJeet mode the first buy's coin fee (50% at t=0) is locked for the creator.
    function launch(
        string calldata name,
        string calldata symbol,
        string calldata uri,
        bytes32 salt,
        uint256 firstBuyMinOut,
        LaunchMode mode
    ) external payable nonReentrant whenNotPaused returns (address token, PoolId poolId, uint256 firstBuyOut) {
        uint256 fee = launchFee;
        if (msg.value < fee) revert InsufficientLaunchFee();

        // 1-2. clone + mint 1B to the hook, register, initialize at the opening tick, seed
        PoolKey memory key;
        (token, key) = _createAndSeed(name, symbol, uri, salt, mode);
        poolId = key.toId();
        emit TokenLaunchMode(token, poolId, mode);

        // 3. launch fee straight to the treasury Safe
        if (fee != 0) _sendNative(hook.treasury(), fee);

        // 4. optional first buy (pays the normal swap fee), refund anything unspent
        uint256 firstBuyIn = msg.value - fee;
        if (firstBuyIn != 0) {
            uint256 spent;
            (spent, firstBuyOut) =
                abi.decode(poolManager.unlock(abi.encode(key, msg.sender, firstBuyIn)), (uint256, uint256));
            if (firstBuyOut < firstBuyMinOut) revert FirstBuySlippage();
            uint256 refund = firstBuyIn - spent; // normally 0: exact-in to the price limit always fills fully
            _emitLaunched(token, poolId, spent, firstBuyOut);
            if (refund != 0) _sendNative(msg.sender, refund);
        } else {
            _emitLaunched(token, poolId, 0, 0);
        }
    }

    function _createAndSeed(
        string calldata name,
        string calldata symbol,
        string calldata uri,
        bytes32 salt,
        LaunchMode mode
    )
        internal
        returns (address token, PoolKey memory key)
    {
        token = Clones.cloneDeterministic(tokenImplementation, _cloneSalt(msg.sender, salt));
        LaunchToken(token).initialize(name, symbol, uri, address(hook));
        creatorOf[token] = msg.sender;
        unchecked {
            ++launchCount;
        }
        key = _poolKey(token);
        hook.register(key, openingTick, mode == LaunchMode.NoJeet);
        poolManager.initialize(key, openingSqrtPriceX96);
        hook.seed(key);
    }

    function _emitLaunched(address token, PoolId poolId, uint256 firstBuyIn, uint256 firstBuyOut) internal {
        LaunchToken t = LaunchToken(token);
        emit TokenLaunched(
            token,
            msg.sender,
            poolId,
            t.name(),
            t.symbol(),
            t.metadataURI(),
            LaunchConstants.TOTAL_SUPPLY,
            openingTick,
            firstBuyIn,
            firstBuyOut
        );
    }

    /// @dev First-buy swap. Only reachable through our own poolManager.unlock() inside launch().
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (PoolKey memory key, address recipient, uint256 amountIn) = abi.decode(data, (PoolKey, address, uint256));

        BalanceDelta delta = poolManager.swap(
            key,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -SafeCast.toInt256(amountIn),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            abi.encode(recipient) // NoJeet: the hook trusts this from the factory and locks the coin fee for the creator
        );
        uint256 spent = (-delta.amount0()).toUint128(); // gross HYPE incl. the hook fee
        uint256 out = delta.amount1().toUint128();

        poolManager.settle{value: spent}();
        if (out != 0) poolManager.take(key.currency1, recipient, out);
        return abi.encode(spent, out);
    }

    // ---------------------------------------------------------------- admin (Safe)

    function setLaunchFee(uint256 newFee) external onlyOwner {
        if (newFee > MAX_LAUNCH_FEE) revert LaunchFeeTooHigh();
        emit LaunchFeeUpdated(launchFee, newFee);
        launchFee = newFee;
    }

    /// @notice Pause NEW launches. Trading on existing pools is never affected.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    // ---------------------------------------------------------------- views

    function predictTokenAddress(address creator, bytes32 salt) external view returns (address) {
        return Clones.predictDeterministicAddress(tokenImplementation, _cloneSalt(creator, salt), address(this));
    }

    function poolKeyFor(address token) external view returns (PoolKey memory) {
        return _poolKey(token);
    }

    // ---------------------------------------------------------------- internal

    function _poolKey(address token) internal view returns (PoolKey memory) {
        return PoolKey({
            currency0: CurrencyLibrary.ADDRESS_ZERO,
            currency1: Currency.wrap(token),
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: LaunchConstants.TICK_SPACING,
            hooks: IHooks(address(hook))
        });
    }

    function _cloneSalt(address creator, bytes32 salt) internal pure returns (bytes32) {
        return keccak256(abi.encode(creator, salt));
    }

    function _sendNative(address to, uint256 amount) internal {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert NativeTransferFailed();
    }
}
