// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {RiskOracle} from "../src/core/RiskOracle.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @title DeployRiskOracle
/// @notice Deploys RiskOracle with oracle nodes from environment.
/// @dev Run second, after DeployCoreInfrastructure.
///      Pass ORACLE_NODES env var as comma-separated addresses to register initial nodes.
contract DeployRiskOracle is Script {
    function run() external returns (RiskOracle oracle, HelperConfig config) {
        config = new HelperConfig();
        HelperConfig.NetworkConfig memory cfg = config.activeConfig();

        console2.log("=== Deploying Risk Oracle ===");
        console2.log("Network chain ID          :", block.chainid);
        console2.log("Admin                     :", cfg.admin);
        console2.log("Required confirmations    :", cfg.requiredConfirmations);
        console2.log("Signal TTL (seconds)      :", cfg.signalTTL);
        console2.log(
            "Circuit breaker threshold :",
            cfg.circuitBreakerThreshold
        );

        vm.startBroadcast();
        oracle = new RiskOracle(
            cfg.admin,
            cfg.requiredConfirmations,
            cfg.signalTTL,
            cfg.circuitBreakerThreshold
        );
        vm.stopBroadcast();

        console2.log("RiskOracle                :", address(oracle));
        console2.log("============================");
    }
}
