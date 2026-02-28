// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

import {IRiskOracle} from "../interfaces/IRiskOracle.sol";
import {DataTypes} from "../libraries/DataTypes.sol";
import {Errors} from "../libraries/Errors.sol";
import {Events} from "../libraries/Events.sol";

// Chainlink interface — sourced from chainlink-brownie-contracts
interface AggregatorV3Interface {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        );
}

/// @title RiskOracle
/// @notice Multi-source threat intelligence aggregation layer for Aegis Sentinel.
///
/// @dev Workflow:
///   1. Authorized oracles (ORACLE_ROLE) call `submitSignal()` when they detect a threat.
///   2. Each signal increments the confirmation count for that protocol.
///   3. When `confirmations >= REQUIRED_CONFIRMATIONS`, `SignalConfirmed` is emitted.
///   4. The main Sentinel contract calls `evaluateRisk()` inside `checkUpkeep` to decide
///      whether a position needs emergency migration.
///   5. A circuit breaker auto-activates if too many CRITICAL signals arrive in a short
///      window (flood protection against oracle manipulation).
///
/// Roles:
///   DEFAULT_ADMIN_ROLE — add/remove oracles, reset circuit breaker
///   ORACLE_ROLE        — submit security signals
///   GUARDIAN_ROLE      — reset circuit breaker in emergencies
contract RiskOracle is IRiskOracle, AccessControl {
    // ─────────────────────────────────────────────────────────────────────────
    // Roles
    // ─────────────────────────────────────────────────────────────────────────

    bytes32 public constant ORACLE_ROLE = keccak256("ORACLE_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    // ─────────────────────────────────────────────────────────────────────────
    // Immutable Config
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Minimum oracle confirmations required for a signal to be actionable.
    uint8 public immutable REQUIRED_CONFIRMATIONS;

    /// @notice Seconds a signal remains valid before expiring.
    uint256 public immutable SIGNAL_TTL;

    /// @notice Number of CRITICAL signals within WINDOW_DURATION before circuit breaker fires.
    uint256 public immutable CIRCUIT_BREAKER_THRESHOLD;

    /// @notice Rolling window duration for circuit breaker flood detection.
    uint256 public constant WINDOW_DURATION = 10 minutes;

    // ─────────────────────────────────────────────────────────────────────────
    // Storage — Signals
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev protocolId → latest aggregated SecuritySignal
    mapping(bytes32 => DataTypes.SecuritySignal) private _signals;

    /// @dev protocolId → oracle address → whether this oracle already submitted
    mapping(bytes32 => mapping(address => bool)) private _hasSubmitted;

    // ─────────────────────────────────────────────────────────────────────────
    // Storage — Oracle Registry
    // ─────────────────────────────────────────────────────────────────────────

    address[] private _oracleList;
    mapping(address => bool) private _isOracle;

    // ─────────────────────────────────────────────────────────────────────────
    // Storage — Circuit Breaker
    // ─────────────────────────────────────────────────────────────────────────

    bool private _circuitBreakerActive;

    /// @dev Rolling window state for flood detection
    uint256 private _criticalSignalCount;
    uint256 private _windowStart;

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    /// @param admin_                   Address granted all initial roles.
    /// @param requiredConfirmations_   Minimum oracles needed to confirm a signal.
    /// @param signalTtl_               Seconds until a signal expires.
    /// @param circuitBreakerThreshold_ CRITICAL signals in 10 min before CB fires.
    constructor(
        address admin_,
        uint8 requiredConfirmations_,
        uint256 signalTtl_,
        uint256 circuitBreakerThreshold_
    ) {
        if (admin_ == address(0)) revert Errors.ZeroAddress();
        if (requiredConfirmations_ == 0) revert Errors.InvalidThreshold(0);

        REQUIRED_CONFIRMATIONS = requiredConfirmations_;
        SIGNAL_TTL = signalTtl_;
        CIRCUIT_BREAKER_THRESHOLD = circuitBreakerThreshold_;

        _grantRole(DEFAULT_ADMIN_ROLE, admin_);
        _grantRole(GUARDIAN_ROLE, admin_);

        _windowStart = block.timestamp;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Oracle Management
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function addOracle(
        address oracle
    ) external override onlyRole(DEFAULT_ADMIN_ROLE) {
        if (oracle == address(0)) revert Errors.ZeroAddress();
        if (_isOracle[oracle]) return; // idempotent

        _isOracle[oracle] = true;
        _oracleList.push(oracle);
        _grantRole(ORACLE_ROLE, oracle);

        emit Events.OracleAdded(oracle);
    }

    /// @inheritdoc IRiskOracle
    function removeOracle(
        address oracle
    ) external override onlyRole(DEFAULT_ADMIN_ROLE) {
        if (!_isOracle[oracle]) revert Errors.UnauthorizedOracle(oracle);

        _isOracle[oracle] = false;

        // Swap-and-pop removal
        uint256 len = _oracleList.length;
        for (uint256 i = 0; i < len; ++i) {
            if (_oracleList[i] == oracle) {
                _oracleList[i] = _oracleList[len - 1];
                _oracleList.pop();
                break;
            }
        }

        _revokeRole(ORACLE_ROLE, oracle);

        emit Events.OracleRemoved(oracle);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Signal Submission
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function submitSignal(
        bytes32 protocolId,
        DataTypes.ThreatLevel threatLevel
    ) external override {
        // 1. Only registered oracles
        if (!_isOracle[msg.sender])
            revert Errors.UnauthorizedOracle(msg.sender);

        // 2. Block submissions while circuit breaker is active
        if (_circuitBreakerActive) revert Errors.CircuitBreakerActive();

        // 3. Prevent double-voting from the same oracle per protocol
        if (_hasSubmitted[protocolId][msg.sender])
            revert Errors.InsufficientConfirmations(0, 0);
        _hasSubmitted[protocolId][msg.sender] = true;

        // 4. Load existing signal (empty struct if first submission)
        DataTypes.SecuritySignal storage signal = _signals[protocolId];

        // 5. Elevate threat level if incoming is higher
        if (uint8(threatLevel) > uint8(signal.threatLevel)) {
            signal.threatLevel = threatLevel;
        }

        // 6. Increment confirmations and update metadata
        signal.protocolId = protocolId;
        signal.confirmations += 1;
        signal.timestamp = uint64(block.timestamp);
        signal.source = msg.sender;

        emit Events.SecuritySignalReceived(
            protocolId,
            signal.threatLevel,
            msg.sender,
            signal.confirmations
        );

        // 7. Check if consensus is reached
        if (signal.confirmations >= REQUIRED_CONFIRMATIONS) {
            emit Events.SignalConfirmed(
                protocolId,
                signal.threatLevel,
                signal.confirmations
            );
        }

        // 8. Circuit breaker flood detection for CRITICAL signals
        if (threatLevel == DataTypes.ThreatLevel.CRITICAL) {
            _updateCircuitBreakerWindow();
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Circuit Breaker
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function resetCircuitBreaker() external override {
        if (
            !hasRole(DEFAULT_ADMIN_ROLE, msg.sender) &&
            !hasRole(GUARDIAN_ROLE, msg.sender)
        ) {
            revert Errors.Unauthorized(msg.sender, GUARDIAN_ROLE);
        }

        _circuitBreakerActive = false;
        _criticalSignalCount = 0;
        _windowStart = block.timestamp;

        emit Events.CircuitBreakerReset();
    }

    /// @dev Internal: maintains the rolling window counter and activates circuit breaker on flood.
    function _updateCircuitBreakerWindow() internal {
        // Reset window if it has expired
        if (block.timestamp > _windowStart + WINDOW_DURATION) {
            _criticalSignalCount = 0;
            _windowStart = block.timestamp;
        }

        _criticalSignalCount += 1;

        if (_criticalSignalCount >= CIRCUIT_BREAKER_THRESHOLD) {
            _circuitBreakerActive = true;
            emit Events.CircuitBreakerTriggered(
                "Flood of CRITICAL signals detected"
            );
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Risk Evaluation
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function evaluateRisk(
        bytes32 protocolId,
        DataTypes.ThreatLevel minThreat,
        uint8 minConfirms
    )
        external
        view
        override
        returns (bool shouldMigrate, DataTypes.SecuritySignal memory signal)
    {
        // Circuit breaker blocks migrations
        if (_circuitBreakerActive) {
            return (false, signal);
        }

        signal = _signals[protocolId];

        // No signal recorded
        if (signal.timestamp == 0) {
            return (false, signal);
        }

        // Signal has expired
        if (block.timestamp > signal.timestamp + SIGNAL_TTL) {
            return (false, signal);
        }

        // Check threat level and confirmation thresholds
        shouldMigrate =
            uint8(signal.threatLevel) >= uint8(minThreat) &&
            signal.confirmations >= minConfirms;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Price Feed
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function getPriceWithStalenessCheck(
        address feed,
        uint256 maxAge
    ) external view override returns (uint256 price) {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(feed);

        (, int256 answer, , uint256 updatedAt, ) = priceFeed.latestRoundData();

        // Validate freshness
        if (block.timestamp - updatedAt > maxAge) {
            revert Errors.OracleStale(feed, updatedAt, maxAge);
        }

        // Validate non-negative answer
        if (answer <= 0) {
            revert Errors.OracleStale(feed, updatedAt, maxAge);
        }

        // Normalize to 18 decimals
        uint8 feedDecimals = priceFeed.decimals();
        if (feedDecimals <= 18) {
            // forge-lint: disable-next-line(unsafe-typecast) — answer > 0 validated above
            price = uint256(answer) * (10 ** (18 - feedDecimals));
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) — answer > 0 validated above
            price = uint256(answer) / (10 ** (feedDecimals - 18));
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // View Functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IRiskOracle
    function getSignal(
        bytes32 protocolId
    ) external view override returns (DataTypes.SecuritySignal memory) {
        return _signals[protocolId];
    }

    /// @inheritdoc IRiskOracle
    function isCircuitBreakerActive() external view override returns (bool) {
        return _circuitBreakerActive;
    }

    /// @inheritdoc IRiskOracle
    function isOracle(address oracle) external view override returns (bool) {
        return _isOracle[oracle];
    }

    /// @inheritdoc IRiskOracle
    function getOracles() external view override returns (address[] memory) {
        return _oracleList;
    }
}
