// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/JesordToken.sol";
import "../../src/RealEstateRegistry.sol";

contract MockPriceFeed {
    int256 private _price;
    uint256 private _updatedAt;

    constructor(int256 price) {
        _price = price;
        _updatedAt = block.timestamp;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, _price, block.timestamp, _updatedAt, 1);
    }

    function updatePrice(int256 newPrice) external {
        _price = newPrice;
        _updatedAt = block.timestamp;
    }
}

contract InvariantSetup is Test {
    JesordToken token;
    RealEstateRegistry registry;

    MockPriceFeed ethUsdFeed;
    MockPriceFeed realEstateFeed;
    MockPriceFeed inflationFeed;

    address owner = address(1);
    address treasury = address(2);

    address alice = address(3);
    address bob = address(4);
    address carol = address(5);

    address actor0 = address(10);
    address actor1 = address(11);
    address actor2 = address(12);
    address actor3 = address(13);

    function setUp() public virtual {
        ethUsdFeed = new MockPriceFeed(2000 * 10 ** 8);
        realEstateFeed = new MockPriceFeed(100);
        inflationFeed = new MockPriceFeed(500);

        vm.startPrank(owner);

        token = new JesordToken(
            address(ethUsdFeed),
            address(realEstateFeed),
            address(inflationFeed),
            treasury,
            address(6), // teamWallet
            address(7), // ecosystemWallet
            address(8), // angelWallet
            address(9) // reserveWallet
        );

        registry = new RealEstateRegistry(address(token), treasury);
        token.setRealEstateRegistry(address(registry));

        registry.verifyKyc(address(10), 3, "NG");
        registry.verifyKyc(address(11), 3, "NG");
        registry.verifyKyc(address(12), 3, "NG");
        registry.verifyKyc(address(13), 3, "NG");

        vm.stopPrank();
    }
}
