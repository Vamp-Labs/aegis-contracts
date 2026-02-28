// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title DataTypes
/// @notice Core data structures and enumerations shared across the Aegis Sentinel protocol.
library DataTypes {
    // ─────────────────────────────────────────────────────────────────────────
    // Enumerations
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Severity level of a security threat signal.
    enum ThreatLevel {
        LOW, // Informational or minimal risk
        MEDIUM, // Moderate risk — heightened monitoring
        HIGH, // Significant risk — prepare for migration
        CRITICAL // Immediate migration required
    }

    /// @notice The category of risk trigger configured by a user for their position.
    enum TriggerType {
        HEALTH_FACTOR, // Collateral health factor drops below threshold (e.g., HF < 1.15)
        TVL_DROP, // Protocol TVL drops by a % within a time window
        SECURITY_SIGNAL, // Forta / Hypernative security feed emits a signal at or above threshold
        DEPEG // Asset depegs from its expected price by more than threshold %
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Structs
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Risk configuration set by the user per position.
    /// @param triggerType  The category of risk event to watch.
    /// @param threshold    Trigger value — interpretation depends on triggerType:
    ///                       HEALTH_FACTOR: minimum HF * 1e18 (e.g. 1.15e18)
    ///                       TVL_DROP:      max allowed % drop in bps (e.g. 3000 = 30%)
    ///                       SECURITY_SIGNAL: minimum ThreatLevel (uint8)
    ///                       DEPEG:         max allowed deviation in bps (e.g. 300 = 3%)
    /// @param timeWindow   Duration in seconds used for TVL drop observation window.
    /// @param minThreat    Minimum threat level that triggers a security-signal migration.
    struct RiskConfig {
        TriggerType triggerType;
        uint256 threshold;
        uint64 timeWindow;
        ThreatLevel minThreat;
    }

    /// @notice Represents a single user's protected lending position.
    /// @param owner          Wallet address of the position owner.
    /// @param sourceVault    ERC-4626 vault address where funds currently reside.
    /// @param safeHavenVault Target ERC-4626 vault to migrate to on trigger.
    /// @param shares         Number of shares held in sourceVault.
    /// @param riskConfig     Trigger configuration for this position.
    /// @param active         Whether Aegis is actively protecting this position.
    /// @param createdAt      Block timestamp when position was registered.
    struct UserPosition {
        address owner;
        address sourceVault;
        address safeHavenVault;
        uint256 shares;
        RiskConfig riskConfig;
        bool active;
        uint64 createdAt;
    }

    /// @notice Parameters passed to the migration engine for atomic Withdraw → Swap → Deposit.
    /// @param positionId   Identifier of the position being migrated.
    /// @param sourceVault  ERC-4626 vault to withdraw from.
    /// @param destVault    ERC-4626 safe haven vault to deposit into.
    /// @param shares       Number of source vault shares to redeem.
    /// @param minAmountOut Minimum underlying asset (after swap) acceptable — slippage protection.
    struct MigrationParams {
        bytes32 positionId;
        address sourceVault;
        address destVault;
        uint256 shares;
        uint256 minAmountOut;
    }

    /// @notice A security signal submitted by an oracle or keeper.
    /// @param protocolId   Address or identifier of the flagged protocol/vault.
    /// @param threatLevel  Severity of the threat.
    /// @param timestamp    Unix timestamp when the signal was emitted.
    /// @param source       Address of the oracle/feed that submitted the signal.
    /// @param confirmations Number of independent sources that confirmed this signal.
    struct SecuritySignal {
        bytes32 protocolId;
        ThreatLevel threatLevel;
        uint64 timestamp;
        address source;
        uint8 confirmations;
    }

    /// @notice Metadata for a vault registered as an approved safe haven.
    /// @param vaultAddress     On-chain address of the ERC-4626 compliant vault.
    /// @param asset            Underlying asset token (e.g., USDC, WETH).
    /// @param isActive         Whether the vault is currently accepting migrations.
    /// @param addedAt          Timestamp when the vault was added to the registry.
    /// @param lastAuditAt      Timestamp of the most recent security audit (0 = unset).
    /// @param riskScore        Governance-assigned risk score: 0 (safest) to 100 (riskiest).
    struct VaultInfo {
        address vaultAddress;
        address asset;
        bool isActive;
        uint64 addedAt;
        uint64 lastAuditAt;
        uint8 riskScore;
    }
}
