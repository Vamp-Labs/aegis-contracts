// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DataTypes} from "./DataTypes.sol";

/// @title Events
/// @notice Protocol-wide events for the Aegis Sentinel system.
/// @dev All events are defined here for consistent indexing and audit trail.
library Events {
    // ─────────────────────────────────────────────────────────────────────────
    // Position Lifecycle
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when a user registers a new protected position.
    /// @param positionId   Unique identifier for this position.
    /// @param owner        Position owner's wallet address.
    /// @param sourceVault  Source ERC-4626 vault address.
    /// @param safeHavenVault Target safe haven vault address.
    /// @param shares       Number of shares being protected.
    event PositionRegistered(
        bytes32 indexed positionId,
        address indexed owner,
        address indexed sourceVault,
        address safeHavenVault,
        uint256 shares
    );

    /// @notice Emitted when a user updates the risk configuration of their position.
    /// @param positionId  The position being updated.
    /// @param owner       Position owner.
    event PositionUpdated(bytes32 indexed positionId, address indexed owner);

    /// @notice Emitted when a position is deactivated (user unregisters protection).
    /// @param positionId  The position that was removed.
    /// @param owner       Position owner.
    event PositionRemoved(bytes32 indexed positionId, address indexed owner);

    // ─────────────────────────────────────────────────────────────────────────
    // Migration
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Full on-chain audit record of a completed migration.
    /// @param positionId     Position that was migrated.
    /// @param owner          Position owner.
    /// @param fromVault      Source vault funds were withdrawn from.
    /// @param toVault        Safe haven vault funds were deposited into.
    /// @param sharesRedeemed Shares burned from source vault.
    /// @param sharesReceived New shares minted in the safe haven vault.
    /// @param protocolFee    Fee amount taken by the protocol (in underlying asset).
    event MigrationExecuted(
        bytes32 indexed positionId,
        address indexed owner,
        address indexed fromVault,
        address toVault,
        uint256 sharesRedeemed,
        uint256 sharesReceived,
        uint256 protocolFee
    );

    // ─────────────────────────────────────────────────────────────────────────
    // Risk & Oracle
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when a risk threshold breach is detected for a position.
    /// @param positionId   The position whose threshold was breached.
    /// @param triggerType  Which type of trigger fired.
    /// @param value        The actual measured value at time of breach.
    /// @param threshold    The configured threshold that was exceeded.
    event RiskThresholdBreached(
        bytes32 indexed positionId,
        DataTypes.TriggerType triggerType,
        uint256 value,
        uint256 threshold
    );

    /// @notice Emitted when a security signal is received and stored.
    /// @param protocolId   Protocol/vault that was flagged.
    /// @param threatLevel  Severity of the threat.
    /// @param source       Oracle address that submitted the signal.
    /// @param confirmations Number of confirmations at time of emission.
    event SecuritySignalReceived(
        bytes32 indexed protocolId,
        DataTypes.ThreatLevel threatLevel,
        address indexed source,
        uint8 confirmations
    );

    /// @notice Emitted when a signal reaches the required consensus threshold.
    /// @param protocolId     Protocol/vault confirmed as threatened.
    /// @param threatLevel    Confirmed severity.
    /// @param confirmations  Final confirmation count.
    event SignalConfirmed(
        bytes32 indexed protocolId,
        DataTypes.ThreatLevel threatLevel,
        uint8 confirmations
    );

    // ─────────────────────────────────────────────────────────────────────────
    // Safe Haven Registry
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when a new vault is approved and added to the registry.
    /// @param vault   Address of the newly approved vault.
    /// @param asset   Underlying asset of the vault.
    event VaultAdded(address indexed vault, address indexed asset);

    /// @notice Emitted when a vault is removed from the approved registry.
    /// @param vault   Address of the removed vault.
    event VaultRemoved(address indexed vault);

    /// @notice Emitted when a vault's metadata is updated (e.g., new audit timestamp).
    /// @param vault   Address of the updated vault.
    event VaultUpdated(address indexed vault);

    // ─────────────────────────────────────────────────────────────────────────
    // Circuit Breaker
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when the circuit breaker is activated, pausing migrations.
    /// @param reason  Human-readable trigger reason for the pause.
    event CircuitBreakerTriggered(string reason);

    /// @notice Emitted when the circuit breaker is deactivated.
    event CircuitBreakerReset();

    // ─────────────────────────────────────────────────────────────────────────
    // Oracle Registry
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when a new oracle feed is registered.
    /// @param oracle  Address of the registered oracle.
    event OracleAdded(address indexed oracle);

    /// @notice Emitted when an oracle feed is removed.
    /// @param oracle  Address of the removed oracle.
    event OracleRemoved(address indexed oracle);

    // ─────────────────────────────────────────────────────────────────────────
    // Admin / Config
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Emitted when the protocol migration fee is updated.
    /// @param newFeeBps  New fee in basis points.
    event ProtocolFeeUpdated(uint256 newFeeBps);
}
