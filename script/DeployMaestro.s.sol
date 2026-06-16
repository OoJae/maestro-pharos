// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Maestro} from "../src/maestro/Maestro.sol";

/// @title  DeployMaestro — deploys the Maestro recurring-payment-mandate contract to Pharos Atlantic.
/// @notice Reads the deployer key from the PRIVATE_KEY environment variable (never hardcode it). Run with:
///           forge script script/DeployMaestro.s.sol:DeployMaestro --rpc-url $RPC --private-key $PRIVATE_KEY --broadcast
///         Omit --broadcast for a dry run.
contract DeployMaestro is Script {
    function run() external returns (Maestro maestro) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerKey);
        maestro = new Maestro();
        vm.stopBroadcast();
        console2.log("Chain ID: ", block.chainid);
        console2.log("Maestro:  ", address(maestro));
    }
}
