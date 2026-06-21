// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {RealEstateRegistry} from "../src/RealEstateRegistry.sol";

contract DeployRealEstateRegistry is Script {
    function run() external returns (RealEstateRegistry) {
        // Load addresses from .env
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");
        address treasury = vm.envAddress("TREASURY_WALLET");

        vm.startBroadcast();

        RealEstateRegistry registry = new RealEstateRegistry(tokenAddress, treasury);

        vm.stopBroadcast();

        console.log("========================================");
        console.log("RealEstateRegistry Deployed Successfully");
        console.log("========================================");
        console.log("Registry Address: ", address(registry));
        console.log("Token Address:    ", address(registry.jsdToken()));
        console.log("Treasury:         ", registry.treasury());
        console.log("Deployed By:      ", msg.sender);
        console.log("========================================");

        return registry;
    }
}
