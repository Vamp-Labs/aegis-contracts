// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title Errors
/// @notice Custom errors for the Aegis Sentinel protocol.
/// @dev Custom errors are more gas-efficient than require() with string messages.
library Errors {
    // ─────────────────────────────────────────────────────────────────────────
    // Access & Authorization
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Caller does not have the required role.
    error Unauthorized(address caller, bytes32 requiredRole);

    /// @notice The provided address is the zero address.
    error ZeroAddress();

    /// @notice The provided amount is zero.
    error ZeroAmount();

    // ─────────────────────────────────────────────────────────────────────────
    // Position Management
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The position does not exist.
    error PositionNotFound(bytes32 positionId);

    /// @notice The position is not active and cannot be operated on.
    error PositionNotActive(bytes32 positionId);

    /// @notice The position is already registered.
    error PositionAlreadyExists(bytes32 positionId);

    /// @notice Caller is not the owner of the specified position.
    error NotPositionOwner(bytes32 positionId, address caller);

    // ─────────────────────────────────────────────────────────────────────────
    // Vault & Registry
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The vault address is not registered as an approved safe haven.
    error VaultNotApproved(address vault);

    /// @notice The vault is already registered in the registry.
    error VaultAlreadyRegistered(address vault);

    /// @notice The vault does not implement ERC-4626.
    error NotERC4626Vault(address vault);

    // ─────────────────────────────────────────────────────────────────────────
    // Risk Thresholds & Configuration
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The provided risk threshold value is invalid (e.g., out of range).
    error InvalidThreshold(uint256 threshold);

    /// @notice An unsupported TriggerType value was provided.
    error UnsupportedTriggerType(uint8 triggerType);

    // ─────────────────────────────────────────────────────────────────────────
    // Migration Engine
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The migration transaction failed at the execution step.
    error MigrationFailed(bytes32 positionId, string reason);

    /// @notice Actual output from the swap was below minAmountOut.
    error SlippageExceeded(uint256 amountOut, uint256 minAmountOut);

    /// @notice Source and destination vaults share the same address.
    error SameVault(address vault);

    // ─────────────────────────────────────────────────────────────────────────
    // Oracle & Signals
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The oracle feed data is older than the allowed staleness window.
    error OracleStale(address feed, uint256 updatedAt, uint256 maxAge);

    /// @notice Not enough independent oracles confirmed the signal.
    error InsufficientConfirmations(uint8 actual, uint8 required);

    /// @notice Signal source is not a registered authorized oracle.
    error UnauthorizedOracle(address source);

    // ─────────────────────────────────────────────────────────────────────────
    // Circuit Breaker
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The circuit breaker is currently active — migrations are paused.
    error CircuitBreakerActive();

    /// @notice The circuit breaker cannot be deactivated while conditions persist.
    error CircuitBreakerConditionPersists();
}
