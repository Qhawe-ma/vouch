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
