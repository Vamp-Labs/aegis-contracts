// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

import {SafeHavenRegistry} from "../../src/core/SafeHavenRegistry.sol";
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

/// @title SafeHavenRegistryTest
/// @notice Comprehensive unit tests for SafeHavenRegistry.sol (21 test cases).
contract SafeHavenRegistryTest is Test {
    // ─────────────────────────────────────────────────────────────────────────
    // State
    // ─────────────────────────────────────────────────────────────────────────

    SafeHavenRegistry internal registry;
    MockERC20 internal usdc;
    MockERC20 internal weth;
    MockERC4626Vault internal vaultA; // USDC vault
    MockERC4626Vault internal vaultB; // WETH vault
    MockERC4626Vault internal vaultC; // USDC vault (secondary)

    address internal admin = makeAddr("admin");
    address internal guardian = makeAddr("guardian");
    address internal registryAdmin = makeAddr("registryAdmin");
    address internal stranger = makeAddr("stranger");

    bytes32 internal constant REGISTRY_ADMIN_ROLE =
        keccak256("REGISTRY_ADMIN_ROLE");
    bytes32 internal constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    // ─────────────────────────────────────────────────────────────────────────
    // Setup
    // ─────────────────────────────────────────────────────────────────────────

    function setUp() public {
        // Deploy underlying assets
        usdc = new MockERC20("USD Coin", "USDC", 6);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);

        // Deploy mock vaults
        vaultA = new MockERC4626Vault(usdc, "USDC Vault A", "vUSDC-A");
        vaultB = new MockERC4626Vault(weth, "WETH Vault B", "vWETH-B");
        vaultC = new MockERC4626Vault(usdc, "USDC Vault C", "vUSDC-C");

        // Deploy registry with admin as initial role-holder
        registry = new SafeHavenRegistry(admin);

        // Grant additional roles for multi-actor tests
        vm.startPrank(admin);
        registry.grantRole(REGISTRY_ADMIN_ROLE, registryAdmin);
        registry.grantRole(GUARDIAN_ROLE, guardian);
        vm.stopPrank();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Setup / Deployment
    // ─────────────────────────────────────────────────────────────────────────

    function test_Deployment_RolesAssigned() public view {
        assertTrue(registry.hasRole(registry.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(registry.hasRole(REGISTRY_ADMIN_ROLE, admin));
        assertTrue(registry.hasRole(GUARDIAN_ROLE, admin));
        assertTrue(registry.hasRole(REGISTRY_ADMIN_ROLE, registryAdmin));
        assertTrue(registry.hasRole(GUARDIAN_ROLE, guardian));
        assertFalse(registry.hasRole(REGISTRY_ADMIN_ROLE, stranger));
    }

    function test_Deployment_RevertsOnZeroAdminAddress() public {
        vm.expectRevert(Errors.ZeroAddress.selector);
        new SafeHavenRegistry(address(0));
    }

    function test_Deployment_InitialVaultCountIsZero() public view {
        assertEq(registry.vaultCount(), 0);
        assertEq(registry.getAllVaults().length, 0);
        assertEq(registry.getActiveVaults().length, 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Add Vault
    // ─────────────────────────────────────────────────────────────────────────

    function test_AddVault_Success() public {
        vm.expectEmit(true, true, false, false);
        emit Events.VaultAdded(address(vaultA), address(usdc));

        vm.prank(admin);
        registry.addVault(address(vaultA), 10, uint64(block.timestamp));

        assertEq(registry.vaultCount(), 1);
        assertTrue(registry.isApprovedVault(address(vaultA)));

        DataTypes.VaultInfo memory info = registry.getVault(address(vaultA));
        assertEq(info.vaultAddress, address(vaultA));
        assertEq(info.asset, address(usdc));
        assertEq(info.riskScore, 10);
        assertTrue(info.isActive);
    }

    function test_AddVault_RevertsIfZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert(Errors.ZeroAddress.selector);
        registry.addVault(address(0), 10, 0);
    }

    function test_AddVault_RevertsIfAlreadyRegistered() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.VaultAlreadyRegistered.selector,
                address(vaultA)
            )
        );
        registry.addVault(address(vaultA), 10, 0);
        vm.stopPrank();
    }

    function test_AddVault_RevertsIfNotERC4626() public {
        address eoa = makeAddr("notAVault");

        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.NotERC4626Vault.selector, eoa)
        );
        registry.addVault(eoa, 10, 0);
    }

    function test_AddVault_RevertsIfNotAdmin() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                stranger,
                REGISTRY_ADMIN_ROLE
            )
        );
        registry.addVault(address(vaultA), 10, 0);
    }

    function test_AddVault_RevertsWhenPaused() public {
        vm.prank(guardian);
        registry.pause();

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        registry.addVault(address(vaultA), 10, 0);
    }

    function test_AddVault_ByGrantedRegistryAdmin() public {
        vm.prank(registryAdmin);
        registry.addVault(address(vaultA), 5, 0);

        assertTrue(registry.isApprovedVault(address(vaultA)));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Remove Vault
    // ─────────────────────────────────────────────────────────────────────────

    function test_RemoveVault_Success() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);

        vm.expectEmit(true, false, false, false);
        emit Events.VaultRemoved(address(vaultA));

        registry.removeVault(address(vaultA));
        vm.stopPrank();

        assertEq(registry.vaultCount(), 0);
        assertFalse(registry.isApprovedVault(address(vaultA)));
    }

    function test_RemoveVault_SwapAndPop_MiddleElement() public {
        // Add three vaults, remove the middle one, verify A and C remain intact
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);
        registry.addVault(address(vaultB), 20, 0);
        registry.addVault(address(vaultC), 30, 0);

        registry.removeVault(address(vaultB)); // remove middle
        vm.stopPrank();

        assertEq(registry.vaultCount(), 2);
        assertTrue(registry.isApprovedVault(address(vaultA)));
        assertFalse(registry.isApprovedVault(address(vaultB)));
        assertTrue(registry.isApprovedVault(address(vaultC)));

        // Verify all() returns both remaining vaults
        address[] memory all = registry.getAllVaults();
        assertEq(all.length, 2);
    }

    function test_RemoveVault_RevertsIfNotRegistered() public {
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.VaultNotApproved.selector,
                address(vaultA)
            )
        );
        registry.removeVault(address(vaultA));
    }

    function test_RemoveVault_RevertsIfNotAdmin() public {
        vm.prank(admin);
        registry.addVault(address(vaultA), 10, 0);

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                stranger,
                REGISTRY_ADMIN_ROLE
            )
        );
        registry.removeVault(address(vaultA));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. Update Vault
    // ─────────────────────────────────────────────────────────────────────────

    function test_UpdateVault_Success() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);

        vm.warp(90 days);
        vm.expectEmit(true, false, false, false);
        emit Events.VaultUpdated(address(vaultA));

        registry.updateVault(address(vaultA), 5, uint64(block.timestamp), true);
        vm.stopPrank();

        DataTypes.VaultInfo memory info = registry.getVault(address(vaultA));
        assertEq(info.riskScore, 5);
        assertEq(info.lastAuditAt, uint64(block.timestamp));
        assertTrue(info.isActive);
    }

    function test_UpdateVault_DeactivateVault() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);
        registry.addVault(address(vaultB), 20, 0);

        // Deactivate vaultA
        registry.updateVault(address(vaultA), 10, 0, false);
        vm.stopPrank();

        // isApprovedVault should return false for inactive
        assertFalse(registry.isApprovedVault(address(vaultA)));

        // getActiveVaults should only return vaultB
        address[] memory active = registry.getActiveVaults();
        assertEq(active.length, 1);
        assertEq(active[0], address(vaultB));

        // getAllVaults still returns both
        assertEq(registry.getAllVaults().length, 2);
    }

    function test_UpdateVault_RevertsIfNotRegistered() public {
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.VaultNotApproved.selector,
                address(vaultA)
            )
        );
        registry.updateVault(address(vaultA), 10, 0, true);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. View Functions
    // ─────────────────────────────────────────────────────────────────────────

    function test_GetVault_ReturnsCorrectData() public {
        vm.warp(30 days);
        uint64 auditTs = uint64(block.timestamp - 7 days);

        vm.prank(admin);
        registry.addVault(address(vaultA), 15, auditTs);

        DataTypes.VaultInfo memory info = registry.getVault(address(vaultA));
        assertEq(info.vaultAddress, address(vaultA));
        assertEq(info.asset, address(usdc));
        assertEq(info.riskScore, 15);
        assertEq(info.lastAuditAt, auditTs);
        assertEq(info.addedAt, uint64(block.timestamp));
        assertTrue(info.isActive);
    }

    function test_IsApprovedVault_ReturnsTrueForActive() public {
        vm.prank(admin);
        registry.addVault(address(vaultA), 10, 0);

        assertTrue(registry.isApprovedVault(address(vaultA)));
    }

    function test_IsApprovedVault_ReturnsFalseForInactive() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);
        registry.updateVault(address(vaultA), 10, 0, false);
        vm.stopPrank();

        assertFalse(registry.isApprovedVault(address(vaultA)));
    }

    function test_IsApprovedVault_ReturnsFalseForUnknown() public view {
        assertFalse(registry.isApprovedVault(address(vaultA)));
    }

    function test_GetAllVaults_ReturnsAll() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);
        registry.addVault(address(vaultB), 20, 0);
        registry.addVault(address(vaultC), 30, 0);
        vm.stopPrank();

        address[] memory all = registry.getAllVaults();
        assertEq(all.length, 3);
    }

    function test_GetActiveVaults_FiltersInactive() public {
        vm.startPrank(admin);
        registry.addVault(address(vaultA), 10, 0);
        registry.addVault(address(vaultB), 20, 0);
        registry.addVault(address(vaultC), 30, 0);
        // Deactivate vaultA and vaultC
        registry.updateVault(address(vaultA), 10, 0, false);
        registry.updateVault(address(vaultC), 30, 0, false);
        vm.stopPrank();

        address[] memory active = registry.getActiveVaults();
        assertEq(active.length, 1);
        assertEq(active[0], address(vaultB));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 6. Pause / Guardian
    // ─────────────────────────────────────────────────────────────────────────

    function test_Pause_OnlyGuardian() public {
        // Stranger cannot pause
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                stranger,
                GUARDIAN_ROLE
            )
        );
        registry.pause();

        // Guardian can pause
        vm.prank(guardian);
        registry.pause();
        assertTrue(registry.paused());

        // Guardian can unpause
        vm.prank(guardian);
        registry.unpause();
        assertFalse(registry.paused());
    }
}
