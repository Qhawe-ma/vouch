# Elysium Launchpad v1 (mainnet-first, with optional NoJeet mode): all source files
Regenerated 1 Dec 2026. Target: Kinetiq Elysium mainnet 99901. Internal review only, not professionally audited.

## Contents
- `.env.example`
- `foundry.toml`
- `remappings.txt`
- `src/LaunchFactory.sol`
- `src/LaunchHook.sol`
- `src/LaunchLens.sol`
- `src/LaunchRouter.sol`
- `src/LaunchToken.sol`
- `src/interfaces/ILockNotifier.sol`
- `src/libraries/LaunchConstants.sol`
- `script/DeployLaunchpad.s.sol`
- `script/MainnetSmokeTest.s.sol`
- `script/testnet/DeployTestnet.s.sol`
- `script/utils/DeployBase.sol`
- `script/utils/HookMiner.sol`
- `script/utils/LaunchpadDeployer.sol`
- `script/utils/Preflight.sol`
- `test/Invariant.t.sol`
- `test/Launchpad.t.sol`
- `test/NoJeet.t.sol`
- `test/NoJeetInvariant.t.sol`
- `test/Preflight.t.sol`
- `test/UniversalRouterFork.t.sol`
- `test/utils/LaunchpadTestBase.sol`
- `README.md`
- `AUDIT.md`
- `docs/ADDRESS_VERIFICATION.md`
- `docs/MAINNET_SMALL_FUNDS_TEST.md`

## `.env.example`

```
# ---------------------------------------------------------------------------
# Elysium launchpad — MAINNET (chain 99901) is the default target.
# Copy to .env, fill in, then `source .env`. Never commit .env.
# ---------------------------------------------------------------------------

# RPC (also available as the foundry alias `--rpc-url elysium`)
ELYSIUM_RPC_URL=https://rpc.elysium.kinetiq.xyz

# Owner of LaunchHook + LaunchFactory. Should be a Gnosis Safe (2-of-3+).
# For a $5 smoke test you MAY use your own wallet here (the script only warns);
# hand over later with transferOwnership(safe) + acceptOwnership() from the Safe, and hook.setTreasury(safe).
OWNER_ADDRESS=
# Receives launch fees and swept swap fees. Defaults to OWNER_ADDRESS when empty.
TREASURY_ADDRESS=

# Launch fee in HYPE wei. 29000000000000000 = 0.029 HYPE (~$2). Hard cap 0.5 HYPE. 0 = free launches.
LAUNCH_FEE_WEI=29000000000000000
# Opening tick (multiple of 200). 169800 ~= 42 HYPE FDV on 1B tokens.
OPENING_TICK=169800

# Deployer key — pick ONE. Preferred: an encrypted foundry keystore:
#   cast wallet import elysium-deployer --interactive
DEPLOYER_ACCOUNT=elysium-deployer
# ...or a raw key (use --private-key $DEPLOYER_PRIVATE_KEY instead of --account). Avoid on shared machines.
# DEPLOYER_PRIVATE_KEY=

# Smoke test (script/MainnetSmokeTest.s.sol), set after deploying:
FACTORY=
TOKEN_NAME="Launchpad Smoke Test"
TOKEN_SYMBOL=SMOKE
TOKEN_URI=
# 0.001 HYPE first buy inside launch()
FIRST_BUY_WEI=1000000000000000
# 0.002 HYPE buy through the Universal Router
BUY_WEI=2000000000000000
# sell half the bag back
SELL_BPS=5000
SLIPPAGE_BPS=300
DO_SWEEP=true

# ---- secondary / optional: testnet 99801 (RPC + v4 addresses NOT verified) ----
ELYSIUM_TESTNET_RPC_URL=
# required for script/testnet/DeployTestnet.s.sol only
# POOL_MANAGER=
```

## `foundry.toml`

```toml
[profile.default]
src = "src"
out = "out"
libs = ["lib"]
solc_version = "0.8.26"
evm_version = "cancun"
optimizer = true
optimizer_runs = 200
via_ir = false
bytecode_hash = "none"
fs_permissions = [{ access = "read", path = "./" }]
gas_limit = "18446744073709551615"

[fuzz]
runs = 512

# mainnet (99901) is the default target
[rpc_endpoints]
elysium = "https://rpc.elysium.kinetiq.xyz"
elysium_testnet = "${ELYSIUM_TESTNET_RPC_URL}"

# deeper local run:  FOUNDRY_PROFILE=deep USE_FORK=false forge test
[profile.deep.fuzz]
runs = 5000

[profile.deep.invariant]
runs = 256
depth = 100
fail_on_revert = true

[invariant]
runs = 24
depth = 25
fail_on_revert = true
```

## `remappings.txt`

```
@uniswap/v4-core/=lib/v4-core/
v4-core/=lib/v4-core/src/
v4-periphery/=lib/v4-periphery/src/
@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/
forge-std/=lib/forge-std/src/
solmate/=lib/v4-core/lib/solmate/
```

## `src/LaunchFactory.sol`

```solidity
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
```

## `src/LaunchHook.sol`

```solidity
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
```

## `src/LaunchLens.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint96} from "v4-core/libraries/FixedPoint96.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

import {LaunchToken} from "./LaunchToken.sol";
import {LaunchHook} from "./LaunchHook.sol";
import {LaunchFactory} from "./LaunchFactory.sol";
import {LaunchConstants} from "./libraries/LaunchConstants.sol";

