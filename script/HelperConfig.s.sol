// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";

import {MockERC4626Vault, MockERC20} from "../src/mocks/MockERC4626Vault.sol";

/// @title HelperConfig
/// @notice Centralises network-specific configuration for all deploy scripts.
/// @dev On anvil (chainId 31337) mock contracts are deployed automatically.
///      On Sepolia real addresses from environment variables are used.
contract HelperConfig is Script {
    // ─────────────────────────────────────────────────────────────────────────
    // Types
    // ─────────────────────────────────────────────────────────────────────────

    struct NetworkConfig {
        address admin;
        address feeRecipient;
        uint256 protocolFeeBps;
        uint8 requiredConfirmations;
        uint256 signalTTL;
        uint256 circuitBreakerThreshold;
        bool deployMocks;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // State
    // ─────────────────────────────────────────────────────────────────────────

    uint256 public constant ANVIL_CHAIN_ID = 31_337;
    uint256 public constant SEPOLIA_CHAIN_ID = 11_155_111;

    NetworkConfig private _activeConfig;

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    constructor() {
        if (block.chainid == ANVIL_CHAIN_ID) {
            _activeConfig = _anvilConfig();
        } else if (block.chainid == SEPOLIA_CHAIN_ID) {
            _activeConfig = _sepoliaConfig();
        } else {
            revert("HelperConfig: unsupported network");
        }
    }

    /// @notice Returns the active network config as a struct.
    function activeConfig() external view returns (NetworkConfig memory) {
        return _activeConfig;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Network Configs
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Local Anvil — uses deterministic Account #0 as admin, deploys mocks.
    function _anvilConfig() internal pure returns (NetworkConfig memory) {
        return
            NetworkConfig({
                admin: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266, // anvil account 0
                feeRecipient: 0x70997970C51812dc3A010C7d01b50e0d17dc79C8, // anvil account 1
                protocolFeeBps: 50, // 0.5%
                requiredConfirmations: 2,
                signalTTL: 1 hours,
                circuitBreakerThreshold: 10,
                deployMocks: true
            });
    }

    /// @dev Sepolia — reads all values from environment variables.
    function _sepoliaConfig() internal view returns (NetworkConfig memory) {
        return
            NetworkConfig({
                admin: vm.envAddress("ADMIN_ADDRESS"),
                feeRecipient: vm.envAddress("FEE_RECIPIENT"),
                protocolFeeBps: vm.envUint("PROTOCOL_FEE_BPS"),
                requiredConfirmations: uint8(
                    vm.envUint("REQUIRED_CONFIRMATIONS")
                ),
                signalTTL: vm.envUint("SIGNAL_TTL"),
                circuitBreakerThreshold: vm.envUint(
                    "CIRCUIT_BREAKER_THRESHOLD"
                ),
                deployMocks: false
            });
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Mock Deployment Helper
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Deploy mock ERC-4626 vault + underlying asset for local testing.
    function deployMockVault(
        string memory asset,
        string memory vault
    ) external returns (address mockVault, address mockAsset) {
        MockERC20 erc20 = new MockERC20(asset, asset, 6);
        MockERC4626Vault v = new MockERC4626Vault(erc20, vault, vault);
        return (address(v), address(erc20));
    }
}
