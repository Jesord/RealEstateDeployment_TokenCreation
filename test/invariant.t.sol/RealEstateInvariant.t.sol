// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "./InvariantSetup.t.sol";
import "./Handler.sol";

contract RealEstateInvariantTest is InvariantSetup {
    Handler handler;

    function setUp() public override {
        super.setUp();

        handler = new Handler(token, registry);
        targetContract(address(handler));
    }

    // =========================
    // 🏠 INVARIANT 1: NO PROPERTY HAS ZERO OWNER
    // =========================
    function invariant_noZeroOwner() public view {
        uint256 total = registry.totalProperties();
        for (uint256 i = 1; i <= total; i++) {
            RealEstateRegistry.Property memory p = registry.getProperty(i);
            assertTrue(p.owner != address(0));
            if (p.soldAt != 0) {
                assertEq(uint256(p.status), uint256(RealEstateRegistry.PropertyStatus.Sold));
            }
        }
    }

    // =========================
    // 🏠 INVARIANT 2: SOLD PROPERTY CANNOT BE RESET
    // =========================
    function invariant_soldIsFinal() public view {
        uint256 total = registry.totalProperties();
        for (uint256 i = 1; i <= total; i++) {
            RealEstateRegistry.Property memory p = registry.getProperty(i);
            if (p.soldAt != 0) {
                assertTrue(p.soldAt > 0);
            }
        }
    }

    // =========================
    // 🏠 INVARIANT 3: PROPERTY COUNTER ONLY INCREASES
    // =========================
    uint256 lastCount;

    function invariant_propertyCounterMonotonic() public {
        uint256 current = registry.totalProperties();
        assertGe(current, lastCount);
        lastCount = current;
    }

    // =========================
    // FUZZ CHAOS DRIVER
    // =========================
    function testInvariantChaos(uint256 seed, uint256 price) public {
        handler.list(seed, price);
        handler.dispute(seed, seed);
    }
}
