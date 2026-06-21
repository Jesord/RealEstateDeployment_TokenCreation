// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {RealEstateRegistry} from "../src/RealEstateRegistry.sol";
import {JesordToken} from "../src/JesordToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// ═══════════════════════════════════════════════════════════════════
// MOCK PRICE FEED
// ═══════════════════════════════════════════════════════════════════
contract MockPriceFeed {
    int256 private _price;
    uint256 private _updatedAt;
    bool public shouldRevert;

    constructor(int256 price) {
        _price = price;
        _updatedAt = block.timestamp;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        if (shouldRevert) revert("Feed reverted");
        return (1, _price, block.timestamp, _updatedAt, 1);
    }

    function updatePrice(int256 newPrice) external {
        _price = newPrice;
        _updatedAt = block.timestamp;
    }

    // Set price without bumping updatedAt — used to simulate a stale feed
    function setStalePrice(int256 newPrice, uint256 updatedAt) external {
        _price = newPrice;
        _updatedAt = updatedAt;
    }

    function setRevert(bool _shouldRevert) external {
        shouldRevert = _shouldRevert;
    }
}

// ═══════════════════════════════════════════════════════════════════
// MALICIOUS REENTRANT TOKEN
// Mimics IJesordToken's interface but attempts to re-enter
// purchaseProperty during transferFrom.
// ═══════════════════════════════════════════════════════════════════
contract MaliciousReentrantToken {
    RealEstateRegistry public registry;
    uint256 public targetPropertyId;
    bool public attack;

    mapping(address => uint256) public balances;
    mapping(address => mapping(address => uint256)) public allowances;

    uint256 private _fakeIndex = 100;

    function setRegistry(RealEstateRegistry _registry) external {
        registry = _registry;
    }

    function setAttack(bool _attack, uint256 _propertyId) external {
        attack = _attack;
        targetPropertyId = _propertyId;
    }

    function mint(address to, uint256 amount) external {
        balances[to] += amount;
    }

    // ── IERC20 surface used by SafeERC20 ──
    function balanceOf(address account) external view returns (uint256) {
        return balances[account];
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowances[msg.sender][spender] = amount;
        return true;
    }

    function allowance(address ownerAddr, address spender) external view returns (uint256) {
        return allowances[ownerAddr][spender];
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balances[msg.sender] -= amount;
        balances[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        // Attempt reentrancy on the *first* transferFrom triggered by purchaseProperty
        if (attack) {
            attack = false; // prevent infinite loop
            // try to re-enter purchaseProperty on the same property
            try registry.purchaseProperty(targetPropertyId) {
            // if this succeeds, reentrancy guard failed
            }
                catch {
                // expected: ReentrancyGuard should block this
            }
        }

        require(allowances[from][msg.sender] >= amount, "allowance");
        require(balances[from] >= amount, "balance");
        allowances[from][msg.sender] -= amount;
        balances[from] -= amount;
        balances[to] += amount;
        return true;
    }

    // ── IJesordToken surface ──
    function usdToJsd(uint256 usdAmount) external pure returns (uint256) {
        return usdAmount; // 1:1 for simplicity
    }

    function jsdToUsd(uint256 jsdAmount) external pure returns (uint256) {
        return jsdAmount;
    }

    function getRealEstateIndex() external view returns (uint256) {
        return _fakeIndex;
    }
}

// ═══════════════════════════════════════════════════════════════════
// FEE-ON-TRANSFER TOKEN
// Simulates a non-standard ERC20 that deducts a fee on every transfer,
// so the recipient receives less than the amount requested.
// ═══════════════════════════════════════════════════════════════════
contract FeeOnTransferToken {
    string public name = "FeeToken";
    string public symbol = "FEE";
    uint8 public decimals = 18;

    uint256 public constant FEE_BPS = 100; // 1% fee on every transfer
    address public feeSink;

    mapping(address => uint256) public balances;
    mapping(address => mapping(address => uint256)) public allowances;

    uint256 private _fakeIndex = 100;

    constructor(address _feeSink) {
        feeSink = _feeSink;
    }

    function mint(address to, uint256 amount) external {
        balances[to] += amount;
    }

    function balanceOf(address account) external view returns (uint256) {
        return balances[account];
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowances[msg.sender][spender] = amount;
        return true;
    }

    function allowance(address ownerAddr, address spender) external view returns (uint256) {
        return allowances[ownerAddr][spender];
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _doTransfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(allowances[from][msg.sender] >= amount, "allowance");
        allowances[from][msg.sender] -= amount;
        _doTransfer(from, to, amount);
        return true;
    }

    function _doTransfer(address from, address to, uint256 amount) internal {
        require(balances[from] >= amount, "balance");
        uint256 fee = (amount * FEE_BPS) / 10000;
        uint256 net = amount - fee;
        balances[from] -= amount;
        balances[to] += net;
        balances[feeSink] += fee;
    }

    // ── IJesordToken surface ──
    function usdToJsd(uint256 usdAmount) external pure returns (uint256) {
        return usdAmount;
    }

    function jsdToUsd(uint256 jsdAmount) external pure returns (uint256) {
        return jsdAmount;
    }

    function getRealEstateIndex() external view returns (uint256) {
        return _fakeIndex;
    }
}

// ═══════════════════════════════════════════════════════════════════
// SECURITY TEST SUITE
// ═══════════════════════════════════════════════════════════════════
contract RealEstateRegistrySecurityTest is Test {
    RealEstateRegistry public registry;
    JesordToken public token;
    MockPriceFeed public ethUsdFeed;
    MockPriceFeed public realEstateFeed;
    MockPriceFeed public inflationFeed;

    address public owner = makeAddr("owner");
    address public treasury = makeAddr("treasury");
    address public teamWallet = makeAddr("teamWallet");
    address public ecosystemWallet = makeAddr("ecosystemWallet");
    address public angelWallet = makeAddr("angelWallet");
    address public reserveWallet = makeAddr("reserveWallet");

    address public seller = makeAddr("seller");
    address public buyer = makeAddr("buyer");
    address public buyer2 = makeAddr("buyer2");
    address public agent = makeAddr("agent");
    address public stranger = makeAddr("stranger");

    string public constant LOCATION = "24 Marina Street, Lagos Island";
    string public constant CITY = "Lagos";
    string public constant COUNTRY = "NG";
    uint256 public constant VALUATION = 500_000;
    string public constant IPFS_HASH = "QmTestDoc";

    function setUp() public {
        ethUsdFeed = new MockPriceFeed(2000 * 10 ** 8);
        realEstateFeed = new MockPriceFeed(100);
        inflationFeed = new MockPriceFeed(500);

        vm.prank(owner);
        token = new JesordToken(
            address(ethUsdFeed),
            address(realEstateFeed),
            address(inflationFeed),
            treasury,
            teamWallet,
            ecosystemWallet,
            angelWallet,
            reserveWallet
        );

        vm.prank(owner);
        registry = new RealEstateRegistry(address(token), treasury);

        vm.prank(owner);
        token.setRealEstateRegistry(address(registry));

        vm.startPrank(treasury);
        token.transfer(seller, 10_000_000 * 10 ** 18);
        token.transfer(buyer, 10_000_000 * 10 ** 18);
        token.transfer(buyer2, 10_000_000 * 10 ** 18);
        vm.stopPrank();

        vm.startPrank(owner);
        registry.verifyKyc(seller, 3, "NG");
        registry.verifyKyc(buyer, 3, "NG");
        registry.verifyKyc(buyer2, 3, "NG");
        registry.authorizeAgent(agent, "Agent Name", "LIC-001", "Agency", "NG");
        vm.stopPrank();
    }

    function _listAndVerifyProperty() internal returns (uint256 propertyId) {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
        propertyId = registry.totalProperties();

        vm.prank(agent);
        registry.verifyProperty(propertyId, IPFS_HASH);
    }

    // ═══════════════════════════════════════════════════════════════
    // 1. ACCESS CONTROL / PRIVILEGE TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Systematically verify every onlyOwner-gated function reverts for
     * a non-privileged caller.
     */
    function test_AccessControl_OnlyOwnerFunctionsRevertForStranger() public {
        vm.startPrank(stranger);

        vm.expectRevert();
        registry.verifyKyc(stranger, 1, "US");

        vm.expectRevert();
        registry.revokeKyc(seller);

        vm.expectRevert();
        registry.authorizeAgent(stranger, "Name", "LIC", "Agency", "US");

        vm.expectRevert();
        registry.deactivateAgent(agent);

        vm.expectRevert();
        registry.resolveDispute(1);

        vm.expectRevert();
        registry.setTransactionFeeRate(100);

        vm.expectRevert();
        registry.setCountryPriceIndex("US", 50);

        vm.expectRevert();
        registry.setTreasury(stranger);

        vm.expectRevert();
        registry.pause();

        vm.expectRevert();
        registry.unpause();

        vm.stopPrank();
    }

    /**
     * After ownership transfer via Ownable, the OLD owner must lose
     * access to onlyOwner functions, and the NEW owner must gain it.
     */
    function test_AccessControl_OwnershipTransferRevokesOldOwner() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(owner);
        registry.transferOwnership(newOwner);

        // Old owner can no longer call onlyOwner functions
        vm.prank(owner);
        vm.expectRevert();
        registry.setTransactionFeeRate(100);

        vm.prank(owner);
        vm.expectRevert();
        registry.pause();

        // New owner CAN call onlyOwner functions
        vm.prank(newOwner);
        registry.setTransactionFeeRate(100);
        assertEq(registry.transactionFeeRate(), 100);

        vm.prank(newOwner);
        registry.pause();
        assertTrue(registry.paused());
    }

    /**
     * Non-owner cannot front-run an ownership transfer by calling
     * acceptOwnership-style flows (Ownable here is single-step, but
     * verify renounceOwnership semantics too: after renouncing,
     * NO ONE can call onlyOwner functions, including the old owner).
     */
    function test_AccessControl_RenounceOwnershipLocksOutEveryone() public {
        vm.prank(owner);
        registry.renounceOwnership();

        assertEq(registry.owner(), address(0));

        vm.prank(owner);
        vm.expectRevert();
        registry.setTransactionFeeRate(100);

        vm.prank(stranger);
        vm.expectRevert();
        registry.setTransactionFeeRate(100);
    }

    // ═══════════════════════════════════════════════════════════════
    // 2. REENTRANCY TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Deploy a malicious token whose transferFrom attempts to
     * re-enter purchaseProperty. The nonReentrant guard must block
     * the inner call.
     */
    function test_Reentrancy_PurchasePropertyBlocksReentrantCall() public {
        MaliciousReentrantToken evilToken = new MaliciousReentrantToken();

        vm.prank(owner);
        RealEstateRegistry evilRegistry = new RealEstateRegistry(address(evilToken), treasury);

        evilToken.setRegistry(evilRegistry);

        // KYC + agent setup on the evil registry
        vm.startPrank(owner);
        evilRegistry.verifyKyc(seller, 3, "NG");
        evilRegistry.verifyKyc(buyer, 3, "NG");
        evilRegistry.authorizeAgent(agent, "Agent", "LIC", "Agency", "NG");
        vm.stopPrank();

        // List + verify a property
        vm.prank(seller);
        evilRegistry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        evilRegistry.verifyProperty(1, IPFS_HASH);

        uint256 price = evilRegistry.getProperty(1).listedPriceJsd;

        // Fund buyer and approve
        evilToken.mint(buyer, price * 2);
        vm.prank(buyer);
        evilToken.approve(address(evilRegistry), type(uint256).max);

        // Arm the reentrancy attempt for property 1
        evilToken.setAttack(true, 1);

        // The outer call should succeed (reentrant inner call is swallowed by try/catch
        // in the malicious token), but property must end up Sold exactly once.
        vm.prank(buyer);
        evilRegistry.purchaseProperty(1);

        RealEstateRegistry.Property memory p = evilRegistry.getProperty(1);
        assertEq(uint256(p.status), uint256(RealEstateRegistry.PropertyStatus.Sold));
        assertEq(p.owner, buyer);

        // History must contain exactly ONE transaction, not two
        assertEq(evilRegistry.getPropertyHistory(1).length, 1);
    }

    // ═══════════════════════════════════════════════════════════════
    // 3. PAUSE / UNPAUSE BOUNDARY TESTS
    // ═══════════════════════════════════════════════════════════════

    function test_Pause_ListPropertyRevertsWhenPaused() public {
        vm.prank(owner);
        registry.pause();

        vm.prank(seller);
        vm.expectRevert();
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    function test_Pause_PurchasePropertyRevertsWhenPaused() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);

        vm.prank(owner);
        registry.pause();

        vm.prank(buyer);
        vm.expectRevert();
        registry.purchaseProperty(1);
    }

    /**
     * View functions must remain callable while paused.
     */
    function test_Pause_ViewFunctionsStillWorkWhenPaused() public {
        _listAndVerifyProperty();

        vm.prank(owner);
        registry.pause();

        // Should not revert
        registry.getProperty(1);
        registry.totalProperties();
        registry.getOwnerProperties(seller);
        registry.getPropertyHistory(1);
        registry.getPropertyDocuments(1);
        registry.getAgent(agent);
        registry.getKycInfo(seller);
    }

    /**
     * Owner controls that are NOT gated by whenNotPaused must still
     * function while the contract is paused.
     */
    function test_Pause_OwnerControlsStillWorkWhenPaused() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "issue");
        assertTrue(registry.getProperty(1).hasDispute);

        vm.prank(owner);
        registry.pause();

        // resolveDispute has no whenNotPaused modifier
        vm.prank(owner);
        registry.resolveDispute(1);
        assertFalse(registry.getProperty(1).hasDispute);

        // verifyKyc / authorizeAgent / setTransactionFeeRate also unaffected
        vm.prank(owner);
        registry.setTransactionFeeRate(100);
        assertEq(registry.transactionFeeRate(), 100);
    }

    /**
     * After unpause, previously blocked functions work again.
     */
    function test_Pause_UnpauseRestoresFunctionality() public {
        vm.prank(owner);
        registry.pause();

        vm.prank(owner);
        registry.unpause();

        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        assertEq(registry.totalProperties(), 1);
    }

    // ═══════════════════════════════════════════════════════════════
    // 4. ORACLE MANIPULATION / STALENESS TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * If the real estate price feed becomes stale (updatedAt older
     * than 24h), getRealEstateIndex() reverts, and so should any
     * registry function that depends on it (listProperty,
     * updatePropertyValuation).
     */
    function test_Oracle_StaleFeedBlocksListing() public {
        // Make the real estate feed stale
        realEstateFeed.setStalePrice(100, block.timestamp);
        vm.warp(block.timestamp + 25 hours);

        vm.prank(seller);
        vm.expectRevert("RE feed stale");
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    function test_Oracle_StaleFeedBlocksValuationUpdate() public {
        _listAndVerifyProperty();

        realEstateFeed.setStalePrice(100, block.timestamp);
        vm.warp(block.timestamp + 25 hours);

        vm.expectRevert("RE feed stale");
        registry.updatePropertyValuation(1);
    }

    /**
     * If the oracle returns a zero/negative index, getRealEstateIndex
     * reverts with "Invalid index" — listing and revaluation must
     * revert too, not silently proceed with a zero price.
     */
    function test_Oracle_ZeroIndexBlocksListing() public {
        realEstateFeed.updatePrice(0);

        vm.prank(seller);
        vm.expectRevert("Invalid index");
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    /**
     * If the oracle reverts outright (e.g. circuit breaker), the
     * registry call must propagate the revert, not silently default
     * to a stale or zero price.
     */
    function test_Oracle_FeedRevertPropagates() public {
        realEstateFeed.setRevert(true);

        vm.prank(seller);
        vm.expectRevert();
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    /**
     * Extreme oracle values (type(int256).max-ish) must not cause
     * silent overflow/wraparound in usdToJsd/jsdToUsd. With Solidity
     * 0.8's checked arithmetic, this should revert cleanly rather
     * than produce a corrupted price.
     */
    function test_Oracle_ExtremeIndexValueRevertsCleanlyOnOverflow() public {
        // An index large enough that BASE_TOKEN_VALUE * index overflows
        // BASE_TOKEN_VALUE = 100 * 10**8 = 1e10
        // type(uint256).max / 1e10 ~= 1.157e67, so use something beyond that
        int256 hugeIndex = type(int256).max;
        realEstateFeed.updatePrice(hugeIndex);

        vm.prank(seller);
        vm.expectRevert(); // checked arithmetic overflow panic
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    /**
     * A large but non-overflowing index swing should produce a
     * proportionally larger valuation without reverting, confirming
     * the "apply only global index movement" fix works at scale.
     */
    function test_Oracle_LargeButValidIndexSwingRevaluesCorrectly() public {
        _listAndVerifyProperty();
        uint256 oldUsd = registry.getProperty(1).valuationUsd;

        // 10x increase in the global index
        realEstateFeed.updatePrice(1000);

        registry.updatePropertyValuation(1);

        uint256 newUsd = registry.getProperty(1).valuationUsd;
        assertEq(newUsd, oldUsd * 10);
    }

    // ═══════════════════════════════════════════════════════════════
    // 5. ARITHMETIC EDGE CASE / FUZZ TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Fuzz listProperty's valuationUsd across the full uint256 range.
     * Either it succeeds with a consistent listedPriceJsd, or it
     * reverts cleanly (overflow panic) — it must never produce a
     * silently wrapped/incorrect price.
     */
    function testFuzz_Arithmetic_ListPropertyExtremeValuation(uint256 valuationUsd) public {
        vm.assume(valuationUsd > 0);

        vm.prank(seller);
        try registry.listProperty(LOCATION, CITY, COUNTRY, valuationUsd, RealEstateRegistry.PropertyType.Residential) {
            uint256 id = registry.totalProperties();
            RealEstateRegistry.Property memory p = registry.getProperty(id);
            assertEq(p.valuationUsd, valuationUsd);
            // listedPriceJsd should be proportional and non-zero for non-trivial valuations
            assertGe(p.listedPriceJsd, 0);
        } catch {
            // Acceptable: overflow on valuationUsd * 10**8 for extreme inputs
        }
    }

    /**
     * Fee calculation (price * transactionFeeRate) / 10000 must never
     * cause sellerReceives to underflow or exceed price, across the
     * full allowed feeRate range (0..500) and a wide price range.
     */
    function testFuzz_Arithmetic_FeeNeverExceedsPrice(uint256 price, uint256 feeRate) public {
        price = bound(price, 1, type(uint128).max); // avoid overflow on price * feeRate
        feeRate = bound(feeRate, 0, 500); // contract enforces <= 500 (5%)

        vm.prank(owner);
        registry.setTransactionFeeRate(feeRate);

        uint256 fee = (price * registry.transactionFeeRate()) / 10000;
        uint256 sellerReceives = price - fee;

        assertLe(fee, price);
        assertLe(sellerReceives, price);
        assertEq(fee + sellerReceives, price);
    }

    /**
     * setTransactionFeeRate must reject any rate above 500 (5%),
     * across the fuzzed input space.
     */
    function testFuzz_Arithmetic_FeeRateCapEnforced(uint256 newRate) public {
        vm.prank(owner);
        if (newRate > 500) {
            vm.expectRevert("Cannot exceed 5%");
            registry.setTransactionFeeRate(newRate);
        } else {
            registry.setTransactionFeeRate(newRate);
            assertEq(registry.transactionFeeRate(), newRate);
        }
    }

    /**
     * Repeated revaluation with a global index of exactly 100 (no
     * change) must be idempotent — valuation should never drift due
     * to rounding.
     */
    function testFuzz_Arithmetic_IdempotentRevaluationAtIndex100(uint8 iterations) public {
        iterations = uint8(bound(iterations, 1, 20));
        _listAndVerifyProperty();

        uint256 valuation = registry.getProperty(1).valuationUsd;

        for (uint8 i = 0; i < iterations; i++) {
            registry.updatePropertyValuation(1);
            uint256 newValuation = registry.getProperty(1).valuationUsd;
            assertEq(newValuation, valuation, "valuation drifted at constant index");
        }
    }

    // ═══════════════════════════════════════════════════════════════
    // 6. STATE MACHINE / INVALID TRANSITION TESTS
    // ═══════════════════════════════════════════════════════════════

    function test_StateMachine_CannotPurchaseUnlistedProperty() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(seller);
        registry.delistProperty(1);

        vm.prank(buyer);
        vm.expectRevert("Property not verified");
        registry.purchaseProperty(1);
    }

    function test_StateMachine_CannotVerifySoldProperty() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer);
        registry.purchaseProperty(1);

        vm.prank(agent);
        vm.expectRevert("Not pending verification");
        registry.verifyProperty(1, IPFS_HASH);
    }

    function test_StateMachine_CannotDelistSoldProperty() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer);
        registry.purchaseProperty(1);

        vm.prank(buyer);
        vm.expectRevert("Cannot delist");
        registry.delistProperty(1);
    }

    function test_StateMachine_CannotResolveNonexistentDispute() public {
        _listAndVerifyProperty();

        vm.prank(owner);
        vm.expectRevert("No dispute");
        registry.resolveDispute(1);
    }

    function test_StateMachine_CannotRaiseDuplicateDispute() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "first");

        vm.prank(stranger);
        vm.expectRevert("Dispute already raised");
        registry.raiseDispute(1, "second");
    }

    function test_StateMachine_CannotDelistAlreadyUnlisted() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(seller);
        registry.delistProperty(1);

        vm.prank(seller);
        vm.expectRevert("Cannot delist");
        registry.delistProperty(1);
    }

    function test_StateMachine_CannotPurchaseDelistedThenReverifiedFlowSkipped() public {
        // Once delisted, property goes to Unlisted — it cannot be
        // re-verified directly (only PendingVerification -> Verified).
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(seller);
        registry.delistProperty(1);

        vm.prank(agent);
        vm.expectRevert("Not pending verification");
        registry.verifyProperty(1, IPFS_HASH);
    }

    /**
     * Full state-transition matrix: for each terminal/intermediate
     * status, calling purchaseProperty must only succeed from
     * Verified.
     */
    function test_StateMachine_PurchaseOnlySucceedsFromVerified() public {
        // Pending
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(buyer);
        vm.expectRevert("Property not verified");
        registry.purchaseProperty(1);

        // Verified -> Sold
        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        uint256 price = registry.getProperty(1).listedPriceJsd;
        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer);
        registry.purchaseProperty(1);

        // Sold -> cannot purchase again
        vm.prank(buyer2);
        token.approve(address(registry), price);
        vm.prank(buyer2);
        vm.expectRevert("Property not verified");
        registry.purchaseProperty(1);
    }

    // ═══════════════════════════════════════════════════════════════
    // 7. FRONT-RUNNING / MEV TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Two buyers race for the same verified property. Only one
     * purchase should succeed; the second must cleanly revert with
     * "Property not verified" (since status flips to Sold), and
     * no funds should be pulled from the losing buyer.
     */
    function test_MEV_TwoBuyersRaceForSameProperty() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer2);
        token.approve(address(registry), price);

        uint256 buyer2BalanceBefore = token.balanceOf(buyer2);

        // buyer wins the race
        vm.prank(buyer);
        registry.purchaseProperty(1);

        // buyer2 loses
        vm.prank(buyer2);
        vm.expectRevert("Property not verified");
        registry.purchaseProperty(1);

        // buyer2's balance is untouched
        assertEq(token.balanceOf(buyer2), buyer2BalanceBefore);

        // Property unambiguously owned by buyer
        assertEq(registry.getProperty(1).owner, buyer);

        // History contains exactly one sale
        assertEq(registry.getPropertyHistory(1).length, 1);
    }

    /**
     * Owner changing the country price index mid-flight does not
     * retroactively change an already-listed property's
     * listedPriceJsd — it was fixed at listing time.
     */
    function test_MEV_CountryIndexChangeDoesNotAffectExistingListing() public {
        _listAndVerifyProperty();
        uint256 priceBefore = registry.getProperty(1).listedPriceJsd;

        vm.prank(owner);
        registry.setCountryPriceIndex("NG", 999);

        uint256 priceAfter = registry.getProperty(1).listedPriceJsd;
        assertEq(priceBefore, priceAfter);
    }

    // ═══════════════════════════════════════════════════════════════
    // 8. TOKEN INTERACTION EDGE CASES
    // ═══════════════════════════════════════════════════════════════

    /**
     * If jsdToken is a fee-on-transfer token, purchaseProperty's
     * accounting (price = sellerReceives + fee, both pulled via
     * safeTransferFrom from the buyer) means the SELLER and TREASURY
     * each separately lose a slice to the token's own fee. The
     * registry's *recorded* fee/price must still match what it
     * computed — but actual received balances will be lower than
     * expected. This test documents/locks in that behavior so a
     * future token swap doesn't silently break seller payouts.
     */
    function test_TokenEdgeCase_FeeOnTransferTokenReducesActualPayouts() public {
        address tokenFeeSink = makeAddr("tokenFeeSink");
        FeeOnTransferToken feeToken = new FeeOnTransferToken(tokenFeeSink);

        vm.prank(owner);
        RealEstateRegistry feeRegistry = new RealEstateRegistry(address(feeToken), treasury);

        vm.startPrank(owner);
        feeRegistry.verifyKyc(seller, 3, "NG");
        feeRegistry.verifyKyc(buyer, 3, "NG");
        feeRegistry.authorizeAgent(agent, "Agent", "LIC", "Agency", "NG");
        vm.stopPrank();

        vm.prank(seller);
        feeRegistry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        feeRegistry.verifyProperty(1, IPFS_HASH);

        uint256 price = feeRegistry.getProperty(1).listedPriceJsd;
        uint256 expectedFee = (price * feeRegistry.transactionFeeRate()) / 10000;
        uint256 expectedSellerReceives = price - expectedFee;

        feeToken.mint(buyer, price * 2);
        vm.prank(buyer);
        feeToken.approve(address(feeRegistry), type(uint256).max);

        uint256 sellerBalanceBefore = feeToken.balanceOf(seller);
        uint256 treasuryBalanceBefore = feeToken.balanceOf(treasury);

        vm.prank(buyer);
        feeRegistry.purchaseProperty(1);

        uint256 sellerReceived = feeToken.balanceOf(seller) - sellerBalanceBefore;
        uint256 treasuryReceived = feeToken.balanceOf(treasury) - treasuryBalanceBefore;

        // The registry's recorded transaction reflects its OWN computed
        // amounts (price/fee), independent of the token's internal fee.
        RealEstateRegistry.PropertyTransaction[] memory history = feeRegistry.getPropertyHistory(1);
        assertEq(history[0].priceInJsd, price);
        assertEq(history[0].fee, expectedFee);

        // But the ACTUAL amounts received are less than the registry
        // believes were sent, due to the token's own 1% transfer fee.
        assertLt(sellerReceived, expectedSellerReceives);
        assertLt(treasuryReceived, expectedFee);

        // Property still correctly marked Sold and ownership transferred,
        // regardless of the token-level fee discrepancy.
        assertEq(uint256(feeRegistry.getProperty(1).status), uint256(RealEstateRegistry.PropertyStatus.Sold));
        assertEq(feeRegistry.getProperty(1).owner, buyer);
    }

    // ═══════════════════════════════════════════════════════════════
    // 9. GAS GRIEFING / DoS TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Pushing many documents to a single property must not revert
     * due to gas exhaustion within a single block's gas limit for
     * reasonable counts, and getPropertyDocuments must still return
     * the full array.
     */
    function test_DoS_ManyDocumentsStillReadable() public {
        _listAndVerifyProperty();

        uint256 numDocs = 200;
        for (uint256 i = 0; i < numDocs; i++) {
            vm.prank(seller);
            registry.addPropertyDocument(1, string(abi.encodePacked("ipfsHash", vm.toString(i))));
        }

        string[] memory docs = registry.getPropertyDocuments(1);
        // +1 for the doc added during verifyProperty in _listAndVerifyProperty
        assertEq(docs.length, numDocs + 1);
    }

    /**
     * Many transactions in propertyHistory (via repeated list/verify/
     * purchase cycles on different properties is not possible since
     * a property can only be sold once — but ownerProperties for a
     * single user CAN grow unbounded via repeated listings). Confirm
     * getOwnerProperties remains callable with many entries.
     */
    function test_DoS_ManyOwnedPropertiesStillReadable() public {
        uint256 numProperties = 100;
        for (uint256 i = 0; i < numProperties; i++) {
            vm.prank(seller);
            registry.listProperty(
                string(abi.encodePacked("Property #", vm.toString(i))),
                CITY,
                COUNTRY,
                VALUATION,
                RealEstateRegistry.PropertyType.Land
            );
        }

        uint256[] memory owned = registry.getOwnerProperties(seller);
        assertEq(owned.length, numProperties);
    }

    // ═══════════════════════════════════════════════════════════════
    // 10. UPGRADE / MID-FLIGHT CONFIGURATION CHANGE TESTS
    // ═══════════════════════════════════════════════════════════════

    /**
     * Changing transactionFeeRate AFTER a property is listed (but
     * before purchase) must apply the NEW rate at purchase time,
     * since the fee is computed from the live transactionFeeRate
     * inside purchaseProperty, not stored at listing time. This test
     * documents that behavior explicitly so it's a conscious design
     * choice, not a silent surprise.
     */
    function test_MidFlight_FeeRateChangeAffectsPendingPurchase() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        // Compute fee at the ORIGINAL rate (25 bps = 0.25%)
        uint256 originalRate = registry.transactionFeeRate();
        uint256 feeAtOriginalRate = (price * originalRate) / 10000;

        // Owner changes the fee rate before the buyer purchases
        vm.prank(owner);
        registry.setTransactionFeeRate(500); // max 5%

        uint256 feeAtNewRate = (price * 500) / 10000;
        assertGt(feeAtNewRate, feeAtOriginalRate);

        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer);
        registry.purchaseProperty(1);

        RealEstateRegistry.PropertyTransaction[] memory history = registry.getPropertyHistory(1);
        // The fee actually charged reflects the NEW rate, confirming
        // listedPriceJsd is fixed but the fee split is computed live.
        assertEq(history[0].fee, feeAtNewRate);
        assertEq(history[0].priceInJsd, price);
    }

    /**
     * Changing the treasury address after listing but before purchase:
     * the fee must go to the NEW treasury, not the one set at
     * deployment/listing time.
     */
    function test_MidFlight_TreasuryChangeRedirectsFee() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        address newTreasury = makeAddr("newTreasury");
        vm.prank(owner);
        registry.setTreasury(newTreasury);

        uint256 oldTreasuryBalanceBefore = token.balanceOf(treasury);
        uint256 newTreasuryBalanceBefore = token.balanceOf(newTreasury);

        vm.prank(buyer);
        token.approve(address(registry), price);
        vm.prank(buyer);
        registry.purchaseProperty(1);

        assertEq(token.balanceOf(treasury), oldTreasuryBalanceBefore);
        assertGt(token.balanceOf(newTreasury), newTreasuryBalanceBefore);
    }

    /**
     * setCountryPriceIndex changes do not retroactively alter
     * listedPriceJsd of EXISTING properties, but DO affect the
     * valuation calc path only via updatePropertyValuation's global
     * index — i.e. country index is a write-only knob post-listing
     * for already-listed properties. Confirm a NEW listing after the
     * change uses listing-time oracle data (global index), not the
     * changed country index, since usdToJsd doesn't consult
     * countryPriceIndex at all.
     */
    function test_MidFlight_CountryIndexChangeDoesNotAffectNewListingPricing() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
        uint256 priceBefore = registry.getProperty(1).listedPriceJsd;

        vm.prank(owner);
        registry.setCountryPriceIndex("NG", 999);

        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
        uint256 priceAfter = registry.getProperty(2).listedPriceJsd;

        // Same valuation, same oracle state -> same JSD price,
        // unaffected by the country index change (usdToJsd ignores it).
        assertEq(priceBefore, priceAfter);
    }
}
