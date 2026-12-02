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
