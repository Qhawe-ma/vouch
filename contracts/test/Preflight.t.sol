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
