// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title MockPriceFeed
/// @notice Mock implementation of Chainlink's AggregatorV3Interface for testing.
/// @dev Allows tests to set arbitrary price and updatedAt values to simulate staleness.
contract MockPriceFeed {
    uint8 public immutable DECIMALS;
    string public constant DESCRIPTION = "MockPriceFeed";
    uint256 public constant VERSION = 1;

    int256 private _answer;
    uint256 private _updatedAt;
    uint80 private _roundId;

    constructor(uint8 decimals_, int256 initialAnswer) {
        DECIMALS = decimals_;
        _answer = initialAnswer;
        _updatedAt = block.timestamp;
        _roundId = 1;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // AggregatorV3Interface
    // ─────────────────────────────────────────────────────────────────────────

    function decimals() external view returns (uint8) {
        return DECIMALS;
    }

    function description() external pure returns (string memory) {
        return DESCRIPTION;
    }

    function version() external pure returns (uint256) {
        return VERSION;
    }

    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        )
    {
        return (_roundId, _answer, _updatedAt, _updatedAt, _roundId);
    }

    function getRoundData(
        uint80 _rid
    )
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        )
    {
        return (_rid, _answer, _updatedAt, _updatedAt, _rid);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Test Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Update the price answer — simulates a new price update.
    function setAnswer(int256 answer_) external {
        _answer = answer_;
        _updatedAt = block.timestamp;
        _roundId++;
    }

    /// @notice Manually set the updatedAt timestamp — simulates a stale feed.
    function setUpdatedAt(uint256 updatedAt_) external {
        _updatedAt = updatedAt_;
    }

    /// @notice Set answer to negative or zero — simulates an invalid price.
    function setInvalidAnswer() external {
        _answer = 0;
    }
}
