// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {JesordToken} from "../src/JesordToken.sol";

contract DeployJesordToken is Script {
    function run() external returns (JesordToken) {
        // Load all addresses from .env
        address ethUsdPriceFeed = vm.envAddress("ETH_USD_PRICE_FEED");
        address realEstatePriceFeed = vm.envAddress("REAL_ESTATE_PRICE_FEED");
        address inflationFeed = vm.envAddress("INFLATION_FEED");
        address treasury = vm.envAddress("TREASURY_WALLET");
        address teamWallet = vm.envAddress("TEAM_WALLET");
        address ecosystemWallet = vm.envAddress("ECOSYSTEM_WALLET");
        address angelWallet = vm.envAddress("ANGEL_WALLET");
        address reserveWallet = vm.envAddress("RESERVE_WALLET");

        vm.startBroadcast();

        JesordToken token = new JesordToken(
            ethUsdPriceFeed,
            realEstatePriceFeed,
            inflationFeed,
            treasury,
            teamWallet,
            ecosystemWallet,
            angelWallet,
            reserveWallet
        );

        vm.stopBroadcast();

        console.log("========================================");
        console.log("JesordToken Deployed Successfully");
        console.log("========================================");
        console.log("Token Address:    ", address(token));
        console.log("Token Name:       ", token.name());
        console.log("Token Symbol:     ", token.symbol());
        console.log("Max Supply:       ", token.MAX_SUPPLY());
        console.log("Treasury:         ", token.treasury());
        console.log("Deployed By:      ", msg.sender);
        console.log("========================================");

        return token;
    }
}
