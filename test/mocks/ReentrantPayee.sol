// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Maestro} from "../../src/maestro/Maestro.sol";

/// @dev Malicious native payee that tries to re-enter Maestro during a payout. With the ReentrancyGuard,
///      the re-entrant `pullPayment` reverts, the native `.call` fails, and the whole pull reverts —
///      proving a mandate cannot be drained beyond its accrual via reentrancy.
contract ReentrantPayee {
    Maestro public immutable maestro;
    uint256 public id;
    bool public armed;

    constructor(Maestro maestro_) {
        maestro = maestro_;
    }

    function arm(uint256 id_) external {
        id = id_;
        armed = true;
    }

    receive() external payable {
        if (armed) {
            armed = false;
            maestro.pullPayment(id); // should revert: ReentrancyGuardReentrantCall
        }
    }
}