/// @title LaunchLens
/// @notice Read-only views for the frontend and indexers. Holds no funds and has no state-changing functions.
contract LaunchLens {
    using StateLibrary for IPoolManager;

    IPoolManager public immutable poolManager;
    LaunchHook public immutable hook;
    LaunchFactory public immutable factory;

    struct TokenInfo {
        address token;
        PoolId poolId;
        address creator;
        string name;
        string symbol;
        string uri;
        uint256 totalSupply;
        uint160 sqrtPriceX96;
        int24 tick;
        int24 openingTick;
        int24 graduationTick;
        uint128 activeLiquidity;
        /// HYPE wei per 1e18 token base units (i.e. per whole token)
        uint256 priceHypePerToken;
        /// fully diluted value in HYPE wei (totalSupply * price)
        uint256 marketCapHype;
        /// HYPE (wei) and tokens held by the locked seed position at the current price
        uint256 seedHype;
        uint256 seedTokens;
        /// HYPE the seed holds exactly at the 16.8x line
        uint256 seedHypeAtGraduation;
        /// 0..10000; Montra-style progress = HYPE collected / HYPE at the graduation line
        uint256 graduationProgressBps;
        bool graduated;
        /// NoJeet mode (decaying coin buy fee, locked per buyer for 24h of holding)
        bool noJeet;
        uint64 poolCreatedAt;
        /// current NoJeet coin buy fee in basis points (5000 = 50%); 0 for Plain coins
        uint256 coinFeeBps;
        /// coins the vault currently holds in active + claimable locks
        uint256 lockedInVault;
    }

    struct WalletLocks {
        uint256 active;
        uint256 claimableNow;
        uint64 nextUnlockAt;
        uint64 lastUnlockAt;
        uint256 activeSlices;
    }

    struct Globals {
        address treasury;
        uint24 swapFeePips;
        uint256 pendingTreasury;
        uint256 launchFee;
        uint256 maxLaunchFee;
        bool launchesPaused;
        uint256 launchCount;
        int24 openingTick;
    }

    constructor(LaunchFactory _factory) {
        factory = _factory;
        hook = _factory.hook();
        poolManager = _factory.poolManager();
    }

    function globals() external view returns (Globals memory g) {
        g.treasury = hook.treasury();
        g.swapFeePips = hook.swapFeePips();
        g.pendingTreasury = hook.pendingTreasury();
        g.launchFee = factory.launchFee();
        g.maxLaunchFee = factory.MAX_LAUNCH_FEE();
        g.launchesPaused = factory.paused();
        g.launchCount = factory.launchCount();
        g.openingTick = factory.openingTick();
    }

    function getTokenInfo(address token) external view returns (TokenInfo memory info) {
        PoolId id = hook.poolIdOf(token);
        LaunchHook.PoolState memory s = hook.poolState(id);
        if (!s.registered) return info; // unknown token => empty struct

        info.token = token;
        info.poolId = id;
        info.creator = factory.creatorOf(token);
        info.name = LaunchToken(token).name();
        info.symbol = LaunchToken(token).symbol();
        info.uri = LaunchToken(token).metadataURI();
        info.totalSupply = LaunchToken(token).totalSupply();
        (info.sqrtPriceX96, info.tick,,) = poolManager.getSlot0(id);
        info.activeLiquidity = poolManager.getLiquidity(id);
        info.openingTick = s.openingTick;
        info.graduationTick = s.graduationTick;
        info.graduated = s.graduated;
        info.noJeet = s.noJeet;
        info.poolCreatedAt = s.poolCreatedAt;
        info.coinFeeBps = hook.coinFeeBps(id);
        info.lockedInVault = hook.lockedTotal(token);

        info.priceHypePerToken = hypePerToken(info.sqrtPriceX96);
        info.marketCapHype = FullMath.mulDiv(
            FullMath.mulDiv(info.totalSupply, FixedPoint96.Q96, info.sqrtPriceX96), FixedPoint96.Q96, info.sqrtPriceX96
        );

        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(LaunchConstants.SEED_TICK_LOWER);
        uint160 sqrtOpen = s.openingSqrtPriceX96;
        uint160 sqrtGrad = TickMath.getSqrtPriceAtTick(s.graduationTick);
        uint160 p = info.sqrtPriceX96;
        if (p > sqrtOpen) p = sqrtOpen; // cannot happen (hook blocks it); defensive
        if (p < sqrtLower) p = sqrtLower;
        uint128 L = s.seedLiquidity;
        // currency0 = HYPE lives between the current price and the top of the range; currency1 = tokens below it
        info.seedHype = SqrtPriceMath.getAmount0Delta(p, sqrtOpen, L, false);
        info.seedTokens = SqrtPriceMath.getAmount1Delta(sqrtLower, p, L, false);
        info.seedHypeAtGraduation = SqrtPriceMath.getAmount0Delta(sqrtGrad, sqrtOpen, L, false);
        if (info.seedHypeAtGraduation != 0) {
            uint256 bps = FullMath.mulDiv(info.seedHype, 10_000, info.seedHypeAtGraduation);
            info.graduationProgressBps = bps > 10_000 ? 10_000 : bps;
        }
    }

    /// @notice HYPE wei per whole token (1e18 base units) at a given sqrt price (tokens per HYPE).
    /// @notice NoJeet lock summary of `wallet` for `token` (all zero for Plain coins).
    function getWalletLocks(address token, address wallet) external view returns (WalletLocks memory w) {
        (w.active, w.claimableNow, w.nextUnlockAt, w.lastUnlockAt, w.activeSlices) = hook.lockInfo(token, wallet);
    }

    function hypePerToken(uint160 sqrtPriceX96) public pure returns (uint256) {
        return FullMath.mulDiv(FullMath.mulDiv(1e18, FixedPoint96.Q96, sqrtPriceX96), FixedPoint96.Q96, sqrtPriceX96);
    }

    /// @notice The platform fee on a buy of `grossHypeIn` (exact input) at the current fee rate.
    function buyFee(uint256 grossHypeIn) external view returns (uint256) {
        return FullMath.mulDivRoundingUp(grossHypeIn, hook.swapFeePips(), LaunchConstants.PIPS);
    }

    /// @notice The platform fee on a sell whose pool output is `grossHypeOut` (exact input) at the current fee rate.
    function sellFee(uint256 grossHypeOut) external view returns (uint256) {
        return FullMath.mulDivRoundingUp(grossHypeOut, hook.swapFeePips(), LaunchConstants.PIPS);
    }
}
```

## `src/LaunchRouter.sol`

```solidity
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
```

## `src/LaunchToken.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ILockNotifier} from "./interfaces/ILockNotifier.sol";

/// @title LaunchToken
/// @notice Master ERC-20 that every launched coin is cloned from (EIP-1167).
///         Fixed 1,000,000,000 supply (18 decimals) minted exactly once, at launch, to the LaunchHook.
///         No owner, no further minting, no tax, no pause, no blacklist. Holders may burn their own tokens
///         (used by the hook to burn the seed's rounding dust and, on the owner's instruction, forfeited NoJeet coins).
///         Nobody can burn tokens they do not hold, so the vault's locks can only be burned via the hook's owner-only
///         burnForfeited, which is capped at the forfeited amount.
///         NoJeet support: the hook can flag a wallet as "locked until T". While a wallet is flagged, its first outgoing
///         transfer clears the flag and notifies the hook, which forfeits that wallet's active locks. Transfers are never
///         blocked; incoming transfers are never affected.
/// @dev    Clones execute this contract's runtime code, so `FACTORY` (an immutable) is shared by every clone.
///         The master itself is locked in the constructor and can never be initialized.
contract LaunchToken is ERC20 {
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000e18;
    uint256 internal constant MAX_NAME_LENGTH = 64;
    uint256 internal constant MAX_SYMBOL_LENGTH = 16;
    uint256 internal constant MAX_URI_LENGTH = 512;

    /// @notice The LaunchFactory that deployed the master; the only address allowed to initialize a clone.
    address public immutable FACTORY;

    string private _tokenName;
    string private _tokenSymbol;
    string private _metadataURI;
    bool private _initialized;
    /// @notice The LaunchHook (receives the whole supply at launch).
    address public hook;
    /// @notice NoJeet: wallet => timestamp until which it holds an active lock (0 = none).
    mapping(address wallet => uint256) public lockedUntil;

    error AlreadyInitialized();
    error NotFactory();
    error NotHook();
    error InvalidMetadata();

    constructor() ERC20("", "") {
        FACTORY = msg.sender;
        _initialized = true; // lock the master
    }

    /// @notice One-time initializer for a clone. Mints the entire fixed supply to `hook_`.
    function initialize(string calldata name_, string calldata symbol_, string calldata uri_, address hook_) external {
        if (msg.sender != FACTORY) revert NotFactory();
        if (_initialized) revert AlreadyInitialized();
        uint256 nl = bytes(name_).length;
        uint256 sl = bytes(symbol_).length;
        if (nl == 0 || nl > MAX_NAME_LENGTH || sl == 0 || sl > MAX_SYMBOL_LENGTH || bytes(uri_).length > MAX_URI_LENGTH) {
            revert InvalidMetadata();
        }
        _initialized = true;
        _tokenName = name_;
        _tokenSymbol = symbol_;
        _metadataURI = uri_;
        hook = hook_;
        _mint(hook_, TOTAL_SUPPLY);
    }

    function name() public view override returns (string memory) {
        return _tokenName;
    }

    function symbol() public view override returns (string memory) {
        return _tokenSymbol;
    }

    /// @notice Metadata URI (e.g. ipfs://...) set once at launch.
    function metadataURI() external view returns (string memory) {
        return _metadataURI;
    }

    /// @notice Burn your own tokens. Cannot burn anyone else's. (Unchanged from the pre-NoJeet token; in a NoJeet coin
    ///         a burn is an outgoing transfer, so it forfeits the burner's active locks like any other send.)
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    /// @notice NoJeet: the hook flags `wallet` as holding an active lock until `until`.
    function setLockedUntil(address wallet, uint256 until) external {
        if (msg.sender != hook) revert NotHook();
        lockedUntil[wallet] = until;
    }

    function _update(address from, address to, uint256 value) internal override {
        // NoJeet holding-period check: an outgoing transfer from a wallet with an active lock forfeits its active locks.
        // One SLOAD for every other transfer. The callback only does bounded storage writes in the hook.
        // value != 0: OZ transferFrom accepts a zero-value pull with zero allowance, so without this anyone could
        // forfeit someone else's locks with transferFrom(victim, x, 0) (finding NJ-01).
        if (value != 0 && from != address(0) && lockedUntil[from] > block.timestamp) {
            delete lockedUntil[from];
            ILockNotifier(hook).onLockedTransfer(from);
        }
        super._update(from, to, value);
    }
}
```

## `src/interfaces/ILockNotifier.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Callback the LaunchToken makes into the LaunchHook when a wallet with an ACTIVE NoJeet lock sends tokens.
interface ILockNotifier {
    function onLockedTransfer(address wallet) external;
}
```

## `src/libraries/LaunchConstants.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {Pool} from "v4-core/libraries/Pool.sol";
import {LiquidityAmounts} from "v4-periphery/libraries/LiquidityAmounts.sol";

