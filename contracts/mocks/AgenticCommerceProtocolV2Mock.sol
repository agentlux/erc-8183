// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../AgenticCommerceProtocol.sol";

contract AgenticCommerceProtocolV2Mock is AgenticCommerceProtocol {
    function versionV2() external pure returns (string memory) {
        return "2.0.0";
    }
}
