// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {DataTypes} from "../../src/libraries/DataTypes.sol";

/// @title DataTypesTest
/// @notice Unit tests verifying that DataTypes enums and structs are correctly defined.
contract DataTypesTest is Test {
    // ─────────────────────────────────────────────────────────────────────────
    // ThreatLevel Enum
    // ─────────────────────────────────────────────────────────────────────────

    function test_ThreatLevel_Values() public pure {
        assertEq(uint8(DataTypes.ThreatLevel.LOW), 0);
        assertEq(uint8(DataTypes.ThreatLevel.MEDIUM), 1);
        assertEq(uint8(DataTypes.ThreatLevel.HIGH), 2);
        assertEq(uint8(DataTypes.ThreatLevel.CRITICAL), 3);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // TriggerType Enum
    // ─────────────────────────────────────────────────────────────────────────

    function test_TriggerType_Values() public pure {
        assertEq(uint8(DataTypes.TriggerType.HEALTH_FACTOR), 0);
        assertEq(uint8(DataTypes.TriggerType.TVL_DROP), 1);
        assertEq(uint8(DataTypes.TriggerType.SECURITY_SIGNAL), 2);
        assertEq(uint8(DataTypes.TriggerType.DEPEG), 3);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // RiskConfig Struct
    // ─────────────────────────────────────────────────────────────────────────

    function test_RiskConfig_HealthFactor() public pure {
        DataTypes.RiskConfig memory cfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.HEALTH_FACTOR,
            threshold: 1.15e18, // HF of 1.15
            timeWindow: 0,
            minThreat: DataTypes.ThreatLevel.LOW
        });

        assertEq(cfg.threshold, 1.15e18);
        assertEq(
            uint8(cfg.triggerType),
            uint8(DataTypes.TriggerType.HEALTH_FACTOR)
        );
    }

    function test_RiskConfig_TVLDrop() public pure {
        DataTypes.RiskConfig memory cfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.TVL_DROP,
            threshold: 3000, // 30% in bps
            timeWindow: 3600, // 1 hour
            minThreat: DataTypes.ThreatLevel.LOW
        });

        assertEq(cfg.threshold, 3000);
        assertEq(cfg.timeWindow, 3600);
    }

    function test_RiskConfig_SecuritySignal() public pure {
        DataTypes.RiskConfig memory cfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.SECURITY_SIGNAL,
            threshold: 0,
            timeWindow: 0,
            minThreat: DataTypes.ThreatLevel.CRITICAL
        });

        assertEq(uint8(cfg.minThreat), uint8(DataTypes.ThreatLevel.CRITICAL));
    }

    function test_RiskConfig_Depeg() public pure {
        DataTypes.RiskConfig memory cfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.DEPEG,
            threshold: 300, // 3% in bps
            timeWindow: 0,
            minThreat: DataTypes.ThreatLevel.LOW
        });

        assertEq(cfg.threshold, 300);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // UserPosition Struct
    // ─────────────────────────────────────────────────────────────────────────

    function test_UserPosition_Fields() public {
        address owner = makeAddr("owner");
        address src = makeAddr("sourceVault");
        address safe = makeAddr("safeHavenVault");

        DataTypes.RiskConfig memory riskCfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.HEALTH_FACTOR,
            threshold: 1.1e18,
            timeWindow: 0,
            minThreat: DataTypes.ThreatLevel.LOW
        });

        DataTypes.UserPosition memory pos = DataTypes.UserPosition({
            owner: owner,
            sourceVault: src,
            safeHavenVault: safe,
            shares: 1000e18,
            riskConfig: riskCfg,
            active: true,
            createdAt: uint64(block.timestamp)
        });

        assertEq(pos.owner, owner);
        assertEq(pos.sourceVault, src);
        assertEq(pos.safeHavenVault, safe);
        assertEq(pos.shares, 1000e18);
        assertTrue(pos.active);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MigrationParams Struct
    // ─────────────────────────────────────────────────────────────────────────

    function test_MigrationParams_Fields() public {
        bytes32 id = keccak256("position_1");
        address src = makeAddr("src");
        address dst = makeAddr("dst");

        DataTypes.MigrationParams memory params = DataTypes.MigrationParams({
            positionId: id,
            sourceVault: src,
            destVault: dst,
            shares: 500e18,
            minAmountOut: 490e18 // 2% slippage tolerance
        });

        assertEq(params.positionId, id);
        assertEq(params.sourceVault, src);
        assertEq(params.destVault, dst);
        assertEq(params.shares, 500e18);
        assertEq(params.minAmountOut, 490e18);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // SecuritySignal Struct
    // ─────────────────────────────────────────────────────────────────────────

    function test_SecuritySignal_Fields() public {
        bytes32 protocolId = keccak256(abi.encodePacked(makeAddr("protocol")));
        address oracleSource = makeAddr("oracle");

        DataTypes.SecuritySignal memory signal = DataTypes.SecuritySignal({
            protocolId: protocolId,
            threatLevel: DataTypes.ThreatLevel.CRITICAL,
            timestamp: uint64(block.timestamp),
            source: oracleSource,
            confirmations: 2
        });

        assertEq(signal.protocolId, protocolId);
        assertEq(
            uint8(signal.threatLevel),
            uint8(DataTypes.ThreatLevel.CRITICAL)
        );
        assertEq(signal.confirmations, 2);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // VaultInfo Struct
    // ─────────────────────────────────────────────────────────────────────────

    function test_VaultInfo_Fields() public {
        // warp forward so we can safely subtract 30 days without underflow
        vm.warp(90 days);

        address vault = makeAddr("vault");
        address asset = makeAddr("usdc");

        DataTypes.VaultInfo memory info = DataTypes.VaultInfo({
            vaultAddress: vault,
            asset: asset,
            isActive: true,
            addedAt: uint64(block.timestamp),
            lastAuditAt: uint64(block.timestamp - 30 days),
            riskScore: 10
        });

        assertEq(info.vaultAddress, vault);
        assertEq(info.asset, asset);
        assertTrue(info.isActive);
        assertEq(info.riskScore, 10);
    }
}