/// @title LaunchConstants
/// @notice Shared constants and the opening-tick validation used by both the factory and the hook.
library LaunchConstants {
    /// @notice Fixed supply of every launched coin (18 decimals).
    uint256 internal constant TOTAL_SUPPLY = 1_000_000_000e18;
    /// @notice Pool tick spacing.
    int24 internal constant TICK_SPACING = 200;
    /// @notice Lowest usable tick for spacing 200 (TickMath.MIN_TICK = -887272 rounded towards zero).
    int24 internal constant SEED_TICK_LOWER = -887200;
    /// @notice Highest usable tick for spacing 200.
    int24 internal constant MAX_USABLE_TICK = 887200;
    /// @notice Cosmetic "Graduated" badge distance: 1.0001^28200 ~= 16.8x the opening price (HYPE per token).
    ///         Price is tokens-per-HYPE in v4 terms (currency1 per currency0), so a higher token price = a LOWER tick.
    int24 internal constant GRADUATION_TICK_DELTA = 28_200;
    /// @notice Swap fees are expressed in pips (1_000_000 = 100%).
    uint24 internal constant PIPS = 1_000_000;
    /// @notice Hard cap on the platform swap fee: 1%.
    uint24 internal constant MAX_SWAP_FEE_PIPS = 10_000;

    error InvalidOpeningTick();

    /// @notice Reverts unless `openingTick` is aligned to the spacing, leaves room for the graduation line above
    ///         the seed's lower bound, and produces a seed liquidity that fits the per-tick liquidity cap.
    /// @return liquidity The seed liquidity that TOTAL_SUPPLY produces over [SEED_TICK_LOWER, openingTick].
    function validateOpeningTick(int24 openingTick) internal pure returns (uint128 liquidity) {
        if (openingTick % TICK_SPACING != 0) revert InvalidOpeningTick();
        if (openingTick > MAX_USABLE_TICK) revert InvalidOpeningTick();
        // graduation tick must lie strictly inside the seed range
        if (openingTick - GRADUATION_TICK_DELTA <= SEED_TICK_LOWER) revert InvalidOpeningTick();
        liquidity = LiquidityAmounts.getLiquidityForAmount1(
            TickMath.getSqrtPriceAtTick(SEED_TICK_LOWER), TickMath.getSqrtPriceAtTick(openingTick), TOTAL_SUPPLY
        );
        if (liquidity == 0 || liquidity > Pool.tickSpacingToMaxLiquidityPerTick(TICK_SPACING)) {
            revert InvalidOpeningTick();
        }
    }
}
```

## `script/DeployLaunchpad.s.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {LaunchHook} from "../src/LaunchHook.sol";
import {LaunchFactory} from "../src/LaunchFactory.sol";
import {LaunchLens} from "../src/LaunchLens.sol";
import {DeployBase} from "./utils/DeployBase.sol";
import {LaunchpadConfig} from "./utils/LaunchpadDeployer.sol";

/// @notice PRIMARY deployment: Kinetiq Elysium MAINNET (chain 99901).
///
///   source .env
///   # 1) simulate (no transactions sent):
///   forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
///   # 2) deploy for real (only when you mean it):
///   forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast
///
/// Env (see .env.example): OWNER_ADDRESS (required, Safe), TREASURY_ADDRESS (defaults to OWNER_ADDRESS),
/// LAUNCH_FEE_WEI (default 0.029 HYPE, cap 0.5), OPENING_TICK (default 169800).
/// Pre-flight reverts if chainid != 99901, if any Uniswap v4 address has no code or the wrong poolManager,
/// or if OWNER_ADDRESS is unset. An EOA owner/treasury only produces a WARNING.
contract DeployLaunchpad is DeployBase {
    function run() external returns (LaunchHook hook, LaunchFactory factory, LaunchLens lens) {
        _requireMainnet();
        _checkV4Mainnet();
        Params memory p = _readParams(LaunchpadConfig.POOL_MANAGER);
        require(address(p.pm) == LaunchpadConfig.POOL_MANAGER, "PREFLIGHT: POOL_MANAGER override not allowed on mainnet");
        return _deploy(p);
    }
}
```

## `script/MainnetSmokeTest.s.sol`

```solidity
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
```

## `script/testnet/DeployTestnet.s.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {LaunchHook} from "../../src/LaunchHook.sol";
import {LaunchFactory} from "../../src/LaunchFactory.sol";
import {LaunchLens} from "../../src/LaunchLens.sol";
import {DeployBase} from "../utils/DeployBase.sol";
import {LaunchpadConfig} from "../utils/LaunchpadDeployer.sol";

/// @notice SECONDARY / optional: Elysium TESTNET (chain 99801). Not the default path.
/// The testnet RPC URL and Uniswap v4 addresses were NOT verified; you must pass POOL_MANAGER explicitly.
///   forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT [--broadcast]
contract DeployTestnet is DeployBase {
    function run() external returns (LaunchHook hook, LaunchFactory factory, LaunchLens lens) {
        require(block.chainid == LaunchpadConfig.TESTNET_CHAIN_ID, "PREFLIGHT: chainid != 99801 (Elysium testnet)");
        address pm = vm.envAddress("POOL_MANAGER"); // required on testnet
        Params memory p = _readParams(pm);
        return _deploy(p);
    }
}
```

## `script/utils/DeployBase.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {LaunchHook} from "../../src/LaunchHook.sol";
import {LaunchFactory} from "../../src/LaunchFactory.sol";
import {LaunchLens} from "../../src/LaunchLens.sol";
import {HookMiner} from "./HookMiner.sol";
import {LaunchpadConfig} from "./LaunchpadDeployer.sol";
import {Preflight} from "./Preflight.sol";

/// @notice Shared deployment: hook (CREATE2 via the deployer proxy, mined for flags 0x28EC) -> factory -> lens.
/// The factory address is predicted from the broadcaster's nonce + 1 and baked into the hook; if anything else uses
/// a nonce in between, the factory constructor reverts with HookMismatch (fail-safe, nothing is left half-wired).
abstract contract DeployBase is Preflight {
    struct Params {
        IPoolManager pm;
        address owner;
        address treasury;
        uint256 launchFee;
        int24 openingTick;
    }

    function _readParams(address defaultPm) internal view returns (Params memory p) {
        p.pm = IPoolManager(vm.envOr("POOL_MANAGER", defaultPm));
        p.owner = vm.envOr("OWNER_ADDRESS", address(0));
        p.treasury = vm.envOr("TREASURY_ADDRESS", p.owner);
        p.launchFee = vm.envOr("LAUNCH_FEE_WEI", LaunchpadConfig.DEFAULT_LAUNCH_FEE);
        p.openingTick = int24(vm.envOr("OPENING_TICK", int256(LaunchpadConfig.DEFAULT_OPENING_TICK)));
        require(p.launchFee <= 0.5 ether, "PREFLIGHT: LAUNCH_FEE_WEI above the 0.5 HYPE cap");
        _checkSafe(p.owner, "OWNER_ADDRESS");
        _checkSafe(p.treasury, "TREASURY_ADDRESS");
    }

    function _deploy(Params memory p) internal returns (LaunchHook hook, LaunchFactory factory, LaunchLens lens) {
        require(address(p.pm).code.length > 0, "PREFLIGHT: PoolManager has no code");

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        uint256 nonce = vm.getNonce(deployer);
        address predictedFactory = vm.computeCreateAddress(deployer, nonce + 1);

        bytes memory args = abi.encode(p.pm, predictedFactory, p.owner, p.treasury);
        (address hookAddr, bytes32 salt) = HookMiner.find(
            LaunchpadConfig.CREATE2_DEPLOYER, LaunchpadConfig.HOOK_FLAGS, type(LaunchHook).creationCode, args, 0
        );

        hook = new LaunchHook{salt: salt}(p.pm, predictedFactory, p.owner, p.treasury); // tx 1 (nonce n, via proxy)
        factory = new LaunchFactory(p.pm, hook, p.owner, p.launchFee, p.openingTick); //   tx 2 (nonce n+1)
        lens = new LaunchLens(factory); //                                                 tx 3 (nonce n+2)
        vm.stopBroadcast();

        require(address(hook) == hookAddr, "hook address mismatch");
        require(address(factory) == predictedFactory, "factory address mismatch");
        require(uint160(address(hook)) & 0x3FFF == LaunchpadConfig.HOOK_FLAGS, "hook flags");
        require(hook.factory() == address(factory) && hook.owner() == p.owner && factory.owner() == p.owner, "wiring");

        console2.log("=== Elysium launchpad deployed ===");
        console2.log("chainId           ", block.chainid);
        console2.log("deployer          ", deployer);
        console2.log("PoolManager       ", address(p.pm));
        console2.log("LaunchHook        ", address(hook));
        console2.log("LaunchFactory     ", address(factory));
        console2.log("LaunchToken master", factory.tokenImplementation());
        console2.log("LaunchLens        ", address(lens));
        console2.log("owner             ", p.owner);
        console2.log("treasury          ", p.treasury);
        console2.log("launchFee (wei)   ", p.launchFee);
        console2.log("openingTick       ", int256(p.openingTick));
        console2.log("hook salt:");
        console2.logBytes32(salt);
    }
}
```

## `script/utils/HookMiner.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Hooks} from "v4-core/libraries/Hooks.sol";

