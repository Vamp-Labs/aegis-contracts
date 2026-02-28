// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title MockSwapRouter
/// @notice Simulates a DEX swap router for same-asset or cross-asset migrations in tests.
/// @dev For same-asset vaults (Phase 4 scope), this acts as a passthrough.
///      Set `exchangeRate` below 1e18 to simulate slippage in negative-path tests.
contract MockSwapRouter {
    using SafeERC20 for IERC20;

    /// @notice Exchange rate to simulate: amountOut = amountIn * exchangeRate / 1e18
    /// @dev Default 1e18 = 1:1 (no slippage simulation)
    uint256 public exchangeRate = 1e18;

    /// @notice Whether to revert on swap — simulates exchange failure
    bool public shouldRevert;

    /// @notice Set the exchange rate for slippage simulation (e.g. 0.97e18 = 3% slippage)
    function setExchangeRate(uint256 rate) external {
        exchangeRate = rate;
    }

    /// @notice Toggle hard-revert mode to test swap failure paths
    function setShouldRevert(bool revert_) external {
        shouldRevert = revert_;
    }

    /// @notice Simulate a token swap: pull tokenIn from caller, push tokenOut.
    /// @dev In same-asset tests, tokenIn == tokenOut (passthrough).
    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address recipient
    ) external returns (uint256 amountOut) {
        require(!shouldRevert, "MockSwapRouter: swap reverted");

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);

        amountOut = (amountIn * exchangeRate) / 1e18;
        require(amountOut >= minAmountOut, "MockSwapRouter: slippage exceeded");

        IERC20(tokenOut).safeTransfer(recipient, amountOut);
    }
}
