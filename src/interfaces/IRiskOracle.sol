// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DataTypes} from "../libraries/DataTypes.sol";

/// @title IRiskOracle
/// @notice Interface for the multi-source risk oracle aggregation contract.
interface IRiskOracle {
    // ─────────────────────────────────────────────────────────────────────────
    // Mutative Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Submit a security signal from an authorized oracle source.
    /// @dev Requires the caller to be a registered oracle. Signals are counted toward consensus.
    /// @param protocolId  Identifier or address (as bytes32) of the flagged protocol.
    /// @param threatLevel Severity of the threat signal.
    function submitSignal(
        bytes32 protocolId,
        DataTypes.ThreatLevel threatLevel
    ) external;

    /// @notice Register a new oracle address as an authorized signal source.
    /// @param oracle Address to register.
    function addOracle(address oracle) external;

    /// @notice Remove a previously registered oracle.
    /// @param oracle Address to remove.
    function removeOracle(address oracle) external;

    /// @notice Reset the circuit breaker (admin/guardian only).
    function resetCircuitBreaker() external;

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Evaluate whether the current risk state for a protocol warrants migration.
    /// @param protocolId   Identifier of the protocol/vault to evaluate.
    /// @param minThreat    Minimum threat level the caller considers actionable.
    /// @param minConfirms  Minimum number of oracle confirmations required.
    /// @return shouldMigrate True if conditions are met for emergency migration.
    /// @return signal        The current SecuritySignal struct for the protocol.
    function evaluateRisk(
        bytes32 protocolId,
        DataTypes.ThreatLevel minThreat,
        uint8 minConfirms
    )
        external
        view
        returns (bool shouldMigrate, DataTypes.SecuritySignal memory signal);

    /// @notice Retrieve the latest security signal for a given protocol.
    /// @param protocolId Identifier of the protocol.
    /// @return signal The most recent SecuritySignal, or an empty struct if none exists.
    function getSignal(
        bytes32 protocolId
    ) external view returns (DataTypes.SecuritySignal memory signal);

    /// @notice Check if the circuit breaker is currently active (halts migrations).
    /// @return active True if circuit breaker is engaged.
    function isCircuitBreakerActive() external view returns (bool active);

    /// @notice Check if an address is a registered oracle.
    /// @param oracle Address to check.
    /// @return True if registered.
    function isOracle(address oracle) external view returns (bool);

    /// @notice Returns all registered oracle addresses.
    function getOracles() external view returns (address[] memory);

    /// @notice Fetch a Chainlink price feed value with staleness validation.
    /// @param feed    Address of the AggregatorV3Interface price feed.
    /// @param maxAge  Maximum acceptable age of the price data in seconds.
    /// @return price  The latest price (18 decimals).
    function getPriceWithStalenessCheck(
        address feed,
        uint256 maxAge
    ) external view returns (uint256 price);
}
