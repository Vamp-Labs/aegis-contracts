// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {AegisSentinel} from "../src/core/AegisSentinel.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @title DeployAegisSentinel
/// @notice Deploys AegisSentinel, the main protocol contract.
/// @dev Run third. Requires REGISTRY_ADDRESS and RISK_ORACLE_ADDRESS to be set in env,
///      which are the broadcast outputs from the previous two deploy scripts.
contract DeployAegisSentinel is Script {
    function run()
        external
        returns (AegisSentinel sentinel, HelperConfig config)
    {
        config = new HelperConfig();
        HelperConfig.NetworkConfig memory cfg = config.activeConfig();

        // ─── Read previously deployed contract addresses from env ───────────
        address registryAddress;
        address riskOracleAddress;

        if (cfg.deployMocks) {
            // Local Anvil: read from env (set by previous script broadcasts or manually)
            registryAddress = vm.envOr("REGISTRY_ADDRESS", address(0));
            riskOracleAddress = vm.envOr("RISK_ORACLE_ADDRESS", address(0));

            // If not provided, revert with helpful message
            require(
                registryAddress != address(0),
                "DeployAegisSentinel: set REGISTRY_ADDRESS env var (output of DeployCoreInfrastructure)"
            );
            require(
                riskOracleAddress != address(0),
                "DeployAegisSentinel: set RISK_ORACLE_ADDRESS env var (output of DeployRiskOracle)"
            );
        } else {
            // Sepolia: env vars are mandatory
            registryAddress = vm.envAddress("REGISTRY_ADDRESS");
            riskOracleAddress = vm.envAddress("RISK_ORACLE_ADDRESS");
        }

        console2.log("=== Deploying Aegis Sentinel ===");
        console2.log("Network chain ID  :", block.chainid);
        console2.log("Admin             :", cfg.admin);
        console2.log("Fee recipient     :", cfg.feeRecipient);
        console2.log("Protocol fee BPS  :", cfg.protocolFeeBps);
        console2.log("Registry          :", registryAddress);
        console2.log("Risk Oracle       :", riskOracleAddress);

        vm.startBroadcast();
        sentinel = new AegisSentinel(
            cfg.admin,
            registryAddress,
            riskOracleAddress,
            cfg.feeRecipient,
            cfg.protocolFeeBps
        );
        vm.stopBroadcast();

        console2.log("AegisSentinel     :", address(sentinel));
        console2.log("================================");
    }
}
