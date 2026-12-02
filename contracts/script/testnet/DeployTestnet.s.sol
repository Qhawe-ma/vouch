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
