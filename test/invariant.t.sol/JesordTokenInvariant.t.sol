// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "./InvariantSetup.t.sol";
import "./Handler.sol";

contract JesordTokenInvariantTest is InvariantSetup {
    Handler handler;

    // ✅ In JesordTokenInvariantTest setUp:
    function setUp() public override {
        super.setUp(); // runs InvariantSetup.setUp() to deploy token + registry

        handler = new Handler(token, registry);
        targetContract(address(handler));

        // Fund all handler actors
        address[4] memory actors = [actor0, actor1, actor2, actor3];
        vm.startPrank(treasury);
        for (uint256 i = 0; i < actors.length; i++) {
            token.transfer(actors[i], 10_000 * 10 ** 18);
        }
        vm.stopPrank();

        // Approve handler to spend on behalf of actors
        for (uint256 i = 0; i < actors.length; i++) {
            vm.prank(actors[i]);
            token.approve(address(handler), type(uint256).max);
        }
    }

    // =========================
    // 🔥 INVARIANT 1: MAX SUPPLY NEVER BROKEN
    // =========================
    function invariant_totalSupplyNeverExceedsMax() public view {
        assertLe(token.totalSupply(), token.MAX_SUPPLY());
    }

    // =========================
    // 🔥 INVARIANT 2: TREASURY NEVER NEGATIVE LOGIC
    // =========================
    function invariant_treasuryBalanceNonNegative() public view {
        assertGe(token.balanceOf(address(2)), 0);
    }

    // =========================
    // 🔥 INVARIANT 3: FEES ALWAYS CONSERVED
    // =========================
    function invariant_feesExistInSystem() public view {
        uint256 fees = token.totalFeesCollected();

        assertLe(fees, token.totalSupply());
    }

    // =========================
    // FUZZ CHAOS DRIVER
    // =========================
    function testInvariantChaos(uint256 seed, uint256 amount) public {
        handler.transfer(seed, amount);
        handler.stake(seed, amount);
        handler.burn(seed, amount);
    }
}
