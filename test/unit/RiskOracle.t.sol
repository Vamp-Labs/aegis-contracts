// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

import {RiskOracle} from "../../src/core/RiskOracle.sol";
import {MockPriceFeed} from "../../src/mocks/MockPriceFeed.sol";
import {DataTypes} from "../../src/libraries/DataTypes.sol";
import {Errors} from "../../src/libraries/Errors.sol";
import {Events} from "../../src/libraries/Events.sol";
import {
    IAccessControl
} from "@openzeppelin/contracts/access/IAccessControl.sol";

/// @title RiskOracleTest
/// @notice Comprehensive unit tests for RiskOracle.sol (22 test cases).
contract RiskOracleTest is Test {
    // ─────────────────────────────────────────────────────────────────────────
    // State
    // ─────────────────────────────────────────────────────────────────────────

    RiskOracle internal oracle;
    MockPriceFeed internal priceFeed;

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal oracle1 = makeAddr("oracle1");
    address internal oracle2 = makeAddr("oracle2");
    address internal oracle3 = makeAddr("oracle3");
    address internal stranger = makeAddr("stranger");

    bytes32 internal constant ORACLE_ROLE = keccak256("ORACLE_ROLE");
    bytes32 internal constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    // Protocol identifiers
    bytes32 internal constant PROTOCOL_A = keccak256("protocolA");
    bytes32 internal constant PROTOCOL_B = keccak256("protocolB");

    // Config
    uint8 internal constant REQUIRED_CONFIRMS = 2;
    uint256 internal constant SIGNAL_TTL = 1 hours;
    uint256 internal constant CB_THRESHOLD = 5; // 5 CRITICAL signals trigger circuit breaker

    // ─────────────────────────────────────────────────────────────────────────
    // Setup
    // ─────────────────────────────────────────────────────────────────────────

    function setUp() public {
        // Start time at a sensible value to avoid underflow
        vm.warp(1 days);

        oracle = new RiskOracle(
            admin,
            REQUIRED_CONFIRMS,
            SIGNAL_TTL,
            CB_THRESHOLD
        );
        priceFeed = new MockPriceFeed(8, 2000e8); // $2000 with 8 decimals

        // Grant guardian role and register oracles
        vm.startPrank(admin);
        oracle.grantRole(GUARDIAN_ROLE, guardian);
        oracle.addOracle(oracle1);
        oracle.addOracle(oracle2);
        oracle.addOracle(oracle3);
        vm.stopPrank();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Setup / Roles / Config
    // ─────────────────────────────────────────────────────────────────────────

    function test_Deployment_RolesAndConfig() public view {
        assertEq(oracle.REQUIRED_CONFIRMATIONS(), REQUIRED_CONFIRMS);
        assertEq(oracle.SIGNAL_TTL(), SIGNAL_TTL);
        assertEq(oracle.CIRCUIT_BREAKER_THRESHOLD(), CB_THRESHOLD);

        assertTrue(oracle.hasRole(oracle.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(oracle.hasRole(GUARDIAN_ROLE, admin));
        assertTrue(oracle.hasRole(GUARDIAN_ROLE, guardian));
    }

    function test_AddOracle_Success() public {
        address newOracle = makeAddr("newOracle");

        vm.prank(admin);
        vm.expectEmit(true, false, false, false);
        emit Events.OracleAdded(newOracle);
        oracle.addOracle(newOracle);

        assertTrue(oracle.isOracle(newOracle));
        assertTrue(oracle.hasRole(ORACLE_ROLE, newOracle));

        address[] memory list = oracle.getOracles();
        assertEq(list.length, 4);
    }

    function test_AddOracle_RevertsNotAdmin() public {
        address notAdmin = makeAddr("notAdmin");
        vm.prank(notAdmin);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                notAdmin,
                bytes32(0) // DEFAULT_ADMIN_ROLE = bytes32(0)
            )
        );
        oracle.addOracle(makeAddr("x"));
    }

    function test_RemoveOracle_Success() public {
        vm.startPrank(admin);
        vm.expectEmit(true, false, false, false);
        emit Events.OracleRemoved(oracle1);
        oracle.removeOracle(oracle1);
        vm.stopPrank();

        assertFalse(oracle.isOracle(oracle1));
        assertFalse(oracle.hasRole(ORACLE_ROLE, oracle1));
        assertEq(oracle.getOracles().length, 2);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Submit Signal
    // ─────────────────────────────────────────────────────────────────────────

    function test_SubmitSignal_FirstConfirmation() public {
        vm.prank(oracle1);
        vm.expectEmit(true, false, true, true);
        emit Events.SecuritySignalReceived(
            PROTOCOL_A,
            DataTypes.ThreatLevel.HIGH,
            oracle1,
            1
        );
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        DataTypes.SecuritySignal memory sig = oracle.getSignal(PROTOCOL_A);
        assertEq(sig.confirmations, 1);
        assertEq(uint8(sig.threatLevel), uint8(DataTypes.ThreatLevel.HIGH));
        assertEq(sig.source, oracle1);
    }

    function test_SubmitSignal_ReachesConsensus() public {
        vm.prank(oracle1);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        // Second oracle reaches consensus threshold → SignalConfirmed should emit
        vm.prank(oracle2);
        vm.expectEmit(true, false, false, true);
        emit Events.SignalConfirmed(PROTOCOL_A, DataTypes.ThreatLevel.HIGH, 2);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        assertEq(oracle.getSignal(PROTOCOL_A).confirmations, 2);
    }

    function test_SubmitSignal_ElevatesThreatLevel() public {
        // oracle1 submits HIGH
        vm.prank(oracle1);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        // oracle2 submits CRITICAL → level should elevate
        vm.prank(oracle2);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.CRITICAL);

        DataTypes.SecuritySignal memory sig = oracle.getSignal(PROTOCOL_A);
        assertEq(uint8(sig.threatLevel), uint8(DataTypes.ThreatLevel.CRITICAL));
        assertEq(sig.confirmations, 2);
    }

    function test_SubmitSignal_DoesNotLowerThreatLevel() public {
        // oracle1 submits CRITICAL first
        vm.prank(oracle1);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.CRITICAL);

        // oracle2 submits LOW — should not downgrade
        vm.prank(oracle2);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.LOW);

        assertEq(
            uint8(oracle.getSignal(PROTOCOL_A).threatLevel),
            uint8(DataTypes.ThreatLevel.CRITICAL)
        );
    }

    function test_SubmitSignal_RevertsDoubleVote() public {
        vm.startPrank(oracle1);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        // Same oracle tries to submit again for same protocol
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.InsufficientConfirmations.selector,
                0,
                0
            )
        );
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);
        vm.stopPrank();
    }

    function test_SubmitSignal_RevertsUnauthorizedOracle() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.UnauthorizedOracle.selector, stranger)
        );
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);
    }

    function test_SubmitSignal_RevertsWhenCircuitBreakerActive() public {
        // Flood the oracle with CRITICAL signals to activate circuit breaker
        _floodCircuitBreaker();

        assertTrue(oracle.isCircuitBreakerActive());

        // Now submission should fail
        vm.prank(oracle1);
        vm.expectRevert(Errors.CircuitBreakerActive.selector);
        oracle.submitSignal(PROTOCOL_B, DataTypes.ThreatLevel.MEDIUM);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Evaluate Risk
    // ─────────────────────────────────────────────────────────────────────────

    function test_EvaluateRisk_ReturnsTrueWhenConfirmed() public {
        _submitFromTwo(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        (bool shouldMigrate, DataTypes.SecuritySignal memory sig) = oracle
            .evaluateRisk(
                PROTOCOL_A,
                DataTypes.ThreatLevel.HIGH,
                REQUIRED_CONFIRMS
            );

        assertTrue(shouldMigrate);
        assertEq(sig.confirmations, 2);
    }

    function test_EvaluateRisk_ReturnsFalseBeforeConsensus() public {
        // Only 1 confirmation, need 2
        vm.prank(oracle1);
        oracle.submitSignal(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        (bool shouldMigrate, ) = oracle.evaluateRisk(
            PROTOCOL_A,
            DataTypes.ThreatLevel.HIGH,
            REQUIRED_CONFIRMS
        );
        assertFalse(shouldMigrate);
    }

    function test_EvaluateRisk_ReturnsFalseWhenSignalExpired() public {
        _submitFromTwo(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);

        // Warp past TTL
        vm.warp(block.timestamp + SIGNAL_TTL + 1);

        (bool shouldMigrate, ) = oracle.evaluateRisk(
            PROTOCOL_A,
            DataTypes.ThreatLevel.HIGH,
            REQUIRED_CONFIRMS
        );
        assertFalse(shouldMigrate);
    }

    function test_EvaluateRisk_ReturnsFalseWhenCircuitBreakerActive() public {
        _submitFromTwo(PROTOCOL_A, DataTypes.ThreatLevel.HIGH);
        _floodCircuitBreaker();

        (bool shouldMigrate, ) = oracle.evaluateRisk(
            PROTOCOL_A,
            DataTypes.ThreatLevel.HIGH,
            REQUIRED_CONFIRMS
        );
        assertFalse(shouldMigrate);
    }

    function test_EvaluateRisk_ReturnsFalseForUnknownProtocol() public view {
        bytes32 unknown = keccak256("unknownProtocol");
        (bool shouldMigrate, ) = oracle.evaluateRisk(
            unknown,
            DataTypes.ThreatLevel.LOW,
            1
        );
        assertFalse(shouldMigrate);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. Circuit Breaker
    // ─────────────────────────────────────────────────────────────────────────

    function test_CircuitBreaker_ActivatesOnFlood() public {
        assertFalse(oracle.isCircuitBreakerActive());
        _floodCircuitBreaker();
        assertTrue(oracle.isCircuitBreakerActive());
    }

    function test_CircuitBreaker_ResetByAdmin() public {
        _floodCircuitBreaker();
        assertTrue(oracle.isCircuitBreakerActive());

        vm.prank(admin);
        vm.expectEmit(false, false, false, false);
        emit Events.CircuitBreakerReset();
        oracle.resetCircuitBreaker();

        assertFalse(oracle.isCircuitBreakerActive());
    }

    function test_CircuitBreaker_ResetByGuardian() public {
        _floodCircuitBreaker();

        vm.prank(guardian);
        oracle.resetCircuitBreaker();

        assertFalse(oracle.isCircuitBreakerActive());
    }

    function test_CircuitBreaker_RevertsResetByStranger() public {
        _floodCircuitBreaker();

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Unauthorized.selector,
                stranger,
                GUARDIAN_ROLE
            )
        );
        oracle.resetCircuitBreaker();
    }

    function test_CircuitBreaker_WindowResets() public {
        // Submit 4 CRITICAL signals (below threshold of 5) across multiple protocols
        vm.prank(oracle1);
        oracle.submitSignal(keccak256("p1"), DataTypes.ThreatLevel.CRITICAL);
        vm.stopPrank();

        vm.prank(oracle2);
        oracle.submitSignal(keccak256("p2"), DataTypes.ThreatLevel.CRITICAL);
        vm.stopPrank();

        vm.prank(oracle3);
        oracle.submitSignal(keccak256("p3"), DataTypes.ThreatLevel.CRITICAL);

        // Not yet triggered (count = 3 < 5)
        assertFalse(oracle.isCircuitBreakerActive());

        // Warp past the window duration — counter resets
        vm.warp(block.timestamp + oracle.WINDOW_DURATION() + 1);

        // Now submit 3 more from fresh oracle identities
        address o4 = makeAddr("oracle4");
        address o5 = makeAddr("oracle5");
        vm.startPrank(admin);
        oracle.addOracle(o4);
        oracle.addOracle(o5);
        vm.stopPrank();

        vm.prank(o4);
        oracle.submitSignal(keccak256("p4"), DataTypes.ThreatLevel.CRITICAL);

        vm.prank(o5);
        oracle.submitSignal(keccak256("p5"), DataTypes.ThreatLevel.CRITICAL);

        // Still no CB — window reset, only 2 signals in new window
        assertFalse(oracle.isCircuitBreakerActive());
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. Price Feed
    // ─────────────────────────────────────────────────────────────────────────

    function test_GetPrice_Success() public view {
        // $2000 with 8 decimals → should be normalized to 2000e18
        uint256 price = oracle.getPriceWithStalenessCheck(
            address(priceFeed),
            1 hours
        );
        assertEq(price, 2000e18);
    }

    function test_GetPrice_RevertsOnStaleFeed() public {
        // Set updatedAt to 2 hours ago — beyond 1 hour maxAge
        priceFeed.setUpdatedAt(block.timestamp - 2 hours);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.OracleStale.selector,
                address(priceFeed),
                block.timestamp - 2 hours,
                1 hours
            )
        );
        oracle.getPriceWithStalenessCheck(address(priceFeed), 1 hours);
    }

    function test_GetPrice_RevertsOnInvalidAnswer() public {
        priceFeed.setInvalidAnswer();

        vm.expectRevert();
        oracle.getPriceWithStalenessCheck(address(priceFeed), 1 hours);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Submit a signal from two oracles (achieves consensus).
    function _submitFromTwo(
        bytes32 protocolId,
        DataTypes.ThreatLevel level
    ) internal {
        vm.prank(oracle1);
        oracle.submitSignal(protocolId, level);
        vm.prank(oracle2);
        oracle.submitSignal(protocolId, level);
    }

    /// @dev Flood the circuit breaker by submitting CB_THRESHOLD CRITICAL signals.
    ///      Uses different protocols to avoid double-vote revert.
    function _floodCircuitBreaker() internal {
        // We need CB_THRESHOLD = 5 CRITICAL subs; use different protocols + oracles
        address[3] memory oracles = [oracle1, oracle2, oracle3];

        for (uint256 i = 0; i < CB_THRESHOLD; ++i) {
            bytes32 pid = keccak256(abi.encodePacked("flood", i));
            vm.prank(oracles[i % 3]);
            oracle.submitSignal(pid, DataTypes.ThreatLevel.CRITICAL);
        }
    }
}
