// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {
    ERC4626
} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title MockERC20
/// @notice Minimal ERC20 token used as the underlying asset for MockERC4626Vault in tests.
contract MockERC20 is ERC20 {
    uint8 private immutable _DEC;

    constructor(
        string memory name_,
        string memory symbol_,
        uint8 decimals_
    ) ERC20(name_, symbol_) {
        _DEC = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _DEC;
    }

    /// @notice Mint tokens freely — test helper only.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Burn tokens freely — test helper only.
    function burn(address from, uint256 amount) external {
        _burn(from, amount);
    }
}

/// @title MockERC4626Vault
/// @notice Minimal ERC-4626 compliant vault used in unit and integration tests.
/// @dev Wraps a MockERC20 as the underlying asset. Shares are 1:1 with assets by default.
contract MockERC4626Vault is ERC4626 {
    // Track whether the vault should simulate a failing state (for negative testing).
    bool public isBroken;

    constructor(
        IERC20 asset_,
        string memory name_,
        string memory symbol_
    ) ERC20(name_, symbol_) ERC4626(asset_) {}

    /// @notice Simulate a broken vault (for testing slippage / revert scenarios).
    function setBroken(bool broken) external {
        isBroken = broken;
    }

    /// @notice Allow minting shares directly — for setting up test positions.
    function mintShares(address to, uint256 shares) external {
        _mint(to, shares);
    }

    /// @dev Override to allow deposit to revert in broken state.
    function _deposit(
        address caller,
        address receiver,
        uint256 assets,
        uint256 shares
    ) internal override {
        require(!isBroken, "MockVault: vault is broken");
        super._deposit(caller, receiver, assets, shares);
    }
}
