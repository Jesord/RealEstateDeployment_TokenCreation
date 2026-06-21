// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {JesordToken} from "../../src/JesordToken.sol";
import {RealEstateRegistry} from "../../src/RealEstateRegistry.sol";
import {Test} from "forge-std/Test.sol";

contract Handler is Test {
    JesordToken token;
    RealEstateRegistry registry;

    address[] users;

    constructor(JesordToken _token, RealEstateRegistry _registry) {
        token = _token;
        registry = _registry;

        users.push(address(10));
        users.push(address(11));
        users.push(address(12));
        users.push(address(13));
    }

    function randomUser(uint256 seed) internal view returns (address) {
        return users[seed % users.length];
    }

    // ─────────────────────────────────────────────
    // TOKEN ACTIONS
    // ─────────────────────────────────────────────

    function transfer(uint256 seed, uint256 amount) public {
        address user = randomUser(seed);
        vm.prank(user);
        token.transfer(address(20), amount % 1000 ether);
    }

    /**
     * @dev FIX (invariant test 7): amount=0 % 100 ether = 0, which hits "Below minimum"
     * and reverts, causing testInvariantChaos to fail with counterexample args=[14383, 0].
     * Guard: skip the call when the computed amount is below BRONZE_MIN.
     */
    function stake(uint256 seed, uint256 amount) public {
        uint256 stakeAmount = amount % 100 ether;
        if (stakeAmount < token.BRONZE_MIN()) return; // skip instead of revert

        address user = randomUser(seed);
        vm.prank(user);
        token.stake(stakeAmount);
    }

    /**
     * @dev FIX (invariant test 7): amount=0 % 50 ether = 0, which hits "Cannot burn zero"
     * and reverts. Guard: skip the call when amount is zero.
     */
    function burn(uint256 seed, uint256 amount) public {
        uint256 burnAmount = amount % 50 ether;
        if (burnAmount == 0) return; // skip instead of revert

        address user = randomUser(seed);
        vm.prank(user);
        token.voluntaryBurn(burnAmount);
    }

    // ─────────────────────────────────────────────
    // REAL ESTATE ACTIONS
    // ─────────────────────────────────────────────
    function list(uint256 seed, uint256 price) public {
        uint256 valuation = price % 1_000_000;
        if (valuation == 0) return;

        address user = randomUser(seed);
        vm.prank(user);
        registry.listProperty("Lagos", "Lagos", "NG", valuation, RealEstateRegistry.PropertyType.Residential);
    }

    function dispute(uint256 seed, uint256 id) public {
        uint256 total = registry.totalProperties();
        if (total == 0) return;

        uint256 propertyId = (id % total) + 1;
        if (registry.getProperty(propertyId).owner == address(0)) return;
        if (registry.getProperty(propertyId).hasDispute) return;

        address user = randomUser(seed);
        vm.prank(user);
        registry.raiseDispute(propertyId, "test dispute");
    }
}
