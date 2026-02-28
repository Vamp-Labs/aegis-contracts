// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DataTypes} from "../libraries/DataTypes.sol";

/// @title ISentinel
/// @notice Core interface for the Aegis Sentinel protocol — position management and migration engine.
interface ISentinel {
    // ─────────────────────────────────────────────────────────────────────────
    // Position Management
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Register a new position under Aegis Sentinel protection.
    /// @dev The caller must have approved the Sentinel contract to redeem their vault shares.
    ///      The safeHavenVault must be an approved entry in the SafeHavenRegistry.
    /// @param sourceVault    ERC-4626 vault where user's funds are currently deposited.
    /// @param safeHavenVault ERC-4626 vault to migrate funds into on trigger.
    /// @param shares         Number of ERC-4626 shares to protect.
    /// @param riskConfig     Risk trigger configuration for this position.
    /// @return positionId    Unique identifier of the created position.
    function registerPosition(
        address sourceVault,
        address safeHavenVault,
        uint256 shares,
        DataTypes.RiskConfig calldata riskConfig
    ) external returns (bytes32 positionId);

    /// @notice Update the risk configuration for an existing position.
    /// @param positionId  Identifier of the position to update.
    /// @param riskConfig  New risk configuration to apply.
    function updateRiskConfig(
        bytes32 positionId,
        DataTypes.RiskConfig calldata riskConfig
    ) external;

    /// @notice Remove a position and deactivate Aegis protection.
    /// @dev The caller must be the position owner.
    /// @param positionId Identifier of the position to remove.
    function removePosition(bytes32 positionId) external;

    // ─────────────────────────────────────────────────────────────────────────
    // Migration
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Manually trigger an emergency migration (authorized addresses only).
    /// @dev This is a failsafe — normal operation goes through Chainlink Automation.
    /// @param positionId   Identifier of the position to migrate.
    /// @param minAmountOut Minimum acceptable output asset amount (slippage protection).
    function emergencyMigrate(
        bytes32 positionId,
        uint256 minAmountOut
    ) external;

    // ─────────────────────────────────────────────────────────────────────────
    // Chainlink Automation
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Called off-chain by Chainlink Automation nodes each block to check if upkeep is needed.
    /// @param checkData Encoded data for the check — can target specific positions or be empty.
    /// @return upkeepNeeded True if performUpkeep should be called.
    /// @return performData  ABI-encoded array of MigrationParams for positions needing migration.
    function checkUpkeep(
        bytes calldata checkData
    ) external view returns (bool upkeepNeeded, bytes memory performData);

    /// @notice Called on-chain by Chainlink Automation to execute pending migrations.
    /// @param performData ABI-encoded migration parameters from checkUpkeep.
    function performUpkeep(bytes calldata performData) external;

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Retrieve all details for a position.
    /// @param positionId Identifier of the position.
    /// @return position  The full UserPosition struct.
    function getPosition(
        bytes32 positionId
    ) external view returns (DataTypes.UserPosition memory position);

    /// @notice Returns all position IDs registered by a given owner.
    /// @param owner Address of the position owner.
    /// @return positionIds Array of position identifiers.
    function getPositionsByOwner(
        address owner
    ) external view returns (bytes32[] memory positionIds);

    /// @notice Returns the total number of active protected positions.
    function activePositionCount() external view returns (uint256);
}