/// @title HookMiner
/// @notice Finds a CREATE2 salt whose resulting address has EXACTLY the requested low-14-bit hook flags.
/// @dev In `forge script`, the deployer for `new X{salt: s}()` is the CREATE2 Deployer Proxy
///      0x4e59b44847b379578588920cA78FbF26c0B4956C (present on Elysium). In `forge test` it is the test contract.
library HookMiner {
    uint160 internal constant FLAG_MASK = Hooks.ALL_HOOK_MASK;
    uint256 internal constant MAX_LOOP = 2_000_000;

    function find(
        address deployer,
        uint160 flags,
        bytes memory creationCode,
        bytes memory constructorArgs,
        uint256 startSalt
    ) internal view returns (address hookAddress, bytes32 salt) {
        flags = flags & FLAG_MASK;
        bytes32 initCodeHash = keccak256(abi.encodePacked(creationCode, constructorArgs));
        for (uint256 i = startSalt; i < startSalt + MAX_LOOP; i++) {
            hookAddress = computeAddress(deployer, bytes32(i), initCodeHash);
            if (uint160(hookAddress) & FLAG_MASK == flags && hookAddress.code.length == 0) {
                return (hookAddress, bytes32(i));
            }
        }
        revert("HookMiner: no salt found");
    }

    function computeAddress(address deployer, bytes32 salt, bytes32 initCodeHash) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xFF), deployer, salt, initCodeHash)))));
    }
}
```

## `script/utils/LaunchpadDeployer.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Hooks} from "v4-core/libraries/Hooks.sol";

/// @notice Elysium MAINNET (chain 99901) configuration. Mainnet is the default target.
/// @dev Every address below was verified on-chain on 1 Dec 2026 (code present, cross-links to the PoolManager)
///      and matches Uniswap's official v4 deployments page ("Elysium: 99901").
library LaunchpadConfig {
    uint256 internal constant MAINNET_CHAIN_ID = 99901;
    uint256 internal constant TESTNET_CHAIN_ID = 99801;
    string internal constant MAINNET_RPC = "https://rpc.elysium.kinetiq.xyz";

    /// @dev beforeInitialize | beforeAddLiquidity | beforeSwap | afterSwap | beforeDonate
    ///      | beforeSwapReturnDelta | afterSwapReturnDelta  == 0x28EC
    uint160 internal constant HOOK_FLAGS = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
        | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG;

    // Uniswap v4 on Elysium mainnet 99901
    address internal constant POOL_MANAGER = 0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1;
    address internal constant POSITION_MANAGER = 0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518;
    address internal constant QUOTER = 0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5;
    address internal constant STATE_VIEW = 0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE;
    address internal constant UNIVERSAL_ROUTER = 0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a; // 2.2.0
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    int24 internal constant DEFAULT_OPENING_TICK = 169_800; // ~42 HYPE FDV on 1B tokens
    uint256 internal constant DEFAULT_LAUNCH_FEE = 0.029 ether; // ~$2 at ~$69 / HYPE
}
```

## `script/utils/Preflight.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {LaunchpadConfig} from "./LaunchpadDeployer.sol";

interface IHasPoolManager {
    function poolManager() external view returns (address);
}

interface IPositionManagerLike {
    function poolManager() external view returns (address);
    function permit2() external view returns (address);
}

interface ISafeLike {
    function getThreshold() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
    function VERSION() external view returns (string memory);
}

interface IPoolManagerAdmin {
    function owner() external view returns (address);
    function protocolFeeController() external view returns (address);
}

/// @notice Pre-flight checks shared by the deploy and smoke-test scripts. Hard failures revert; soft ones log WARNING.
abstract contract Preflight is Script {
    function _requireMainnet() internal view {
        require(block.chainid == LaunchpadConfig.MAINNET_CHAIN_ID, "PREFLIGHT: chainid != 99901 (Elysium mainnet)");
    }

    /// @dev Reverts if any Uniswap v4 address has no code or is not wired to the expected PoolManager.
    function _checkV4Mainnet() internal view {
        address pm = LaunchpadConfig.POOL_MANAGER;
        _requireCode(pm, "PoolManager");
        _requireCode(LaunchpadConfig.POSITION_MANAGER, "PositionManager");
        _requireCode(LaunchpadConfig.QUOTER, "V4Quoter");
        _requireCode(LaunchpadConfig.STATE_VIEW, "StateView");
        _requireCode(LaunchpadConfig.UNIVERSAL_ROUTER, "UniversalRouter");
        _requireCode(LaunchpadConfig.PERMIT2, "Permit2");
        _requireCode(LaunchpadConfig.CREATE2_DEPLOYER, "CREATE2 deployer proxy");

        require(_pmOf(LaunchpadConfig.POSITION_MANAGER) == pm, "PREFLIGHT: PositionManager.poolManager() mismatch");
        require(_pmOf(LaunchpadConfig.QUOTER) == pm, "PREFLIGHT: Quoter.poolManager() mismatch");
        require(_pmOf(LaunchpadConfig.STATE_VIEW) == pm, "PREFLIGHT: StateView.poolManager() mismatch");
        require(_pmOf(LaunchpadConfig.UNIVERSAL_ROUTER) == pm, "PREFLIGHT: UniversalRouter.poolManager() mismatch");
        require(
            IPositionManagerLike(LaunchpadConfig.POSITION_MANAGER).permit2() == LaunchpadConfig.PERMIT2,
            "PREFLIGHT: PositionManager.permit2() mismatch"
        );

        address feeController = IPoolManagerAdmin(pm).protocolFeeController();
        if (feeController != address(0)) {
            console2.log("WARNING: PoolManager.protocolFeeController is set (Uniswap protocol fee possible):", feeController);
        }
        console2.log("preflight: Uniswap v4 addresses OK (code + poolManager wiring)");
    }

    /// @dev Reverts if unset; warns if an EOA or a contract that does not answer like a Gnosis Safe.
    function _checkSafe(address a, string memory label) internal view {
        require(a != address(0), string.concat("PREFLIGHT: ", label, " is not set"));
        if (a.code.length == 0) {
            console2.log(string.concat("WARNING: ", label, " is an EOA, not a Gnosis Safe:"), a);
            return;
        }
        try ISafeLike(a).getThreshold() returns (uint256 t) {
            uint256 n = ISafeLike(a).getOwners().length;
            console2.log(string.concat("preflight: ", label, " looks like a Safe. threshold / owners:"), t, n);
            if (t < 2) console2.log(string.concat("WARNING: ", label, " Safe threshold is 1 (doc asks for 2-of-3 or more)"));
        } catch {
            console2.log(string.concat("WARNING: ", label, " is a contract but not a Gnosis Safe (getThreshold failed):"), a);
        }
    }

    function _requireCode(address a, string memory label) internal view {
        require(a.code.length > 0, string.concat("PREFLIGHT: no code at ", label));
    }

    function _pmOf(address a) internal view returns (address pm) {
        (bool ok, bytes memory ret) = a.staticcall(abi.encodeCall(IHasPoolManager.poolManager, ()));
        require(ok && ret.length == 32, "PREFLIGHT: poolManager() call failed");
        pm = abi.decode(ret, (address));
    }
}
```

## `test/Invariant.t.sol`

```solidity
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
```

## `test/Launchpad.t.sol`

```solidity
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
```

## `test/NoJeet.t.sol`

```solidity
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
```

## `test/NoJeetInvariant.t.sol`

```solidity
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
```

## `test/Preflight.t.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Preflight} from "../script/utils/Preflight.sol";
import {LaunchpadConfig} from "../script/utils/LaunchpadDeployer.sol";

