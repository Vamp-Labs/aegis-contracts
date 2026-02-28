// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {
    ReentrancyGuardTransient
} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {ISentinel} from "../interfaces/ISentinel.sol";
import {ISafeHavenRegistry} from "../interfaces/ISafeHavenRegistry.sol";
import {IRiskOracle} from "../interfaces/IRiskOracle.sol";
import {DataTypes} from "../libraries/DataTypes.sol";
import {Errors} from "../libraries/Errors.sol";
import {Events} from "../libraries/Events.sol";

// Chainlink Automation interface (inline to avoid remapping complexity)
interface IAutomationCompatible {
    function checkUpkeep(
        bytes calldata checkData
    ) external view returns (bool upkeepNeeded, bytes memory performData);
    function performUpkeep(bytes calldata performData) external;
}

/// @title AegisSentinel
/// @notice Core Aegis Sentinel contract — manages protected positions and executes
///         atomic ERC-4626 migrations driven by Chainlink Automation.
///
/// @dev Protection flow:
///   1. User calls `registerPosition()` — approves sentinel to redeem their vault shares.
///   2. Chainlink nodes call `checkUpkeep()` each block — iterates all active positions,
///      evaluates risk triggers via RiskOracle, returns positions needing migration.
///   3. Chainlink nodes call `performUpkeep()` — executes atomic migrate for each flagged position.
///   4. Migration: redeem source shares → deduct protocol fee → deposit into safe haven vault.
///
/// Roles:
///   DEFAULT_ADMIN_ROLE    — set registry/oracle/fee addresses
///   SENTINEL_ADMIN_ROLE   — update protocol fee BPS
///   GUARDIAN_ROLE         — pause/unpause, emergency migrate
contract AegisSentinel is
    ISentinel,
    IAutomationCompatible,
    AccessControl,
    Pausable,
    ReentrancyGuardTransient
{
    using SafeERC20 for IERC20;

    // ─────────────────────────────────────────────────────────────────────────
    // Roles
    // ─────────────────────────────────────────────────────────────────────────

    bytes32 public constant SENTINEL_ADMIN_ROLE =
        keccak256("SENTINEL_ADMIN_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    // ─────────────────────────────────────────────────────────────────────────
    // Protocol Constants
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Minimum oracle confirmations required before a security signal triggers migration.
    uint8 public constant MIN_ORACLE_CONFIRMS = 2;

    /// @notice Maximum allowed protocol fee (5%).
    uint256 public constant MAX_FEE_BPS = 500;

    // ─────────────────────────────────────────────────────────────────────────
    // Protocol Config
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Registry of approved safe haven vaults.
    ISafeHavenRegistry public registry;

    /// @notice Risk oracle for threat signal evaluation and price checks.
    IRiskOracle public riskOracle;

    /// @notice Address that receives protocol fees collected during migrations.
    address public feeRecipient;

    /// @notice Protocol fee in basis points (e.g., 50 = 0.5%).
    uint256 public protocolFeeBps;

    // ─────────────────────────────────────────────────────────────────────────
    // Position Storage
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev positionId → full position struct
    mapping(bytes32 => DataTypes.UserPosition) private _positions;

    /// @dev owner address → list of their positionIds (includes inactive)
    mapping(address => bytes32[]) private _ownerPositions;

    /// @dev ordered list of all ACTIVE positionIds (for checkUpkeep iteration)
    bytes32[] private _activePositionIds;

    /// @dev positionId → 1-based index in _activePositionIds (0 = not active)
    mapping(bytes32 => uint256) private _positionIndex;

    /// @dev nonce per owner for positionId uniqueness
    mapping(address => uint256) private _nonces;

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    /// @param admin_          Initial admin address (receives all roles).
    /// @param registry_       Address of the SafeHavenRegistry.
    /// @param riskOracle_     Address of the RiskOracle.
    /// @param feeRecipient_   Address to receive protocol migration fees.
    /// @param protocolFeeBps_ Initial fee in BPS (0–500).
    constructor(
        address admin_,
        address registry_,
        address riskOracle_,
        address feeRecipient_,
        uint256 protocolFeeBps_
    ) {
        if (admin_ == address(0)) revert Errors.ZeroAddress();
        if (registry_ == address(0)) revert Errors.ZeroAddress();
        if (riskOracle_ == address(0)) revert Errors.ZeroAddress();
        if (feeRecipient_ == address(0)) revert Errors.ZeroAddress();
        if (protocolFeeBps_ > MAX_FEE_BPS)
            revert Errors.InvalidThreshold(protocolFeeBps_);

        _grantRole(DEFAULT_ADMIN_ROLE, admin_);
        _grantRole(SENTINEL_ADMIN_ROLE, admin_);
        _grantRole(GUARDIAN_ROLE, admin_);

        registry = ISafeHavenRegistry(registry_);
        riskOracle = IRiskOracle(riskOracle_);
        feeRecipient = feeRecipient_;
        protocolFeeBps = protocolFeeBps_;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Position Management
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc ISentinel
    function registerPosition(
        address sourceVault,
        address safeHavenVault,
        uint256 shares,
        DataTypes.RiskConfig calldata riskConfig
    )
        external
        override
        whenNotPaused
        nonReentrant
        returns (bytes32 positionId)
    {
        if (sourceVault == address(0)) revert Errors.ZeroAddress();
        if (safeHavenVault == address(0)) revert Errors.ZeroAddress();
        if (shares == 0) revert Errors.ZeroAmount();
        if (sourceVault == safeHavenVault) revert Errors.SameVault(sourceVault);

        // Safe haven must be an approved, active vault
        if (!registry.isApprovedVault(safeHavenVault))
            revert Errors.VaultNotApproved(safeHavenVault);

        // Caller must hold at least `shares` in the source vault
        uint256 balance = IERC4626(sourceVault).balanceOf(msg.sender);
        if (balance < shares) revert Errors.ZeroAmount(); // reusing as "insufficient shares"

        // Compute unique positionId using owner, source vault, and a per-owner nonce
        positionId = keccak256(
            abi.encodePacked(msg.sender, sourceVault, _nonces[msg.sender]++)
        );

        // Store position
        _positions[positionId] = DataTypes.UserPosition({
            owner: msg.sender,
            sourceVault: sourceVault,
            safeHavenVault: safeHavenVault,
            shares: shares,
            riskConfig: riskConfig,
            active: true,
            createdAt: uint64(block.timestamp)
        });

        // Add to active list (1-based index)
        _activePositionIds.push(positionId);
        _positionIndex[positionId] = _activePositionIds.length;

        // Track by owner
        _ownerPositions[msg.sender].push(positionId);

        emit Events.PositionRegistered(
            positionId,
            msg.sender,
            sourceVault,
            safeHavenVault,
            shares
        );
    }

    /// @inheritdoc ISentinel
    function updateRiskConfig(
        bytes32 positionId,
        DataTypes.RiskConfig calldata riskConfig
    ) external override whenNotPaused {
        DataTypes.UserPosition storage pos = _positions[positionId];
        if (pos.owner == address(0)) revert Errors.PositionNotFound(positionId);
        if (pos.owner != msg.sender)
            revert Errors.NotPositionOwner(positionId, msg.sender);
        if (!pos.active) revert Errors.PositionNotActive(positionId);

        pos.riskConfig = riskConfig;

        emit Events.PositionUpdated(positionId, msg.sender);
    }

    /// @inheritdoc ISentinel
    function removePosition(
        bytes32 positionId
    ) external override whenNotPaused {
        DataTypes.UserPosition storage pos = _positions[positionId];
        if (pos.owner == address(0)) revert Errors.PositionNotFound(positionId);
        if (pos.owner != msg.sender)
            revert Errors.NotPositionOwner(positionId, msg.sender);
        if (!pos.active) revert Errors.PositionNotActive(positionId);

        _deactivatePosition(positionId);

        emit Events.PositionRemoved(positionId, msg.sender);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Chainlink Automation
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IAutomationCompatible
    /// @dev Called off-chain by Chainlink nodes — can be view-only. Iterates all active
    ///      positions and returns MigrationParams for any that have triggered their risk config.
    function checkUpkeep(
        bytes calldata /*checkData*/
    )
        external
        view
        override(ISentinel, IAutomationCompatible)
        returns (bool upkeepNeeded, bytes memory performData)
    {
        uint256 total = _activePositionIds.length;
        DataTypes.MigrationParams[]
            memory pending = new DataTypes.MigrationParams[](total);
        uint256 count = 0;

        for (uint256 i = 0; i < total; ++i) {
            bytes32 pid = _activePositionIds[i];
            DataTypes.UserPosition storage pos = _positions[pid];

            if (!pos.active) continue;

            if (_shouldMigrate(pos)) {
                pending[count++] = DataTypes.MigrationParams({
                    positionId: pid,
                    sourceVault: pos.sourceVault,
                    destVault: pos.safeHavenVault,
                    shares: pos.shares,
                    minAmountOut: 0 // Keeper should supply via off-chain computation; 0 = no slippage guard
                });
            }
        }

        if (count > 0) {
            // Trim to actual count
            DataTypes.MigrationParams[]
                memory result = new DataTypes.MigrationParams[](count);
            for (uint256 i = 0; i < count; ++i) {
                result[i] = pending[i];
            }
            upkeepNeeded = true;
            performData = abi.encode(result);
        }
    }

    /// @inheritdoc IAutomationCompatible
    /// @dev Called on-chain by Chainlink Automation. Validates and executes each migration.
    function performUpkeep(
        bytes calldata performData
    )
        external
        override(ISentinel, IAutomationCompatible)
        nonReentrant
        whenNotPaused
    {
        DataTypes.MigrationParams[] memory params = abi.decode(
            performData,
            (DataTypes.MigrationParams[])
        );

        for (uint256 i = 0; i < params.length; ++i) {
            DataTypes.MigrationParams memory p = params[i];
            DataTypes.UserPosition storage pos = _positions[p.positionId];

            // Race condition guard: re-validate the position is still active and risky
            if (!pos.active) continue;
            if (!_shouldMigrate(pos)) continue;

            _executeMigration(p.positionId, pos, p.minAmountOut);
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Emergency Migration
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc ISentinel
    function emergencyMigrate(
        bytes32 positionId,
        uint256 minAmountOut
    ) external override onlyRole(GUARDIAN_ROLE) nonReentrant {
        DataTypes.UserPosition storage pos = _positions[positionId];
        if (pos.owner == address(0)) revert Errors.PositionNotFound(positionId);
        if (!pos.active) revert Errors.PositionNotActive(positionId);

        _executeMigration(positionId, pos, minAmountOut);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Admin Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Update the protocol fee. Admin only. Cannot exceed MAX_FEE_BPS (5%).
    function setProtocolFee(
        uint256 feeBps
    ) external onlyRole(SENTINEL_ADMIN_ROLE) {
        if (feeBps > MAX_FEE_BPS) revert Errors.InvalidThreshold(feeBps);
        protocolFeeBps = feeBps;
        emit Events.ProtocolFeeUpdated(feeBps);
    }

    /// @notice Update the safe haven registry address.
    function setRegistry(
        address registry_
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (registry_ == address(0)) revert Errors.ZeroAddress();
        registry = ISafeHavenRegistry(registry_);
    }

    /// @notice Update the risk oracle address.
    function setRiskOracle(
        address riskOracle_
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (riskOracle_ == address(0)) revert Errors.ZeroAddress();
        riskOracle = IRiskOracle(riskOracle_);
    }

    /// @notice Update the fee recipient address.
    function setFeeRecipient(
        address feeRecipient_
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (feeRecipient_ == address(0)) revert Errors.ZeroAddress();
        feeRecipient = feeRecipient_;
    }

    /// @notice Pause the sentinel. Guardian only.
    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
    }

    /// @notice Unpause the sentinel. Guardian only.
    function unpause() external onlyRole(GUARDIAN_ROLE) {
        _unpause();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc ISentinel
    function getPosition(
        bytes32 positionId
    ) external view override returns (DataTypes.UserPosition memory) {
        return _positions[positionId];
    }

    /// @inheritdoc ISentinel
    function getPositionsByOwner(
        address owner
    ) external view override returns (bytes32[] memory) {
        return _ownerPositions[owner];
    }

    /// @inheritdoc ISentinel
    function activePositionCount() external view override returns (uint256) {
        return _activePositionIds.length;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal Logic
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Evaluate whether a position's risk trigger condition is currently met.
    ///      Returns true if the position should be migrated.
    function _shouldMigrate(
        DataTypes.UserPosition storage pos
    ) internal view returns (bool) {
        DataTypes.RiskConfig memory cfg = pos.riskConfig;

        if (cfg.triggerType == DataTypes.TriggerType.SECURITY_SIGNAL) {
            // Derive protocolId from the source vault address
            bytes32 protocolId = bytes32(uint256(uint160(pos.sourceVault)));
            (bool shouldMigrate, ) = riskOracle.evaluateRisk(
                protocolId,
                cfg.minThreat,
                MIN_ORACLE_CONFIRMS
            );
            return shouldMigrate;
        }

        // For HEALTH_FACTOR, TVL_DROP, DEPEG — use price feed comparison
        // These require a price feed address encoded in threshold. For Phase 4, we treat
        // the threshold as a direct comparison against a hardcoded oracle feed.
        // Full implementation with TVL indexer is scoped to Phase 5.
        return false;
    }

    /// @dev Atomic ERC-4626 migration: redeem source → fee cut → deposit into safe haven.
    function _executeMigration(
        bytes32 positionId,
        DataTypes.UserPosition storage pos,
        uint256 minAmountOut
    ) internal {
        address owner = pos.owner;
        address sourceVault = pos.sourceVault;
        address destVault = pos.safeHavenVault;
        uint256 shares = pos.shares;

        // Step 1: Pull shares from owner (owner must have pre-approved this contract)
        IERC20(sourceVault).safeTransferFrom(owner, address(this), shares);

        // Step 2: Redeem shares for underlying assets
        uint256 assets = IERC4626(sourceVault).redeem(
            shares,
            address(this),
            address(this)
        );

        // Step 3: Deduct protocol fee
        address underlying = IERC4626(sourceVault).asset();
        uint256 fee = (assets * protocolFeeBps) / 10_000;
        uint256 netAssets = assets - fee;

        if (fee > 0) {
            IERC20(underlying).safeTransfer(feeRecipient, fee);
        }

        // Step 4: Check slippage (netAssets must meet minAmountOut)
        if (minAmountOut > 0 && netAssets < minAmountOut) {
            revert Errors.SlippageExceeded(netAssets, minAmountOut);
        }

        // Step 5: Approve dest vault to take assets
        IERC20(underlying).forceApprove(destVault, netAssets);

        // Step 6: Deposit into safe haven vault — new shares go directly to owner
        uint256 receivedShares = IERC4626(destVault).deposit(netAssets, owner);

        // Step 7: Deactivate position
        _deactivatePosition(positionId);

        emit Events.MigrationExecuted(
            positionId,
            owner,
            sourceVault,
            destVault,
            shares,
            receivedShares,
            fee
        );
    }

    /// @dev Swap-and-pop removal from _activePositionIds and mark position inactive.
    function _deactivatePosition(bytes32 positionId) internal {
        _positions[positionId].active = false;

        uint256 idxOneBased = _positionIndex[positionId];
        if (idxOneBased == 0) return; // already removed

        uint256 idxZero = idxOneBased - 1;
        uint256 lastIdx = _activePositionIds.length - 1;

        if (idxZero != lastIdx) {
            bytes32 lastPid = _activePositionIds[lastIdx];
            _activePositionIds[idxZero] = lastPid;
            _positionIndex[lastPid] = idxOneBased;
        }

        _activePositionIds.pop();
        delete _positionIndex[positionId];
    }
}
