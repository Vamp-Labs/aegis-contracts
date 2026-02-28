// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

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
import {
    IAccessControl
} from "@openzeppelin/contracts/access/IAccessControl.sol";

/// @title AegisSentinelTest
/// @notice Unit tests for AegisSentinel.sol (25 test cases).
contract AegisSentinelTest is Test {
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
    MockERC4626Vault internal sourceVault; // user's current position
    MockERC4626Vault internal safeHavenVault; // approved migration target

    // ─────────────────────────────────────────────────────────────────────────
    // Actors
    // ─────────────────────────────────────────────────────────────────────────

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal user = makeAddr("user");
    address internal feeRecipient = makeAddr("feeRecipient");
    address internal oracleNode = makeAddr("oracleNode");

    bytes32 internal constant REGISTRY_ADMIN_ROLE =
        keccak256("REGISTRY_ADMIN_ROLE");
    bytes32 internal constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");
    bytes32 internal constant SENTINEL_ADMIN_ROLE =
        keccak256("SENTINEL_ADMIN_ROLE");

    // Test defaults
    uint256 internal constant INITIAL_SHARES = 1000e6; // 1000 USDC worth
    uint256 internal constant PROTOCOL_FEE_BPS = 50; // 0.5%

    // ─────────────────────────────────────────────────────────────────────────
    // Setup
    // ─────────────────────────────────────────────────────────────────────────

    function setUp() public {
        vm.warp(1 days);

        // Deploy underlying asset
        usdc = new MockERC20("USD Coin", "USDC", 6);

        // Deploy vaults
        sourceVault = new MockERC4626Vault(usdc, "USDC Source Vault", "svUSDC");
        safeHavenVault = new MockERC4626Vault(
            usdc,
            "USDC Safe Haven",
            "shUSDC"
        );

        // Deploy protocol contracts
        registry = new SafeHavenRegistry(admin);
        oracle = new RiskOracle(admin, 2, 1 hours, 5);
        sentinel = new AegisSentinel(
            admin,
            address(registry),
            address(oracle),
            feeRecipient,
            PROTOCOL_FEE_BPS
        );

        // Setup roles on sub-contracts
        vm.startPrank(admin);
        registry.addVault(address(safeHavenVault), 10, 0);
        oracle.addOracle(oracleNode);
        sentinel.grantRole(GUARDIAN_ROLE, guardian);
        vm.stopPrank();

        // Mint USDC and deposit into source vault to give user shares
        usdc.mint(user, 2000e6);
        vm.startPrank(user);
        usdc.approve(address(sourceVault), type(uint256).max);
        sourceVault.deposit(1000e6, user); // user gets 1000e6 shares
        // Approve sentinel to redeem shares on user's behalf
        sourceVault.approve(address(sentinel), type(uint256).max);
        vm.stopPrank();

        // Seed the safeHavenVault with a proper deposit so totalSupply > 0.
        // This avoids the ERC-4626 virtualOffset edge case where totalSupply=0 → user gets 0 shares.
        address seeder = makeAddr("seeder");
        usdc.mint(seeder, 10_000e6);
        vm.startPrank(seeder);
        usdc.approve(address(safeHavenVault), type(uint256).max);
        safeHavenVault.deposit(10_000e6, seeder);
        vm.stopPrank();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Setup / Deployment
    // ─────────────────────────────────────────────────────────────────────────

    function test_Deployment_Config() public view {
        assertEq(address(sentinel.registry()), address(registry));
        assertEq(address(sentinel.riskOracle()), address(oracle));
        assertEq(sentinel.feeRecipient(), feeRecipient);
        assertEq(sentinel.protocolFeeBps(), PROTOCOL_FEE_BPS);
        assertTrue(sentinel.hasRole(sentinel.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(sentinel.hasRole(SENTINEL_ADMIN_ROLE, admin));
        assertTrue(sentinel.hasRole(GUARDIAN_ROLE, admin));
    }

    function test_Deployment_RevertsOnZeroAdmin() public {
        vm.expectRevert(Errors.ZeroAddress.selector);
        new AegisSentinel(
            address(0),
            address(registry),
            address(oracle),
            feeRecipient,
            50
        );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Register Position
    // ─────────────────────────────────────────────────────────────────────────

    function test_RegisterPosition_Success() public {
        DataTypes.RiskConfig memory cfg = _securitySignalConfig();

        vm.prank(user);
        // Don't check positionId (topic1) — it's computed on-chain and we can't predict it ahead of time.
        // checkTopic1=false, checkTopic2=true (owner), checkTopic3=true (sourceVault), checkData=false
        vm.expectEmit(false, true, true, false);
        emit Events.PositionRegistered(
            bytes32(0),
            user,
            address(sourceVault),
            address(safeHavenVault),
            INITIAL_SHARES
        );

        bytes32 pid = sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            INITIAL_SHARES,
            cfg
        );

        assertNotEq(pid, bytes32(0));
        assertEq(sentinel.activePositionCount(), 1);

        DataTypes.UserPosition memory pos = sentinel.getPosition(pid);
        assertEq(pos.owner, user);
        assertEq(pos.sourceVault, address(sourceVault));
        assertEq(pos.safeHavenVault, address(safeHavenVault));
        assertEq(pos.shares, INITIAL_SHARES);
        assertTrue(pos.active);
    }

    function test_Register_RevertsIfUnapprovedSafeHaven() public {
        address badVault = address(new MockERC4626Vault(usdc, "Bad", "BAD"));

        vm.prank(user);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.VaultNotApproved.selector, badVault)
        );
        sentinel.registerPosition(
            address(sourceVault),
            badVault,
            INITIAL_SHARES,
            _securitySignalConfig()
        );
    }

    function test_Register_RevertsIfSameVault() public {
        vm.prank(user);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.SameVault.selector,
                address(safeHavenVault)
            )
        );
        sentinel.registerPosition(
            address(safeHavenVault),
            address(safeHavenVault),
            INITIAL_SHARES,
            _securitySignalConfig()
        );
    }

    function test_Register_RevertsIfZeroShares() public {
        vm.prank(user);
        vm.expectRevert(Errors.ZeroAmount.selector);
        sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            0,
            _securitySignalConfig()
        );
    }

    function test_Register_RevertsWhenPaused() public {
        vm.prank(guardian);
        sentinel.pause();

        vm.prank(user);
        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            INITIAL_SHARES,
            _securitySignalConfig()
        );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Update Risk Config / Remove Position
    // ─────────────────────────────────────────────────────────────────────────

    function test_UpdateRiskConfig_Success() public {
        bytes32 pid = _registerPosition();

        DataTypes.RiskConfig memory newCfg = DataTypes.RiskConfig({
            triggerType: DataTypes.TriggerType.DEPEG,
            threshold: 500, // 5% depeg
            timeWindow: 0,
            minThreat: DataTypes.ThreatLevel.LOW
        });

        vm.prank(user);
        vm.expectEmit(true, true, false, false);
        emit Events.PositionUpdated(pid, user);
        sentinel.updateRiskConfig(pid, newCfg);

        DataTypes.UserPosition memory pos = sentinel.getPosition(pid);
        assertEq(
            uint8(pos.riskConfig.triggerType),
            uint8(DataTypes.TriggerType.DEPEG)
        );
    }

    function test_UpdateRiskConfig_RevertsNotOwner() public {
        bytes32 pid = _registerPosition();
        address other = makeAddr("other");

        vm.prank(other);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.NotPositionOwner.selector, pid, other)
        );
        sentinel.updateRiskConfig(pid, _securitySignalConfig());
    }

    function test_RemovePosition_Success() public {
        bytes32 pid = _registerPosition();
        assertEq(sentinel.activePositionCount(), 1);

        vm.prank(user);
        vm.expectEmit(true, true, false, false);
        emit Events.PositionRemoved(pid, user);
        sentinel.removePosition(pid);

        assertEq(sentinel.activePositionCount(), 0);
        assertFalse(sentinel.getPosition(pid).active);
    }

    function test_RemovePosition_RevertsNotOwner() public {
        bytes32 pid = _registerPosition();
        address other = makeAddr("other");

        vm.prank(other);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.NotPositionOwner.selector, pid, other)
        );
        sentinel.removePosition(pid);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. checkUpkeep
    // ─────────────────────────────────────────────────────────────────────────

    function test_CheckUpkeep_ReturnsFalseWhenNoPositions() public view {
        (bool upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertFalse(upkeepNeeded);
    }

    function test_CheckUpkeep_ReturnsFalseWhenNoSignal() public {
        _registerPosition(); // SECURITY_SIGNAL type, no oracle signal yet

        (bool upkeepNeeded, ) = sentinel.checkUpkeep("");
        assertFalse(upkeepNeeded);
    }

    function test_CheckUpkeep_ReturnsTrueOnSecuritySignal() public {
        _registerPosition();

        // Submit matching signal from two oracles (reaches consensus)
        bytes32 protocolId = bytes32(uint256(uint160(address(sourceVault))));
        address oracle2 = makeAddr("oracle2Node");
        vm.prank(admin);
        oracle.addOracle(oracle2);

        vm.prank(oracleNode);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);
        vm.prank(oracle2);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);

        (bool upkeepNeeded, bytes memory performData) = sentinel.checkUpkeep(
            ""
        );
        assertTrue(upkeepNeeded);

        DataTypes.MigrationParams[] memory params = abi.decode(
            performData,
            (DataTypes.MigrationParams[])
        );
        assertEq(params.length, 1);
    }

    function test_CheckUpkeep_ReturnsFalseWhenCircuitBreakerActive() public {
        _registerPosition();

        // Flood oracle to trip circuit breaker
        bytes32 protocolId = bytes32(uint256(uint160(address(sourceVault))));
        address[5] memory nodes;
        for (uint256 i = 0; i < 5; i++) {
            nodes[i] = makeAddr(string(abi.encodePacked("node", i)));
            vm.prank(admin);
            oracle.addOracle(nodes[i]);
        }
        for (uint256 i = 0; i < 5; i++) {
            vm.prank(nodes[i]);
            oracle.submitSignal(
                keccak256(abi.encodePacked("flood", i)),
                DataTypes.ThreatLevel.CRITICAL
            );
        }
        assertTrue(oracle.isCircuitBreakerActive());

        (bool upkeepNeeded, ) = sentinel.checkUpkeep(abi.encode(protocolId));
        assertFalse(upkeepNeeded);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. Migration
    // ─────────────────────────────────────────────────────────────────────────

    function test_Migration_Success_SameAsset() public {
        bytes32 pid = _registerPosition();
        _triggerOracleSignal();

        (bool upkeepNeeded, bytes memory performData) = sentinel.checkUpkeep(
            ""
        );
        assertTrue(upkeepNeeded);

        uint256 userSharesBefore = safeHavenVault.balanceOf(user);

        sentinel.performUpkeep(performData);

        // Position should be deactivated
        assertFalse(sentinel.getPosition(pid).active);
        assertEq(sentinel.activePositionCount(), 0);

        // User should have received safe haven shares
        uint256 userSharesAfter = safeHavenVault.balanceOf(user);
        assertGt(userSharesAfter, userSharesBefore);
    }

    function test_Migration_DeductsProtocolFee() public {
        _registerPosition();
        _triggerOracleSignal();

        (, bytes memory performData) = sentinel.checkUpkeep("");

        uint256 feeBefore = usdc.balanceOf(feeRecipient);
        sentinel.performUpkeep(performData);
        uint256 feeAfter = usdc.balanceOf(feeRecipient);

        // Fee should be protocolFeeBps of assets redeemed from source vault (approx 1000 USDC * 0.5% = 5 USDC)
        uint256 feeCollected = feeAfter - feeBefore;
        assertGt(feeCollected, 0);
        // Check it's exactly 0.5%: 1000e6 * 50 / 10000 = 5e6
        assertEq(feeCollected, 5e6);
    }

    function test_Migration_DeactivatesPosition() public {
        bytes32 pid = _registerPosition();
        _triggerOracleSignal();

        (, bytes memory performData) = sentinel.checkUpkeep("");
        sentinel.performUpkeep(performData);

        DataTypes.UserPosition memory pos = sentinel.getPosition(pid);
        assertFalse(pos.active);
        assertEq(sentinel.activePositionCount(), 0);
    }

    function test_Migration_RevertsOnSlippage() public {
        bytes32 pid = _registerPosition();
        _triggerOracleSignal();

        // Build MigrationParams with an impossibly high minAmountOut
        DataTypes.MigrationParams[]
            memory params = new DataTypes.MigrationParams[](1);
        params[0] = DataTypes.MigrationParams({
            positionId: pid,
            sourceVault: address(sourceVault),
            destVault: address(safeHavenVault),
            shares: INITIAL_SHARES,
            minAmountOut: type(uint256).max // impossible to satisfy
        });

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.SlippageExceeded.selector,
                995e6,
                type(uint256).max
            )
        );
        sentinel.performUpkeep(abi.encode(params));
    }

    function test_PerformUpkeep_ExecutesMigration() public {
        _registerPosition();
        _triggerOracleSignal();

        (, bytes memory performData) = sentinel.checkUpkeep("");

        vm.expectEmit(false, true, true, false);
        emit Events.MigrationExecuted(
            bytes32(0),
            user,
            address(sourceVault),
            address(safeHavenVault),
            0,
            0,
            0
        );
        sentinel.performUpkeep(performData);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 6. Emergency / Admin
    // ─────────────────────────────────────────────────────────────────────────

    function test_EmergencyMigrate_ByGuardian() public {
        bytes32 pid = _registerPosition();

        vm.prank(guardian);
        sentinel.emergencyMigrate(pid, 0);

        assertFalse(sentinel.getPosition(pid).active);
    }

    function test_EmergencyMigrate_RevertsNotGuardian() public {
        bytes32 pid = _registerPosition();
        address notGuardian = makeAddr("notGuardian");

        vm.prank(notGuardian);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                notGuardian,
                GUARDIAN_ROLE
            )
        );
        sentinel.emergencyMigrate(pid, 0);
    }

    function test_Pause_BlocksRegistration() public {
        vm.prank(guardian);
        sentinel.pause();
        assertTrue(sentinel.paused());

        vm.prank(user);
        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            INITIAL_SHARES,
            _securitySignalConfig()
        );

        vm.prank(guardian);
        sentinel.unpause();
        assertFalse(sentinel.paused());
    }

    function test_UpdateFee_RevertsAboveMax() public {
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.InvalidThreshold.selector, 501)
        );
        sentinel.setProtocolFee(501); // MAX_FEE_BPS = 500
    }

    function test_UpdateRegistry_ByAdmin() public {
        SafeHavenRegistry newRegistry = new SafeHavenRegistry(admin);

        vm.prank(admin);
        sentinel.setRegistry(address(newRegistry));

        assertEq(address(sentinel.registry()), address(newRegistry));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal Helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _securitySignalConfig()
        internal
        pure
        returns (DataTypes.RiskConfig memory)
    {
        return
            DataTypes.RiskConfig({
                triggerType: DataTypes.TriggerType.SECURITY_SIGNAL,
                threshold: 0,
                timeWindow: 0,
                minThreat: DataTypes.ThreatLevel.CRITICAL
            });
    }

    function _registerPosition() internal returns (bytes32 pid) {
        vm.prank(user);
        pid = sentinel.registerPosition(
            address(sourceVault),
            address(safeHavenVault),
            INITIAL_SHARES,
            _securitySignalConfig()
        );
    }

    function _triggerOracleSignal() internal {
        bytes32 protocolId = bytes32(uint256(uint160(address(sourceVault))));
        address oracle2 = makeAddr("oracle2Node");

        vm.prank(admin);
        oracle.addOracle(oracle2);

        vm.prank(oracleNode);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);
        vm.prank(oracle2);
        oracle.submitSignal(protocolId, DataTypes.ThreatLevel.CRITICAL);
    }
}
