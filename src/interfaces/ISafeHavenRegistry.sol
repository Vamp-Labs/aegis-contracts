// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DataTypes} from "../libraries/DataTypes.sol";

/// @title ISafeHavenRegistry
/// @notice Interface for the governance-controlled registry of approved safe haven vaults.
interface ISafeHavenRegistry {
    // ─────────────────────────────────────────────────────────────────────────
    // Mutative Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Add a new vault to the approved safe haven registry.
    /// @dev Caller must hold REGISTRY_ADMIN_ROLE. Vault must implement ERC-4626.
    /// @param vault       Address of the ERC-4626 vault to register.
    /// @param riskScore   Governance-assigned risk score (0 = safest, 100 = riskiest).
    /// @param lastAuditAt Unix timestamp of the vault's most recent security audit.
    function addVault(
        address vault,
        uint8 riskScore,
        uint64 lastAuditAt
    ) external;

    /// @notice Remove a vault from the registry.
    /// @dev Caller must hold REGISTRY_ADMIN_ROLE. Does not affect active positions using this vault.
    /// @param vault Address of the vault to remove.
    function removeVault(address vault) external;

    /// @notice Update the metadata of an existing registered vault.
    /// @param vault       Address of the vault to update.
    /// @param riskScore   Updated risk score.
    /// @param lastAuditAt Updated audit timestamp.
    /// @param isActive    Whether the vault should accept new migrations.
    function updateVault(
        address vault,
        uint8 riskScore,
        uint64 lastAuditAt,
        bool isActive
    ) external;

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Returns metadata for a registered vault.
    /// @param vault Address of the vault.
    /// @return info The VaultInfo struct for this vault.
    function getVault(
        address vault
    ) external view returns (DataTypes.VaultInfo memory info);

    /// @notice Check whether a vault address is an approved, active safe haven.
    /// @param vault Address to check.
    /// @return True if the vault is registered and active.
    function isApprovedVault(address vault) external view returns (bool);

    /// @notice Returns the list of all registered safe haven vault addresses.
    /// @return vaults Array of vault addresses in the registry.
    function getAllVaults() external view returns (address[] memory vaults);

    /// @notice Returns all active (accepting migrations) safe haven vault addresses.
    /// @return vaults Array of active vault addresses.
    function getActiveVaults() external view returns (address[] memory vaults);

    /// @notice Returns the total number of registered vaults.
    function vaultCount() external view returns (uint256);
}
