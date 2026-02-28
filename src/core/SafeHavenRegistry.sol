// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {ISafeHavenRegistry} from "../interfaces/ISafeHavenRegistry.sol";
import {DataTypes} from "../libraries/DataTypes.sol";
import {Errors} from "../libraries/Errors.sol";
import {Events} from "../libraries/Events.sol";

/// @title SafeHavenRegistry
/// @notice Governance-controlled registry of approved ERC-4626 safe haven vaults.
/// @dev Inherits AccessControl for role-based access and Pausable for emergency stop.
///      Vault enumeration uses a swap-and-pop pattern for O(1) removal.
///
/// Roles:
///   DEFAULT_ADMIN_ROLE — grant/revoke roles (deployer or timelock)
///   REGISTRY_ADMIN_ROLE — add, remove, update vaults
///   GUARDIAN_ROLE — emergency pause/unpause only
contract SafeHavenRegistry is ISafeHavenRegistry, AccessControl, Pausable {
    // ─────────────────────────────────────────────────────────────────────────
    // Roles
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Role allowed to add/remove/update vault entries.
    bytes32 public constant REGISTRY_ADMIN_ROLE =
        keccak256("REGISTRY_ADMIN_ROLE");

    /// @notice Role allowed to pause/unpause the registry in an emergency.
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    // ─────────────────────────────────────────────────────────────────────────
    // Storage
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev vault address → its metadata
    mapping(address => DataTypes.VaultInfo) private _vaults;

    /// @dev Ordered list of all registered vault addresses (for enumeration).
    address[] private _vaultList;

    /// @dev vault address → index in _vaultList (1-based to distinguish "not found" from index 0).
    mapping(address => uint256) private _vaultIndex;

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    /// @param admin Address that receives DEFAULT_ADMIN_ROLE, REGISTRY_ADMIN_ROLE, and GUARDIAN_ROLE.
    constructor(address admin) {
        if (admin == address(0)) revert Errors.ZeroAddress();

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(REGISTRY_ADMIN_ROLE, admin);
        _grantRole(GUARDIAN_ROLE, admin);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Mutative — Admin
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc ISafeHavenRegistry
    function addVault(
        address vault,
        uint8 riskScore,
        uint64 lastAuditAt
    ) external override onlyRole(REGISTRY_ADMIN_ROLE) whenNotPaused {
        if (vault == address(0)) revert Errors.ZeroAddress();
        if (_vaultIndex[vault] != 0)
            revert Errors.VaultAlreadyRegistered(vault);

        // Verify ERC-4626 compliance — call asset() and expect it to succeed.
        address underlyingAsset = _getVaultAsset(vault);

        // Store metadata
        DataTypes.VaultInfo storage info = _vaults[vault];
        info.vaultAddress = vault;
        info.asset = underlyingAsset;
        info.isActive = true;
        info.addedAt = uint64(block.timestamp);
        info.lastAuditAt = lastAuditAt;
        info.riskScore = riskScore;

        // Add to enumeration list (1-based index)
        _vaultList.push(vault);
        _vaultIndex[vault] = _vaultList.length; // 1-based

        emit Events.VaultAdded(vault, underlyingAsset);
    }

    /// @inheritdoc ISafeHavenRegistry
    function removeVault(
        address vault
    ) external override onlyRole(REGISTRY_ADMIN_ROLE) whenNotPaused {
        if (_vaultIndex[vault] == 0) revert Errors.VaultNotApproved(vault);

        // Swap-and-pop: O(1) removal from the list
        uint256 idxOneBased = _vaultIndex[vault];
        uint256 idxZeroBased = idxOneBased - 1;
        uint256 lastIdx = _vaultList.length - 1;

        if (idxZeroBased != lastIdx) {
            // Move the last element into the removed slot
            address lastVault = _vaultList[lastIdx];
            _vaultList[idxZeroBased] = lastVault;
            _vaultIndex[lastVault] = idxOneBased; // update its index
        }

        _vaultList.pop();
        delete _vaultIndex[vault];
        delete _vaults[vault];

        emit Events.VaultRemoved(vault);
    }

    /// @inheritdoc ISafeHavenRegistry
    function updateVault(
        address vault,
        uint8 riskScore,
        uint64 lastAuditAt,
        bool isActive
    ) external override onlyRole(REGISTRY_ADMIN_ROLE) whenNotPaused {
        if (_vaultIndex[vault] == 0) revert Errors.VaultNotApproved(vault);

        DataTypes.VaultInfo storage info = _vaults[vault];
        info.riskScore = riskScore;
        info.lastAuditAt = lastAuditAt;
        info.isActive = isActive;

        emit Events.VaultUpdated(vault);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Mutative — Guardian
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Pause all mutative registry operations. Guardian only.
    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
    }

    /// @notice Unpause the registry. Guardian only.
    function unpause() external onlyRole(GUARDIAN_ROLE) {
        _unpause();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc ISafeHavenRegistry
    function getVault(
        address vault
    ) external view override returns (DataTypes.VaultInfo memory) {
        return _vaults[vault];
    }

    /// @inheritdoc ISafeHavenRegistry
    function isApprovedVault(
        address vault
    ) external view override returns (bool) {
        return _vaults[vault].isActive;
    }

    /// @inheritdoc ISafeHavenRegistry
    function getAllVaults() external view override returns (address[] memory) {
        return _vaultList;
    }

    /// @inheritdoc ISafeHavenRegistry
    function getActiveVaults()
        external
        view
        override
        returns (address[] memory vaults)
    {
        uint256 total = _vaultList.length;
        uint256 activeCount = 0;

        // First pass: count active vaults
        for (uint256 i = 0; i < total; ++i) {
            if (_vaults[_vaultList[i]].isActive) ++activeCount;
        }

        // Second pass: populate result array
        vaults = new address[](activeCount);
        uint256 j = 0;
        for (uint256 i = 0; i < total; ++i) {
            if (_vaults[_vaultList[i]].isActive) {
                vaults[j++] = _vaultList[i];
            }
        }
    }

    /// @inheritdoc ISafeHavenRegistry
    function vaultCount() external view override returns (uint256) {
        return _vaultList.length;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Attempts to call `asset()` on a vault to verify ERC-4626 compliance.
    ///      Reverts with NotERC4626Vault if the call fails or returns zero address.
    function _getVaultAsset(
        address vault
    ) internal view returns (address asset) {
        // Use a low-level staticcall so we can catch reverts gracefully.
        (bool success, bytes memory data) = vault.staticcall(
            abi.encodeWithSelector(IERC4626.asset.selector)
        );

        if (!success || data.length < 32) revert Errors.NotERC4626Vault(vault);

        asset = abi.decode(data, (address));
        if (asset == address(0)) revert Errors.NotERC4626Vault(vault);
    }
}
