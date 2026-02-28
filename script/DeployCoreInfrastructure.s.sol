// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {SafeHavenRegistry} from "../src/core/SafeHavenRegistry.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @title DeployCoreInfrastructure
/// @notice Deploys SafeHavenRegistry.
/// @dev Run first. The deployed address is consumed by DeployAegisSentinel.
contract DeployCoreInfrastructure is Script {
    function run()
        external
        returns (SafeHavenRegistry registry, HelperConfig config)
    {
        config = new HelperConfig();
        HelperConfig.NetworkConfig memory cfg = config.activeConfig();

        console2.log("=== Deploying Core Infrastructure ===");
        console2.log("Network chain ID   :", block.chainid);
        console2.log("Admin              :", cfg.admin);

        vm.startBroadcast();
        registry = new SafeHavenRegistry(cfg.admin);
        vm.stopBroadcast();

        console2.log("SafeHavenRegistry  :", address(registry));
        console2.log("===================================");
    }
}
