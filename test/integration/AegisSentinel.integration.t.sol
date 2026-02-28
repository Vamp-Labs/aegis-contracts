// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test, console2} from "forge-std/Test.sol";

import {AegisSentinel} from "../../src/core/AegisSentinel.sol";
import {SafeHavenRegistry} from "../../src/core/SafeHavenRegistry.sol";
import {RiskOracle} from "../../src/core/RiskOracle.sol";
import {
    MockERC4626Vault,
    MockERC20
} from "../../src/mocks/MockERC4626Vault.sol";
import {DataTypes} from "../../src/libraries/DataTypes.sol";
import {Errors} from "../../src/libraries/Errors.sol";
import {Events} from "../../src/libraries/Events.sol";

/// @title AegisSentinelIntegrationTest
/// @notice End-to-end integration scenarios for the complete Aegis Sentinel protocol.
/// @dev Uses real contract instances (no mocks for core logic) to simulate the full
///      user journey: position registration → oracle signal → automation → migration.
contract AegisSentinelIntegrationTest is Test {
    // ─────────────────────────────────────────────────────────────────────────
    // Protocol Contracts
    // ─────────────────────────────────────────────────────────────────────────

    AegisSentinel internal sentinel;
    SafeHavenRegistry internal registry;
    RiskOracle internal oracle;

    // ─────────────────────────────────────────────────────────────────────────
    // Mocks
    // ─────────────────────────────────────────────────────────────────────────

    MockERC20 internal usdc;
    MockERC4626Vault internal sourceVault;
    MockERC4626Vault internal safeHavenVault;

    // ─────────────────────────────────────────────────────────────────────────
    // Actors
    // ─────────────────────────────────────────────────────────────────────────

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal user1 = makeAddr("user1");
    address internal user2 = makeAddr("user2");
    address internal user3 = makeAddr("user3");
    address internal feeRecipient = makeAddr("feeRecipient");
    address internal oracleA = makeAddr("oracleA");
    address internal oracleB = makeAddr("oracleB");

    bytes32 internal constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    uint256 internal constant PROTOCOL_FEE_BPS = 50; // 0.5%
    uint256 internal constant DEPOSIT_AMOUNT = 1000e6; // 1000 USDC

    // ─────────────────────────────────────────────────────────────────────────
    // Setup
    // ─────────────────────────────────────────────────────────────────────────

    function setUp() public {
        vm.warp(1 days);

        usdc = new MockERC20("USD Coin", "USDC", 6);
        sourceVault = new MockERC4626Vault(usdc, "USDC Source", "svUSDC");
        safeHavenVault = new MockERC4626Vault(
            usdc,
            "USDC Safe Haven",
            "shUSDC"
        );

        registry = new SafeHavenRegistry(admin);
        oracle = new RiskOracle(admin, 2, 1 hours, 5);
        sentinel = new AegisSentinel(
            admin,
            address(registry),
            address(oracle),
            feeRecipient,
            PROTOCOL_FEE_BPS
        );

        // Protocol config
        vm.startPrank(admin);
        registry.addVault(address(safeHavenVault), 10, 0);
        oracle.addOracle(oracleA);
        oracle.addOracle(oracleB);
        sentinel.grantRole(GUARDIAN_ROLE, guardian);
        vm.stopPrank();

        // Seed safeHavenVault with proper deposit (avoids 0-shares on first deposit)
        address seeder = makeAddr("seeder");
        usdc.mint(seeder, 200_000e6);
        vm.startPrank(seeder);
        usdc.approve(address(safeHavenVault), type(uint256).max);
        safeHavenVault.deposit(100_000e6, seeder);
        vm.stopPrank();

        // Fund and register users
        _fundAndApproveUser(user1, DEPOSIT_AMOUNT);
        _fundAndApproveUser(user2, DEPOSIT_AMOUNT);
        _fundAndApproveUser(user3, DEPOSIT_AMOUNT);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // E2E Tests
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Happy path: register → signal → checkUpkeep → performUpkeep → verify shares.
    function test_E2E_FullProtectionFlow() public {
        bytes32 pid = _register(user1);
        _triggerSignal();

        (bool upkeepNeeded, bytes memory performData) = sentinel.checkUpkeep(
            ""
        );
        assertTrue(
            upkeepNeeded,
            "checkUpkeep should return true after confirmed signal"
        );

        uint256 safeSharesBefore = safeHavenVault.balanceOf(user1);
        sentinel.performUpkeep(performData);
        uint256 safeSharesAfter = safeHavenVault.balanceOf(user1);

        assertGt(
            safeSharesAfter,
            safeSharesBefore,
            "user1 should hold safe haven shares"
        );
        assertFalse(
            sentinel.getPosition(pid).active,
            "position should be deactivated"
        );
        assertEq(sentinel.activePositionCount(), 0);
    }

    /// @notice Only the position at risk should migrate; others remain protected.
    function test_E2E_MultiplePositions_OnlyAtRiskMigrated() public {
        // user1 → sourceVault (will receive signal)
        bytes32 pid1 = _register(user1);

        // user2 → a different source vault with no signal
        // Note: user2 already has sourceVault shares from setUp. Mint fresh USDC for the new vault.
        MockERC4626Vault safeSource = new MockERC4626Vault(
            usdc,
            "Safe Source",
            "sfSrc"
        );
        usdc.mint(user2, DEPOSIT_AMOUNT); // fresh USDC for different vault
        vm.startPrank(user2);
        usdc.approve(address(safeSource), type(uint256).max);
        safeSource.deposit(DEPOSIT_AMOUNT, user2);
        safeSource.approve(address(sentinel), type(uint256).max);
        sentinel.registerPosition(
            address(safeSource),
            address(safeHavenVault),
            DEPOSIT_AMOUNT,
            _cfg()
        );
        vm.stopPrank();

        _triggerSignal(); // Only sourceVault gets signalled

        (bool upkeepNeeded, bytes memory performData) = sentinel.checkUpkeep(
            ""
        );
        assertTrue(upkeepNeeded);

        sentinel.performUpkeep(performData);

        // pid1 migrated
        assertFalse(
            sentinel.getPosition(pid1).active,
            "user1 position should migrate"
        );
        // user2 position untouched (still active)
        bytes32[] memory user2Positions = sentinel.getPositionsByOwner(user2);
        assertTrue(
            sentinel.getPosition(user2Positions[0]).active,
            "user2 position should stay active"
        );
        assertEq(
            sentinel.activePositionCount(),
            1,
            "only 1 position active after migration"
        );
    }

    /// @notice If a position is removed between checkUpkeep and performUpkeep, it is skipped.
    function test_E2E_PositionRemovedBeforeMigration() public {
        bytes32 pid = _register(user1);
        _triggerSignal();

        (, bytes memory performData) = sentinel.checkUpkeep("");

        // User removes position in a separate tx before Chainlink node calls performUpkeep
        vm.prank(user1);
        sentinel.removePosition(pid);

        // performUpkeep should skip gracefully with no revert
        sentinel.performUpkeep(performData);

        assertEq(sentinel.activePositionCount(), 0, "no active positions");
    }

    /// @notice Circuit breaker trip → checkUpkeep returns false for all positions.
    function test_E2E_CircuitBreakerBlocksMigration() public {
        _register(user1);
        _tripCircuitBreaker();

        assertTrue(oracle.isCircuitBreakerActive());

        (bool upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertFalse(upkeepNeeded, "circuit breaker blocks upkeep");
    }

    /// @notice Multiple migrations accumulate fees correctly.
    function test_E2E_FeeAccumulation() public {
        // Register 3 users, all pointing at sourceVault
        bytes32 pid1 = _register(user1);
        bytes32 pid2 = _register(user2);
        bytes32 pid3 = _register(user3);

        _triggerSignal();

        uint256 feesBefore = usdc.balanceOf(feeRecipient);
        (, bytes memory performData) = sentinel.checkUpkeep("");
        sentinel.performUpkeep(performData);
        uint256 feesAfter = usdc.balanceOf(feeRecipient);

        // Each 1000 USDC migration at 0.5% = 5 USDC fee; 3 migrations = 15 USDC
        uint256 expectedFee = 3 *
            ((DEPOSIT_AMOUNT * PROTOCOL_FEE_BPS) / 10_000);
        assertEq(
            feesAfter - feesBefore,
            expectedFee,
            "fee accumulation mismatch"
        );

        assertFalse(sentinel.getPosition(pid1).active);
        assertFalse(sentinel.getPosition(pid2).active);
        assertFalse(sentinel.getPosition(pid3).active);
    }

    /// @notice performUpkeep with impossible minAmountOut reverts cleanly.
    function test_E2E_SlippageGuardRejection() public {
        bytes32 pid = _register(user1);
        _triggerSignal();

        DataTypes.MigrationParams[]
            memory params = new DataTypes.MigrationParams[](1);
        params[0] = DataTypes.MigrationParams({
            positionId: pid,
            sourceVault: address(sourceVault),
            destVault: address(safeHavenVault),
            shares: DEPOSIT_AMOUNT,
            minAmountOut: type(uint256).max // impossible
        });

        vm.expectRevert();
        sentinel.performUpkeep(abi.encode(params));

        // Position should remain active after revert
        assertTrue(
            sentinel.getPosition(pid).active,
            "position active after failed migration"
        );
    }

    /// @notice Guardian can emergency migrate regardless of oracle state.
    function test_E2E_EmergencyMigrate_OverridesOracleCheck() public {
        bytes32 pid = _register(user1);
        // No oracle signal submitted — oracle would return false

        (bool upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertFalse(upkeepNeeded, "no oracle signal, no upkeep");

        // Guardian overrides
        vm.prank(guardian);
        sentinel.emergencyMigrate(pid, 0);

        assertFalse(
            sentinel.getPosition(pid).active,
            "emergency migrate deactivates position"
        );
        assertGt(
            safeHavenVault.balanceOf(user1),
            0,
            "user1 received safe haven shares"
        );
    }

    /// @notice After a position migrates, user can register a new position for the same vault pair.
    function test_E2E_ReregisterAfterMigration() public {
        _register(user1);
        _triggerSignal();

        (, bytes memory performData) = sentinel.checkUpkeep("");
        sentinel.performUpkeep(performData);
        assertEq(sentinel.activePositionCount(), 0);

        // user1 now has safeHavenVault shares — re-register pointing safeHavenVault → new safe haven
        MockERC4626Vault nextSafeHavenVault = new MockERC4626Vault(
            usdc,
            "Next Safe Haven",
            "nshUSDC"
        );
        vm.prank(admin);
        registry.addVault(address(nextSafeHavenVault), 10, 0);

        uint256 user1SHShares = safeHavenVault.balanceOf(user1);
        vm.startPrank(user1);
        safeHavenVault.approve(address(sentinel), type(uint256).max);
        bytes32 newPid = sentinel.registerPosition(
            address(safeHavenVault),
            address(nextSafeHavenVault),
            user1SHShares,
            _cfg()
        );
        vm.stopPrank();

        assertTrue(
            sentinel.getPosition(newPid).active,
            "re-registered position is active"
        );
        assertEq(sentinel.activePositionCount(), 1);
    }

    /// @notice Signal TTL expires → evaluateRisk returns false → checkUpkeep returns false.
    function test_E2E_OracleSignalExpiresBeforeMigration() public {
        _register(user1);
        _triggerSignal();

        (bool upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertTrue(upkeepNeeded, "should be needed before TTL");

        // Warp past signal TTL (1 hour)
        vm.warp(block.timestamp + 1 hours + 1);

        (upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertFalse(upkeepNeeded, "signal expired -- no upkeep needed");
    }

    /// @notice Swap-and-pop integrity: register 10 positions; remove 5; iterate remaining.
    function test_E2E_SwapAndPop_MassDeregistration() public {
        address[10] memory users;
        bytes32[10] memory pids;

        for (uint256 i = 0; i < 10; i++) {
            users[i] = makeAddr(string(abi.encodePacked("massUser", i)));
            _fundAndApproveUser(users[i], DEPOSIT_AMOUNT);
            vm.prank(users[i]);
            pids[i] = sentinel.registerPosition(
                address(sourceVault),
                address(safeHavenVault),
                DEPOSIT_AMOUNT,
                _cfg()
            );
        }
        assertEq(sentinel.activePositionCount(), 10);

        // Remove 5 at non-contiguous indices: 0, 2, 4, 6, 8
        for (uint256 i = 0; i < 10; i += 2) {
            vm.prank(users[i]);
            sentinel.removePosition(pids[i]);
        }
        assertEq(
            sentinel.activePositionCount(),
            5,
            "5 positions should remain active"
        );

        // checkUpkeep should iterate without reverting, even with 5 removed entries
        _triggerSignal();
        (bool upkeepNeeded, bytes memory performData) = sentinel.checkUpkeep(
            ""
        );
        assertTrue(upkeepNeeded, "remaining positions should need migration");
        sentinel.performUpkeep(performData);
        assertEq(
            sentinel.activePositionCount(),
            0,
            "all remaining should be migrated"
        );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal Helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _cfg() internal pure returns (DataTypes.RiskConfig memory) {
        return
            DataTypes.RiskConfig({
                triggerType: DataTypes.TriggerType.SECURITY_SIGNAL,
                threshold: 0,
                timeWindow: 0,
                minThreat: DataTypes.ThreatLevel.CRITICAL
            });
    }

    function _fundAndApproveUser(address user, uint256 amount) internal {
        usdc.mint(user, amount);
        vm.startPrank(user);
        usdc.approve(address(sourceVault), type(uint256).max);
        sourceVault.deposit(amount, user);
        sourceVault.approve(address(sentinel), type(uint256).max);
        vm.stopPrank();
    }

    function _register(address user) internal returns (bytes32 pid) {
        vm.prank(user);
        pid = sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            DEPOSIT_AMOUNT,
            _cfg()
        );
    }

    function _triggerSignal() internal {
        bytes32 protocolId = bytes32(uint256(uint160(address(sourceVault))));
        vm.prank(oracleA);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);
        vm.prank(oracleB);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);
    }

    function _tripCircuitBreaker() internal {
        // Submit 5 signals across different protocols to fill the 1-hour window
        for (uint256 i = 0; i < 5; i++) {
            bytes32 pid = keccak256(abi.encodePacked("cb", i));
            vm.prank(oracleA);
            oracle.submitSignal(pid, DataTypes.ThreatLevel.CRITICAL);
        }
    }
}
