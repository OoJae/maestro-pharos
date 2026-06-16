// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev ERC20 that burns a fee on every transfer, so the recipient receives less than was sent.
///      Used to verify Aegis's fee-on-transfer-safe accounting (it stores the actual amount received).
contract FeeOnTransferToken is ERC20 {
    uint256 public immutable feeBps; // fee in basis points, e.g. 100 = 1%

    constructor(uint256 feeBps_) ERC20("FeeOnTransfer", "FEE") {
        feeBps = feeBps_;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        // Leave mints/burns untouched; tax only peer-to-peer transfers.
        if (from == address(0) || to == address(0) || feeBps == 0) {
            super._update(from, to, value);
            return;
        }
        uint256 fee = (value * feeBps) / 10_000;
        super._update(from, to, value - fee); // recipient gets the net
        if (fee > 0) {
            super._update(from, address(0), fee); // burn the fee from the sender
        }
    }
}
