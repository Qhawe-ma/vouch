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
