// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DataTypes} from "../libraries/DataTypes.sol";

/// @title MockSecurityFeed
/// @notice Simulates a Forta/Hypernative-style oracle that submits security signals.
/// @dev Used in tests to impersonate an oracle with ORACLE_ROLE and call submitSignal
///      on RiskOracle. Each feed is a standalone address in the oracle registry.
interface IRiskOracleSubmit {
    function submitSignal(
        bytes32 protocolId,
        DataTypes.ThreatLevel threatLevel
    ) external;
}

contract MockSecurityFeed {
    address public immutable RISK_ORACLE;

    constructor(address riskOracle_) {
        RISK_ORACLE = riskOracle_;
    }

    /// @notice Submit a signal to the RiskOracle on behalf of this feed address.
    function reportThreat(
        bytes32 protocolId,
        DataTypes.ThreatLevel threatLevel
    ) external {
        IRiskOracleSubmit(RISK_ORACLE).submitSignal(protocolId, threatLevel);
    }
}
