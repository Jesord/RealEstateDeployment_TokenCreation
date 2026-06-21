// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {JesordToken} from "../src/JesordToken.sol";
import {RealEstateRegistry} from "../src/RealEstateRegistry.sol";

// ═══════════════════════════════════════════════════
// TOKEN INTERACTIONS
// ═══════════════════════════════════════════════════

contract ExecuteQuarterlyBurn is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");
        uint256 burnAmount = vm.envUint("BURN_AMOUNT");

        vm.startBroadcast();
        JesordToken(tokenAddress).executeQuarterlyBurn(burnAmount);
        vm.stopBroadcast();

        console.log("Quarterly burn executed");
        console.log("Burned amount:", burnAmount);
    }
}

contract MintTokens is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");
        address to = vm.envAddress("MINT_TO");
        uint256 amount = vm.envUint("MINT_AMOUNT");

        vm.startBroadcast();
        JesordToken(tokenAddress).mint(to, amount, "Manual mint");
        vm.stopBroadcast();

        console.log("Minted:", amount);
        console.log("To:", to);
    }
}

contract SetTokenFeeRate is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");
        uint256 newRate = vm.envUint("NEW_FEE_RATE");

        vm.startBroadcast();
        JesordToken(tokenAddress).setTransactionFeeRate(newRate);
        vm.stopBroadcast();

        console.log("Fee rate updated to:", newRate);
    }
}

contract PauseToken is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");

        vm.startBroadcast();
        JesordToken(tokenAddress).pause();
        vm.stopBroadcast();

        console.log("Token paused");
    }
}

contract UnpauseToken is Script {
    function run() external {
        address tokenAddress = vm.envAddress("JESORD_TOKEN_ADDRESS");

        vm.startBroadcast();
        JesordToken(tokenAddress).unpause();
        vm.stopBroadcast();

        console.log("Token unpaused");
    }
}

// ═══════════════════════════════════════════════════
// REGISTRY INTERACTIONS
// ═══════════════════════════════════════════════════

contract VerifyKYC is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");
        address wallet = vm.envAddress("KYC_WALLET");
        uint256 level = vm.envUint("KYC_LEVEL");
        string memory jurisdiction = vm.envString("KYC_JURISDICTION");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).verifyKyc(wallet, level, jurisdiction);
        (wallet, level, jurisdiction);
        vm.stopBroadcast();

        console.log("KYC verified for:", wallet);
        console.log("Level:", level);
        console.log("Jurisdiction:", jurisdiction);
    }
}

contract AuthorizeAgent is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");
        address agentAddress = vm.envAddress("AGENT_WALLET");
        string memory name = vm.envString("AGENT_NAME");
        string memory license = vm.envString("AGENT_LICENSE");
        string memory agency = vm.envString("AGENT_AGENCY");
        string memory country = vm.envString("AGENT_COUNTRY");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).authorizeAgent(agentAddress, name, license, agency, country);
        vm.stopBroadcast();

        console.log("Agent authorized:", name);
        console.log("Address:", agentAddress);
        console.log("Country:", country);
    }
}

contract DeactivateAgent is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");
        address agentAddress = vm.envAddress("AGENT_WALLET");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).deactivateAgent(agentAddress);
        vm.stopBroadcast();

        console.log("Agent deactivated:", agentAddress);
    }
}

contract UpdateCountryIndex is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");
        string memory country = vm.envString("COUNTRY_CODE");
        uint256 index = vm.envUint("COUNTRY_INDEX");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).setCountryPriceIndex(country, index);
        vm.stopBroadcast();

        console.log("Country index updated");
        console.log("Country:", country);
        console.log("Index:", index);
    }
}

contract ResolveDispute is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");
        uint256 propertyId = vm.envUint("PROPERTY_ID");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).resolveDispute(propertyId);
        vm.stopBroadcast();

        console.log("Dispute resolved for property:", propertyId);
    }
}

contract PauseRegistry is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).pause();
        vm.stopBroadcast();

        console.log("Registry paused");
    }
}

contract UnpauseRegistry is Script {
    function run() external {
        address registryAddress = vm.envAddress("REGISTRY_ADDRESS");

        vm.startBroadcast();
        RealEstateRegistry(registryAddress).unpause();
        vm.stopBroadcast();

        console.log("Registry unpaused");
    }
}
