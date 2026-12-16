// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ShadowFlapFork} from "test/shadow-flap/ShadowFlap.fork.t.sol";
import {ForkAddresses} from "test/ForkAddresses.sol";

/// @notice Live BNB Testnet (Chain 97) fork verification against Flap Direct Launch Portal 0x00004210...0000.
contract ShadowFlapBSCTestForkTest is ShadowFlapFork {
    function _addrs() internal pure override returns (ForkAddresses.Addrs memory) {
        return ForkAddresses.bscTest();
    }
}
