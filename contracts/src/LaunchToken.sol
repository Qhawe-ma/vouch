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
