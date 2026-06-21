// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {JesordToken} from "../src/JesordToken.sol";

/**
 * @notice Links the registry to the token after both are deployed
 * @dev Run this AFTER both contracts are deployed
 *      This makes the registry fee-exempt in the token contract
 */
contract LinkContracts is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");

        vm.startBroadcast();

        JesordToken token = JesordToken(tokenAddress);
        token.setRealEstateRegistry(registryAddress);

        vm.stopBroadcast();

        console.log("========================================");
        console.log("Contracts Linked Successfully");
        console.log("========================================");
        console.log("Token:    ", tokenAddress);
        console.log("Registry: ", registryAddress);
        console.log("========================================");
    }
}
