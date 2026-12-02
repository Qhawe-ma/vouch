// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Callback the LaunchToken makes into the LaunchHook when a wallet with an ACTIVE NoJeet lock sends tokens.
interface ILockNotifier {
    function onLockedTransfer(address wallet) external;
}