contract PreflightHarness is Preflight {
    function check() external view {
        _requireMainnet();
        _checkV4Mainnet();
    }

    function checkSafe(address a) external view {
        _checkSafe(a, "X");
    }
}

/// Fork-only: the deploy pre-flight passes against live Elysium mainnet and fails on the wrong chain.
contract PreflightForkTest is Test {
    PreflightHarness h;
    bool forked;

    function setUp() public {
        if (!vm.envOr("USE_FORK", true)) return;
        try vm.createSelectFork(vm.envOr("ELYSIUM_RPC_URL", string(LaunchpadConfig.MAINNET_RPC))) returns (uint256) {
            forked = true;
        } catch {}
        h = new PreflightHarness();
    }

    function test_fork_preflight_passes_on_mainnet() public view {
        if (!forked) return;
        h.check();
    }

    function test_fork_preflight_rejects_wrong_chain() public {
        if (!forked) return;
        vm.chainId(99801);
        vm.expectRevert(bytes("PREFLIGHT: chainid != 99901 (Elysium mainnet)"));
        h.check();
    }

    function test_fork_preflight_safe_checks() public {
        if (!forked) return;
        vm.expectRevert(bytes("PREFLIGHT: X is not set"));
        h.checkSafe(address(0));
        h.checkSafe(address(0xdead)); // EOA => warning only
        h.checkSafe(0x21219961aE9c7eBC2733a371d8b1acd66b003cf4); // an existing Safe on Elysium (Montra's), read-only
    }
}
```

## `test/UniversalRouterFork.t.sol`

```solidity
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
```

## `test/utils/LaunchpadTestBase.sol`

```solidity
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
```

## `README.md`

````markdown
# Elysium Launchpad v1 (contracts)

Zero-capital token launchpad on **Kinetiq Elysium** (mainnet `99901`, testnet `99801`, gas = native HYPE) using **Uniswap v4**.
Spec: `launchpad-docs/elysium-launchpad-v1.md`. Internal security review: [`AUDIT.md`](AUDIT.md). **Not professionally audited.**

## Contracts
| File | What it does |
|---|---|
| `src/LaunchToken.sol` | EIP-1167 master ERC-20 (OpenZeppelin). Fixed 1B supply minted once to the hook; no owner/mint/tax/pause/blacklist; holders can burn their own. NoJeet: the hook can flag a wallet `lockedUntil`; a value>0 outgoing transfer from a flagged wallet notifies the hook (forfeit). |
| `src/LaunchFactory.sol` | One-tx launch: launch fee -> treasury, clone + init token, register, `PoolManager.initialize` at `openingTick`, seed, optional first buy, `TokenLaunched`. Safe can set launch fee (cap 0.5 HYPE) and pause new launches. `launch(..., mode)` with `mode` = `Plain` or `NoJeet`, emitted in `TokenLaunchMode`. Deploys `LaunchRouter`. |
| `src/LaunchHook.sol` | v4 hook (flags `0x28EC`). Factory-only pool init, owns the locked token-only seed `[-887200, openingTick]` (no remove path), 1% HYPE fee on buys/sells via return deltas held as ERC-6909 claims, `sweep()` only to treasury, cosmetic `Graduated` at +28,200 ticks, donations blocked, sells past the opening blocked. Safe can lower (never raise) the fee and change the treasury. NoJeet pools: decaying coin buy fee + per-coin lock vault (see below). |
| `src/LaunchRouter.sol` | Native-HYPE router: `buyExactIn`, `buyExactOut` (refunds), `sellExactIn`, `sellExactOut`, all with slippage limits and deadlines. Buyer = `msg.sender`, passed to the hook in hookData. The only route whose NoJeet coin fee is escrowed for the buyer. |
| `src/LaunchLens.sol` | Read-only views: price, FDV, seed HYPE/tokens, graduation progress (Montra-style: HYPE collected vs HYPE at the 16.8x line), globals. NoJeet: mode, `poolCreatedAt`, current coin fee (bps), coins locked; `getWalletLocks(token, wallet)`. No admin functions. |
| `src/libraries/LaunchConstants.sol` | Shared constants + opening-tick validation. |
| `script/DeployLaunchpad.s.sol` | **Primary: mainnet 99901 deploy.** Pre-flight (chainid, v4 code + wiring, owner/treasury), mines the hook salt, deploys hook -> factory -> lens. |
| `script/MainnetSmokeTest.s.sol` | Small-funds mainnet test: launch one coin, tiny buy + sell through the real Universal Router, sweep. |
| `script/testnet/DeployTestnet.s.sol` | Secondary/optional: testnet 99801 (needs `POOL_MANAGER`; testnet addresses unverified). |
| `script/utils/DeployBase.sol` | Shared deploy logic + env parsing. |
| `script/utils/Preflight.sol` | Pre-flight checks (revert on hard failures, WARNING on EOA/non-Safe owner). |
| `script/utils/HookMiner.sol` | CREATE2 salt miner for exact hook flag bits. |
| `script/utils/LaunchpadDeployer.sol` | `LaunchpadConfig`: verified Elysium mainnet v4 addresses, flags, defaults. |
| `test/Launchpad.t.sol` | Unit + fuzz tests (40). |
| `test/NoJeet.t.sol` | NoJeet unit + fuzz tests (42). |
| `test/NoJeetInvariant.t.sol` | NoJeet invariants (vault books, seed, supply, fees). |
| `test/Invariant.t.sol` | Stateful invariant tests (handler: random exact-in/out buys & sells). |
| `test/Preflight.t.sol` | Fork-only: pre-flight passes on mainnet, fails on the wrong chain / unset owner. |
| `test/UniversalRouterFork.t.sol` | Fork-only: real Universal Router 2.2.0 buy/sell + real V4 Quoter. |
| `test/utils/LaunchpadTestBase.sol` | Fork (or local fallback) setup, deployment, helpers. |

## Build & test
```bash
forge build
forge test                       # forks https://rpc.elysium.kinetiq.xyz (real PoolManager); falls back to a local PoolManager
USE_FORK=false forge test        # local PoolManager (fast)
FOUNDRY_PROFILE=deep USE_FORK=false forge test   # 5000 fuzz runs, 256x100 invariant
```
Libraries: v4-core `v4.0.0`, v4-periphery (main, `LiquidityAmounts` only), OpenZeppelin `v5.7.0`, forge-std. Solc 0.8.26, EVM cancun.

## Deploy — mainnet (default)
```bash
cp .env.example .env && $EDITOR .env      # OWNER_ADDRESS, TREASURY_ADDRESS, LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive
source .env
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT                     # simulate
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow  # deploy
```
Small-funds test plan and measured costs: [`docs/MAINNET_SMALL_FUNDS_TEST.md`](docs/MAINNET_SMALL_FUNDS_TEST.md).
Verified addresses: [`docs/ADDRESS_VERIFICATION.md`](docs/ADDRESS_VERIFICATION.md).
Do not send any other tx from the deployer wallet while the deploy runs (the factory address is predicted from the nonce; a mismatch reverts safely).

Testnet (secondary): `forge script script/testnet/DeployTestnet.s.sol --rpc-url $ELYSIUM_TESTNET_RPC_URL --account $DEPLOYER_ACCOUNT` with `POOL_MANAGER` set.

## NoJeet mode (optional, per coin)
Chosen at launch: `factory.launch(name, symbol, uri, salt, firstBuyMinOut, LaunchFactory.LaunchMode.NoJeet)`. Plain mode is unchanged.

- **Coin buy fee** (plan 2.4.1): `elapsed = block.timestamp − poolCreatedAt`. For `elapsed < 86400`: `fee_bps = 5000 − (4900 × elapsed) / 86400` (integer division). From 24h on: 100 bps forever. One rate per swap (block time). Examples: t=0 → 5000; 6h → 3775; 12h → 2550; 24h+ → 100. Worked example at 6h: a 1,000,000-coin buy puts 377,500 in the vault and gives the buyer 622,500. The fee is taken by adjusting swap balances: `afterSwap` for exact-HYPE-in, `beforeSwap` for exact-coin-out. It comes on top of the unchanged 1% HYPE fee.
- **Where it goes:** in the first 24h, router buys lock it for the buyer; outside-router buys (Universal Router etc.) pay the same fee, but it is forfeited at once. **From 24h on, the flat 1% goes straight to the treasury** for every route (not locked).
- **Claim (per-buy clock):** each buy's slice unlocks 24h after that buy. `hook.claim(token)` pays every matured slice to the buying wallet.
- **Forfeit:** any outgoing transfer with value > 0 (sell, transfer, transferFrom, burn) from that wallet before a slice unlocks forfeits **all** its still-active slices. Matured slices are kept. Incoming transfers never affect locks.
- **Gas bound:** max 16 active slices per wallet per coin; at the cap a buy merges into the newest slice (which takes the later unlock).
- **Forfeited coins** stay in the vault. Only the factory owner (Safe) can `burnForfeited` or `sweepForfeited` (to the treasury), capped at the forfeited amount. They are not in `LaunchLens`, and the frontend must not expose them. **They cannot be hidden on-chain**: anyone can see them in the bytecode or a verified ABI.
- NoJeet pools reject outside liquidity (passive HYPE range orders would buy coins without the fee).
- The frontend should trade NoJeet coins through `LaunchRouter` called directly from the user's wallet. Approve the router before selling.
````

## `AUDIT.md`

````markdown
# Internal security review — Elysium Launchpad v1

**This is an internal self-review by the developer, not a professional audit.** Get an independent audit before mainnet.
Date: 1 Dec 2026. Scope: `src/LaunchToken.sol`, `src/LaunchFactory.sol`, `src/LaunchHook.sol`, `src/LaunchRouter.sol`, `src/LaunchLens.sol`, `src/libraries/LaunchConstants.sol`, `src/interfaces/ILockNotifier.sol`. The NoJeet review (section below) is a focused second pass on the new code.
Method: line-by-line manual review against v4-core v4.0.0 (`Hooks.sol`, `PoolManager.sol`, `Pool.sol`), forge unit/fuzz/invariant tests on a fork of Elysium mainnet (real PoolManager, Universal Router, Quoter), Slither 0.11.6.

## Findings
| ID | Severity | Issue | Fix | Status |
|---|---|---|---|---|
| F-01 | Medium | Exact-in buys charge the fee on the full specified input in `beforeSwap`; if the swap partially fills (price limit hit) the trader is overcharged. Same for exact-out sells (fee on full requested output). | `afterSwap` checks the pool's raw delta equals the expected amount and reverts `PartialFill`. Exact-out buys and exact-in sells compute the fee in `afterSwap` from actual amounts, so partial fills there are fine. | Fixed, tested |
| F-02 | Medium | The seed has no liquidity above the opening price. An oversized sell with a MAX price limit walks the price to the extreme for free, leaving a garbage price for indexers and the next buyer. | `afterSwap` reverts `PastOpening` if `sqrtPrice > openingSqrtPrice` after a sell (same rule as Montra). | Fixed, tested |
| F-03 | Medium | `cloneDeterministic(salt)` with a raw user salt lets a mempool watcher front-run the launch with the same salt, stealing the vanity address / DoS-ing the creator. | Clone salt = `keccak256(creator, salt)`. | Fixed, tested |
| F-04 | Medium | Anyone could `PoolManager.initialize` our PoolKey first at a fake price. | `beforeInitialize`: sender must be the factory, PoolId must be registered (PoolId commits to every key field), price must equal the registered opening price. | Fixed, tested |
| F-05 | Low | Collecting the fee with `PoolManager.take` inside `beforeSwap` needs the PoolManager to already hold native HYPE before the trader settles (fails on a fresh/low-balance PM) and pushes ETH into the hook mid-swap. | Fees are minted as ERC-6909 native claims to the hook (`PoolManager.mint`); `sweep()` burns them and `take`s native HYPE straight to the treasury. Invariant: `pendingTreasury == claims`. | Fixed (deviation from doc wording) |
| F-06 | Low | `uint128(int128)` casts of BalanceDelta wrap silently if the sign were ever unexpected. | `SafeCast.toUint128(int128)` (reverts on negative). | Fixed |
| F-07 | Low | ERC-6909 claims transferred to the hook by a third party would be stranded (sweep only moved `pendingTreasury`). | `sweep()` sweeps the hook's full native claim balance. | Fixed, tested |
| F-08 | Low | Hook/factory are mutually dependent; mis-wiring would let another contract init pools. | Hook stores the factory as an immutable; factory constructor requires `hook.factory()==this` and the same PoolManager; deploy script predicts the factory nonce and fails safe. | Fixed, tested |
| F-09 | Low | Token master / clone initialization takeover. | Master locked in its constructor; `initialize` gated to the immutable `FACTORY` (shared by clones) and one-time; clone+init are atomic. | Fixed, tested |
| F-10 | Low | `renounceOwnership` would permanently freeze treasury changes and fee lowering. | Renounce disabled; `Ownable2Step` for transfers. | Fixed |
| F-11 | Info | Slither reentrancy hints (state written after calls to the PoolManager). Calls are only to the trusted PoolManager. | Reordered to CEI where possible (`seedLiquidity` set before `modifyLiquidity`, `pendingTreasury`/event before `mint`). One remaining hint (`graduated` written after `mint` on exact-out buys) is to the trusted PM. | Fixed / accepted |
| F-12 | Info | Unbounded name/symbol/URI strings (gas & indexer griefing). | Caps: name 1..64, symbol 1..16, URI <= 512 bytes. | Fixed, tested |
| F-13 | Low | `Graduated` can be triggered by a flash buy+sell in one tx (costs ~2% of size in fees). Cosmetic only; liquidity never changes. | Option: confirm crossing in a later block (Montra-style). | Acknowledged / open |
| F-14 | Low | Fees round up (max 1 wei per swap). Swaps under 100 wei pay 1 wei and may swap nothing. | By design (protocol-favouring rounding). | Acknowledged |
| F-15 | Low | No anti-snipe: bots can buy right after the launch tx in the same block (the creator's first buy is atomic). | Optional decaying early-buy fee in a later version. | Open |
| F-16 | Low | The Uniswap v4 PoolManager owner (`0xA9aE0c5e…Da8D` on Elysium; `protocolFeeController` currently `0x0`) could enable a protocol fee on all pools, including ours. Traders would pay more; our accounting is unaffected (verified via raw-delta checks). | External; monitor. | Open (external) |
| F-17 | Info | A treasury that reverts on receive blocks launches (fee push) and `sweep`. | Use a Safe; owner can change the treasury. | Acknowledged |
| F-18 | Info | LP fee stays 0 forever (hook never sets the dynamic fee), so outside LPs earn nothing; LP ranges above the opening are unreachable because of F-02. | By design per doc. | Acknowledged |
| F-19 | Info | The factory refund branch is effectively unreachable: an exact-in buy to the MIN price limit always fills, and partial fills revert. Overpaying = a bigger first buy, not a refund. | Frontend must send `launchFee + intended first buy`. | Acknowledged |
| F-20 | Info | Anyone can create *other* pools (no hook / other hooks) for a launched token, or pre-initialize pools for a predicted token address. They cannot touch our pool, but indexers may list them. | Indexers should key on our hook. | Acknowledged |
| F-21 | Info | Tokens sent directly to the hook are stuck (no rescue function, deliberately fewer owner powers). | — | Acknowledged |

## NoJeet mode — focused internal review (1 Dec 2026)
Scope: the mode flag, the decaying coin fee, the lock vault, `LaunchToken._update` notifications, `LaunchRouter`, owner burn/sweep of forfeited coins.
Decisions applied (plan 2.4.1 + Qhawe, 1 Dec 2026): linear bps fee `5000 − 4900·elapsed/86400` from `poolCreatedAt`, flat 100 bps from 24h; **per-buy claim clock**; **after 24h the flat 1% coin fee goes straight to the treasury** (not locked).

| ID | Severity | Issue | Fix | Status |
|---|---|---|---|---|
| NJ-01 | High | OpenZeppelin `transferFrom` accepts a **zero-value** pull with zero allowance. Because any outgoing transfer forfeits, anyone could call `transferFrom(victim, x, 0)` and wipe a victim's active locks. | `_update` only notifies when `value != 0`. Test `test_zero_value_transferFrom_by_stranger_cannot_forfeit` fails without the fix and passes with it. | Fixed, tested |
| NJ-02 | Medium | hookData spoofing: anyone can put any address in hookData through another router. | Buyer is trusted only when `sender == LaunchRouter` (or the factory's own first buy) and hookData is exactly 32 bytes. The router always encodes its own `msg.sender` and delivers coins to that same wallet. The router address is pinned as a hook immutable (factory nonce-2 CREATE, asserted in the factory constructor). | Fixed, tested |
| NJ-03 | Medium | Bypass: buying through Universal Router / another router, or acquiring coins as a passive LP (HYPE-only range orders filled by sellers), would dodge the coin fee. | Outside-router buys pay the **same** coin fee; in the decay phase it goes straight to `forfeited` (no claim), in the flat phase to the treasury. So bypassing gains nothing. Outside liquidity adds are blocked on NoJeet pools (`OutsideLiquidityDisabled`). Plain pools are unchanged. | Fixed by design, tested |
| NJ-04 | Medium | Gas: unbounded per-wallet lock lists would let a busy wallet make its own transfers/claims too expensive. | At most `MAX_LOCKS = 16` slices per wallet per coin. At the cap a new buy merges into the newest slice, which takes the new (later) unlock time. Matured slices fold lazily into one `claimable` number. Measured worst cases (local): forfeit-all transfer ≈150k gas, claim of 16 matured slices ≈99k gas, normal transfer of a flagged-expired/never-locked wallet: one extra SLOAD. | Fixed, tested |
| NJ-05 | Low | Reentrancy through the token → hook callback. | The token clears `lockedUntil[from]` **before** calling `onLockedTransfer`. The hook callback only writes storage (no external calls), only accepts a registered NoJeet coin calling for itself, and cannot revert for such a coin (accounting kept consistent by invariant). `claim` is effects-before-transfer, and transfers **from** the hook never trigger a callback (the hook, PoolManager, router and factory can never be lock holders). Router is `nonReentrant`. | Verified, tested |
| NJ-06 | Low | Timestamp edges. | One rate per block (beforeSwap and afterSwap read the same timestamp). At exactly `poolCreatedAt + 86400` the fee is 100 bps and goes to the treasury; at `86399` it is 101 bps and locks. A slice is claimable at exactly `unlockAt`, and the token flag is active only while `lockedUntil > now`, so the two agree. Arbitrum Orbit sequencer drift is small relative to 24h. | Verified, tested |
| NJ-07 | Low | Contract wallets / aggregators calling `LaunchRouter` become "the buyer": the lock is recorded for the aggregator, and its forwarding transfer forfeits it. | Frontend must call the router directly from the user's wallet. | Acknowledged |
| NJ-08 | Low | A 50% opening buy fee may get NoJeet coins flagged as honeypots by trading terminals (plan 2.4). | Product/listing issue. | Acknowledged |
| NJ-09 | Info | The owner (Safe) gains `burnForfeited` / `sweepForfeited`. Both are capped at `forfeited[token]`, so active and claimable locks can never be touched; sweep goes only to the treasury. These functions **cannot be hidden on-chain**: they are public functions of a deployed contract, visible to anyone in bytecode and in any verified ABI. They are kept out of `LaunchLens` and must not be wired into the frontend. | Documented | Acknowledged |
| NJ-10 | Info | Partial-sell rule: **any** outgoing transfer with value > 0 (sell, transfer, burn, transferFrom) before a slice unlocks forfeits **all** of that wallet's still-active slices, whatever the size. Already-matured slices are kept (claimable). Incoming transfers never affect locks. Self-transfers count as outgoing. | By design (simplest rule that stops wallet-hopping) | Acknowledged |
| NJ-11 | Info | Stale lock slots beyond `count` are not zeroed (gas). | They are never read. Re-writes cost 2.9k instead of 20k. | By design |
| NJ-12 | Info | Coins sent to the hook directly sit outside the books (`balance > lockedTotal + forfeited`) and are stuck (same as F-21). | — | Acknowledged |
| NJ-14 | Info | Slither: `arbitrary-send-erc20` on `LaunchRouter.unlockCallback` (`transferFrom(o.user, PM, …)`). | False positive: `o.user` is always the router entry's `msg.sender`, and `unlockCallback` only runs when the PoolManager calls back the router's own `unlock`. Tested (`NotPoolManager`). New `reentrancy-no-eth/events` hints in `afterSwap`/`_skim` are calls to our own coin (`setLockedUntil`) and the trusted PoolManager (`take`). | Reviewed / false positive |
| NJ-13 | Info | `LaunchFactory.launch` has a 6th `mode` parameter (ABI change for Plain launches too). The mode is emitted in a separate `TokenLaunchMode(token, poolId, mode)` event so `TokenLaunched` keeps its layout. Every coin transfer now does one extra SLOAD (`lockedUntil[from]`, about 2.1k gas cold), also for Plain coins (shared token master). Plain swap maths, fees and seed are byte-for-byte the same logic (all 40 pre-existing tests unchanged and passing). | — | Acknowledged |

**Plan-doc divergence to confirm:** plan 2.4's table says outside-router trades "pay the plain 1% HYPE treasury fee only, with no coin-fee escrow". Per the later instruction to prevent bypass, outside buys here also pay the coin fee (forfeited in the decay phase, treasury after). If outside buys paid no coin fee, every bot would simply skip the router.

Invariants (handler: router exact-in/out buys, outside buys, sells, transfers, claims, time warps, owner burn/sweep): vault coin balance == active + claimable + forfeited; lockedTotal == Σ wallets (active + claimable); token flag == newest active unlock; ≤16 slices; seed liquidity unchanged; supply drops only by owner burns; HYPE fees fully backed; router holds nothing. 256 runs × 100 calls in the deep profile, 0 reverts.

## Checklist covered
- **Reentrancy:** factory `nonReentrant` (transient); hook state updated before PM calls; `sweep` zeroes before unlock; nested `unlock` reverts `AlreadyUnlocked`. Unlock callbacks only accept `msg.sender == PoolManager`, and the PM only calls back the address that called `unlock`.
- **Access control:** `register`/`seed` factory-only; hook callbacks PoolManager-only; admin functions `onlyOwner` (Safe). Owner can't touch the seed, mint, stop trading, raise fees or upgrade (no proxies).
- **Fee routing & delta accounting:** all four cases (exact-in/out × buy/sell) verified in tests to be 1% of gross HYPE, in HYPE only, credited as a hook delta and offset by an ERC-6909 mint, so every unlock nets to zero. Hook calls made by the hook itself skip hooks in v4; the hook never swaps.
- **Tick/range math:** spacing 200; seed `[-887200, openingTick]`; pool initialized exactly at `openingTick` ⇒ `tick == tickUpper` ⇒ token-only; `getLiquidityForAmount1` rounds down ⇒ tokensIn ≤ 1B; dust burned; liquidity ≤ max-per-tick checked; graduation tick (`openingTick − 28,200`) must lie inside the range. Buys move the tick **down**; the badge fires at `tick <= openingTick − 28,200`.
- **One-sided edge cases:** zero active liquidity at open (crossing the upper tick on the first buy works); huge buys toward the MIN price; sells back exactly to the opening; tiny (1-wei) swaps.
- **Native HYPE:** factory settles exactly `spent` via `settle{value}`; sweep `take`s straight to the treasury; hook and factory never hold HYPE (no `receive`).
- **CREATE2:** hook salt mined for exactly `0x28EC`; squatting the hook address just deploys the identical contract; factory address prediction fails safe.

## Tooling
- Slither 0.11.6 (`--filter-paths lib|test|script`), re-run after NoJeet: one high-labelled hint (`arbitrary-send-erc20` in the router), a false positive (NJ-14); otherwise no high/medium findings; the remaining hints are covered above. Slither **could not generate IR for `LaunchFactory.unlockCallback`** (a parser limitation), so that function was reviewed by hand only.

## Not verified
- No professional audit, no formal verification, no testnet or mainnet deployment.
- Plan is now mainnet-first with ~$5 of HYPE (no testnet round). Mainnet v4 addresses are verified on-chain and against Uniswap's docs
  (`docs/ADDRESS_VERIFICATION.md`); deploy/launch/trade were exercised end-to-end on a local fork of mainnet only.
- Testnet 99801 (now secondary): the RPC URL and v4 addresses were not confirmed; the testnet script needs `POOL_MANAGER` set and checked.
- PositionManager-based outside LPs (tested only through v4's `PoolModifyLiquidityTest`). Universal Router tested only for exact-in single-hop native↔token swaps; exact-out and multi-hop through UR not tested.
- Arbitrum Orbit specifics (ArbOS gas accounting, precompiles) aren't modelled by a forked EVM.
- GMGN/indexer listing; legal (FSCA).
````

## `docs/ADDRESS_VERIFICATION.md`

````markdown
# Elysium mainnet (99901) Uniswap v4 address verification — 1 Dec 2026

Checked live via `https://rpc.elysium.kinetiq.xyz` (chainId 99901, block ~14.35M) and against Uniswap's official
v4 deployments page (https://developers.uniswap.org/docs/protocols/v4/deployments, section "Elysium: 99901").

| Contract | Address | Code (bytes) | On-chain identity checks | Uniswap docs | Status |
|---|---|---|---|---|---|
| PoolManager | `0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1` | 24,009 | `owner()` = `0xA9aE0c5eb238a519b7f5Af27415eb6Dd0744Da8D` (a 7,310-byte contract, not a Safe); `protocolFeeController()` = `0x0` (no Uniswap protocol fee possible until set); every other v4 contract below points to it | listed | **Confirmed** |
| PositionManager | `0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518` | 19,965 | `poolManager()` = PoolManager ✔; `permit2()` = Permit2 ✔; `name()` = "Uniswap v4 Positions NFT"; `WETH9()` = `0xbA876237…5E81` | listed | **Confirmed** |
| V4Quoter | `0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5` | 6,118 | `poolManager()` = PoolManager ✔; fork test: quote == executed buy | listed | **Confirmed** |
| StateView | `0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE` | 3,531 | `poolManager()` = PoolManager ✔ | listed | **Confirmed** |
| Universal Router 2.2.0 | `0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a` | 23,233 | `poolManager()` = PoolManager ✔; `V4_POSITION_MANAGER()` = PositionManager ✔; fork test buy+sell with the 6-field `ExactInputSingleParams` (incl. `minHopPriceX36`) ✔ | listed (2.1.2 also listed at `0xA13f…4b45`, unused) | **Confirmed** |
| Permit2 | `0x000000000022D473030F116dDEE9F6B43aC78BA3` | 9,152 | `DOMAIN_SEPARATOR()` = `0x64ccb4b3…0330` = EIP-712("Permit2", chainId 99901, this address) recomputed locally ✔ | listed | **Confirmed** |
| CREATE2 Deployer Proxy | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | 69 | standard 69-byte deterministic deployer; used to deploy the hook (mainnet-fork dry run succeeded) | n/a (not Uniswap) | **Confirmed** |

Also seen: Safe contracts exist on Elysium (SafeProxyFactory 1.4.1 `0x4e1D…ec67`, SafeL2 1.4.1 `0x29fc…C762`, Safe 1.3.0 singletons),
so a Gnosis Safe can be used as owner/treasury. Kinetiq's own docs were not found to list Uniswap addresses; third-party pages
(Ascend docs, Bitquery, Envio indexer) list the same addresses.

These checks are automated in `script/utils/Preflight.sol` and run before every deploy/smoke-test (and in `test/Preflight.t.sol`).
````

## `docs/MAINNET_SMALL_FUNDS_TEST.md`

````markdown
# Small-funds mainnet test (~$5 of HYPE) — Elysium 99901

Goal: deploy the launchpad on mainnet, launch one **Plain** coin, buy and sell a tiny amount through the real Uniswap
Universal Router, and sweep fees — spending about $5 of HYPE. **This is still unaudited code**: only use money you can lose,
and don't promote the deployment publicly.

## Measured cost (local anvil fork of mainnet, 1 Dec 2026; re-measured after NoJeet)
Gas price from the RPC: **0.5005 gwei** (`cast gas-price --rpc-url elysium`). HYPE ≈ $69.65.

| Step | Gas (measured) | HYPE at 0.5005 gwei | USD |
|---|---|---|---|
| Deploy: LaunchHook (via CREATE2 proxy) | 3,928,643 | 0.00197 | $0.14 |
| Deploy: LaunchFactory (+ token master + LaunchRouter) | 3,768,746 | 0.00189 | $0.13 |
| Deploy: LaunchLens | 1,614,448 | 0.00081 | $0.06 |
| **Deploy total** | **9,311,837** | **0.00466** | **$0.32** |
| Launch (Plain, with 0.001 HYPE first buy) | 722,593 | 0.00036 | $0.03 |
| UR buy | 149,180 | 0.00007 | <$0.01 |
| token approve + Permit2 approve | 96,752 | 0.00005 | <$0.01 |
| UR sell | 158,109 | 0.00008 | <$0.01 |
| sweep() | 49,168 | 0.00002 | <$0.01 |
| **Smoke test total** | **1,175,802** | **0.00059** | **$0.04** |

Parent-chain (L1) data overhead measured with `eth_estimateGas` on the live RPC: ~1% extra gas (719,524 live vs 712,691 local for the token
master). Budget +5% for it and price moves.

**Value moved (not gas):** launch fee 0.029 HYPE → treasury; first buy 0.001 + UR buy 0.002 HYPE (about half comes back from the sell, minus 2× 1% fee).

**Worst case out of pocket** (treasury is somebody else's Safe): 0.0047 + 0.0006 + 0.029 + 0.003 ≈ **0.037 HYPE ≈ $2.60**.
If the treasury is your own wallet/Safe, the launch fee and the 1% fees come back and the real spend is ≈ 0.006 HYPE (≈ $0.45).
➡ **~$5 (≈ 0.0718 HYPE) is enough**, with ~0.034 HYPE headroom. Re-measured after the NoJeet change on a local anvil fork of mainnet (deploy + smoke test; nothing broadcast to the real chain).
Note forge reserves `gasLimit × maxFee` up front per tx (largest ≈ 3.9M gas × ~1 gwei ≈ 0.0039 HYPE), still well inside the budget.
To make it cheaper, set `LAUNCH_FEE_WEI=0` for the test deploy and raise it later with `factory.setLaunchFee()` from the owner.

## Steps
```bash
cd elysium-launchpad
cp .env.example .env            # fill OWNER_ADDRESS (+ TREASURY_ADDRESS), LAUNCH_FEE_WEI
cast wallet import elysium-deployer --interactive      # one-time, encrypted keystore
source .env

# 0) sanity
cast chain-id --rpc-url elysium                        # must print 99901
cast balance $(cast wallet address --account $DEPLOYER_ACCOUNT) --rpc-url elysium --ether

# 1) SIMULATE the deploy (sends nothing). Read the WARNING lines.
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT

# 2) DEPLOY for real (do not send any other tx from this wallet while it runs)
forge script script/DeployLaunchpad.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow

# 3) put the printed LaunchFactory address in .env as FACTORY, then simulate + run the smoke test
source .env
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT
forge script script/MainnetSmokeTest.s.sol --rpc-url elysium --account $DEPLOYER_ACCOUNT --broadcast --slow
```

## What to check afterwards
- Explorer (https://elysium.kinetiq.xyz/explorer): `TokenLaunched`, `PoolSeeded`, two `FeeTaken`, `TreasurySwept`.
- `cast call $FACTORY "launchFee()(uint256)" --rpc-url elysium`, `hook.owner()`, `hook.treasury()`.
- Treasury received the launch fee + ~1% of each trade.
- The coin shows up on the Uniswap interface / GMGN as a v4 pool (GMGN needs our factory+hook added to label it as a launchpad).

## If the owner/treasury was your own wallet for the test
Move to the Safe before any public use: from the current owner call `hook.transferOwnership(SAFE)` and
`factory.transferOwnership(SAFE)`, then execute `acceptOwnership()` on both from the Safe, and `hook.setTreasury(SAFE)`.
The launch fee and fee settings stay as configured; nothing else is upgradable.
````
