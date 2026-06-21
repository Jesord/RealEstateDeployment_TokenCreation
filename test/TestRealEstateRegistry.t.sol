// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {console} from "forge-std/console.sol";
import {RealEstateRegistry} from "../src/RealEstateRegistry.sol";
import {JesordToken} from "../src/JesordToken.sol";

// ═══════════════════════════════════════════════════════════════════
// MOCK PRICE FEED FOR TESTING
// ═══════════════════════════════════════════════════════════════════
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

// ═══════════════════════════════════════════════════════════════════
// REAL ESTATE REGISTRY TEST SUITE
// ═══════════════════════════════════════════════════════════════════
contract RealEstateRegistryTest is Test {
    // ──────────────────────────────────────────────────────
    // STATE VARIABLES
    // ──────────────────────────────────────────────────────
    RealEstateRegistry public registry;
    JesordToken public token;
    MockPriceFeed public ethUsdFeed;
    MockPriceFeed public realEstateFeed;
    MockPriceFeed public inflationFeed;

    // Test addresses with clear roles
    address public owner = makeAddr("owner");
    address public treasury = makeAddr("treasury");
    address public teamWallet = makeAddr("teamWallet");
    address public ecosystemWallet = makeAddr("ecosystemWallet");
    address public angelWallet = makeAddr("angelWallet");
    address public reserveWallet = makeAddr("reserveWallet");

    // Real estate ecosystem actors
    address public seller = makeAddr("seller");
    address public buyer = makeAddr("buyer");
    address public buyer2 = makeAddr("buyer2");
    address public agent = makeAddr("agent");
    address public agent2 = makeAddr("agent2");
    address public stranger = makeAddr("stranger");

    // ──────────────────────────────────────────────────────
    // CONSTANTS FOR TESTING
    // ──────────────────────────────────────────────────────
    string public constant LOCATION = "24 Marina Street, Lagos Island";
    string public constant CITY = "Lagos";
    string public constant COUNTRY = "NG";
    uint256 public constant VALUATION = 500_000; // $500,000
    string public constant IPFS_HASH = "QmTestPropertyDoc123456789ABC";

    // ──────────────────────────────────────────────────────
    // SETUP - Runs Before Every Test
    // ──────────────────────────────────────────────────────
    /**
     * @notice Creates fresh token and registry, links them together
     * Each test gets the same initial state
     */
    function setUp() public {
        // Deploy mock price feeds
        ethUsdFeed = new MockPriceFeed(2000 * 10 ** 8);
        realEstateFeed = new MockPriceFeed(100);
        inflationFeed = new MockPriceFeed(500);

        // Deploy JesordToken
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

        // Deploy RealEstateRegistry with token
        vm.prank(owner);
        registry = new RealEstateRegistry(address(token), treasury);

        // Link registry to token for fee exemption
        vm.prank(owner);
        token.setRealEstateRegistry(address(registry));

        // Fund seller and buyer with JSD tokens
        vm.startPrank(treasury);
        token.transfer(seller, 10_000_000 * 10 ** 18);
        token.transfer(buyer, 10_000_000 * 10 ** 18);
        token.transfer(buyer2, 10_000_000 * 10 ** 18);
        vm.stopPrank();

        // Give everyone ETH for gas
        vm.deal(seller, 10 ether);
        vm.deal(buyer, 10 ether);
        vm.deal(buyer2, 10 ether);
        vm.deal(agent, 10 ether);

        // KYC verify seller and buyers
        vm.startPrank(owner);
        registry.verifyKyc(seller, 3, "NG");
        registry.verifyKyc(buyer, 3, "NG");
        registry.verifyKyc(buyer2, 3, "NG");
        vm.stopPrank();

        // Authorize the primary agent
        vm.prank(owner);
        registry.authorizeAgent(agent, "Chukwu Adeyemi", "LIC-NG-2024-001", "Premium Properties Ltd", "NG");
    }

    // ═══════════════════════════════════════════════════════════════════
    // ✅ DEPLOYMENT & INITIALIZATION TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Registry Deployment Correct
     * WHAT: Checks token and treasury properly stored at deployment
     * WHY: Wrong addresses mean fees or payments go to wrong place
     * FAILS IF: Token or treasury address wrong
     */
    function test_RegistryDeployment() public view {
        assertEq(address(registry.jsdToken()), address(token));
        assertEq(registry.treasury(), treasury);
        assertEq(registry.owner(), owner);
    }

    /**
     * TEST: Country Price Indices Set On Deploy
     * WHAT: Checks default real estate market indices initialized
     * WHY: Used for property valuations in different countries
     * FAILS IF: Country indices missing or wrong
     */
    function test_CountryIndicesInitialized() public view {
        assertEq(registry.countryPriceIndex("US"), 100);
        assertEq(registry.countryPriceIndex("UK"), 95);
        assertEq(registry.countryPriceIndex("NG"), 40);
        assertEq(registry.countryPriceIndex("AE"), 110);
        assertEq(registry.countryPriceIndex("SG"), 120);
    }

    /**
     * TEST: KYC Transaction Limits Set
     * WHAT: Checks transaction limits per KYC level exist
     * WHY: Compliance requires limiting transaction amounts
     * FAILS IF: Limits missing
     */
    function test_KycTransactionLimitsSet() public view {
        assertGt(registry.kycTransactionLimits(1), 0);
        assertGt(registry.kycTransactionLimits(2), 0);
        assertGt(registry.kycTransactionLimits(3), 0);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🆔 KYC (Know Your Customer) TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Owner Can Verify KYC
     * WHAT: Checks owner can mark wallet as KYC verified
     * WHY: Only verified users can buy/sell properties
     * FAILS IF: KYC verification doesn't work
     */
    function test_OwnerVerifiesKyc() public {
        address newUser = makeAddr("newUser");

        vm.prank(owner);
        registry.verifyKyc(newUser, 2, "US");

        RealEstateRegistry.KycInfo memory info = registry.getKycInfo(newUser);
        assertTrue(info.verified);
        assertEq(info.level, 2);
        assertEq(info.jurisdiction, "US");
    }

    /**
     * TEST: Cannot Verify Invalid KYC Level
     * WHAT: Checks only levels 1, 2, or 3 accepted
     * WHY: Prevents invalid KYC data
     * FAILS IF: Invalid levels allowed
     */
    function test_RevertIf_InvalidKycLevel() public {
        address newUser = makeAddr("newUser");

        vm.prank(owner);
        vm.expectRevert("Invalid KYC level");
        registry.verifyKyc(newUser, 4, "US");
    }

    /**
     * TEST: Only Owner Can Verify KYC
     * WHAT: Checks non-owner cannot verify users
     * WHY: Prevents unauthorized KYC approval
     * FAILS IF: Anyone can KYC verify
     */
    function test_RevertIf_NonOwnerVerifiesKyc() public {
        address newUser = makeAddr("newUser");

        vm.prank(stranger);
        vm.expectRevert();
        registry.verifyKyc(newUser, 1, "US");
    }

    /**
     * TEST: Owner Can Revoke KYC
     * WHAT: Checks owner can remove someone's KYC status
     * WHY: Compliance may require deactivating suspicious accounts
     * FAILS IF: KYC cannot be revoked
     */
    function test_OwnerCanRevokeKyc() public {
        vm.prank(owner);
        registry.revokeKyc(seller);

        assertFalse(registry.getKycInfo(seller).verified);
    }

    /**
     * TEST: Unverified User Cannot List Property
     * WHAT: Checks KYC-less wallet rejected when listing
     * WHY: Properties must be listed by verified sellers
     * FAILS IF: KYC requirement bypassed
     */
    function test_RevertIf_UnverifiedUserListsProperty() public {
        address noKyc = makeAddr("noKyc");

        vm.prank(noKyc);
        vm.expectRevert("KYC required to list");
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 👨‍💼 AGENT MANAGEMENT TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Agent Authorization Stores Details
     * WHAT: Checks all agent information properly saved
     * WHY: Agent details used for deal tracking and reputation
     * FAILS IF: Agent data lost or corrupted
     */
    function test_AgentAuthorizationStoresDetails() public view {
        RealEstateRegistry.Agent memory a = registry.getAgent(agent);
        assertEq(a.name, "Chukwu Adeyemi");
        assertEq(a.licenseNumber, "LIC-NG-2024-001");
        assertEq(a.country, "NG");
        assertTrue(a.isActive);
        assertEq(a.totalVerified, 0);
    }

    /**
     * TEST: Agent Is Marked As Authorized
     * WHAT: Checks authorizedAgents mapping updated
     * WHY: Only authorized agents can verify properties
     * FAILS IF: Authorization doesn't register
     */
    function test_AgentMarkedAuthorized() public view {
        assertTrue(registry.authorizedAgents(agent));
    }

    /**
     * TEST: Only Owner Can Authorize Agents
     * WHAT: Checks non-owner cannot add agents
     * WHY: Prevents unauthorized agent registration
     * FAILS IF: Anyone can authorize agents
     */
    function test_RevertIf_NonOwnerAuthorizesAgent() public {
        address newAgent = makeAddr("newAgent");

        vm.prank(stranger);
        vm.expectRevert();
        registry.authorizeAgent(newAgent, "Bad Agent", "FAKE", "Fake Agency", "US");
    }

    /**
     * TEST: Owner Can Deactivate Agent
     * WHAT: Checks owner can remove agent's verification ability
     * WHY: Bad agents must be removed from platform
     * FAILS IF: Deactivation doesn't work
     */
    /**
     * TEST: Owner Can Deactivate Agent
     * WHAT: Checks owner can remove agent's verification ability
     * WHY: Bad agents must be removed from platform
     * FAILS IF: Deactivation doesn't work
     */
    function test_OwnerCanDeactivateAgent() public {
        vm.prank(owner);
        registry.authorizeAgent(agent, "Test Agent", "LIC-NG-2024-001", "Premium Properties Ltd", "NG");

        assertTrue(registry.authorizedAgents(agent));

        vm.prank(owner);
        registry.deactivateAgent(agent);

        assertFalse(registry.authorizedAgents(agent));
    }

    /**
     * TEST: Deactivated Agent Cannot Verify
     * WHAT: Checks deactivated agent's verify calls fail
     * WHY: Deactivated agents should have no power
     * FAILS IF: Deactivated agents can still verify
     */
    function test_RevertIf_DeactivatedAgentVerifies() public {
        // List property first
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        // Deactivate agent
        vm.prank(owner);
        registry.deactivateAgent(agent);

        // Try to verify with deactivated agent
        vm.prank(agent);
        vm.expectRevert("Agent is deactivated");
        registry.verifyProperty(1, IPFS_HASH);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🏠 PROPERTY LISTING TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: KYC Verified Seller Lists Property
     * WHAT: Checks property listing works for verified seller
     * WHY: Core functionality — users list properties
     * FAILS IF: Listing broken
     */
    function test_VerifiedSellerListsProperty() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        RealEstateRegistry.Property memory p = registry.getProperty(1);
        assertEq(p.owner, seller);
        assertEq(p.location, LOCATION);
        assertEq(p.valuationUsd, VALUATION);
        assertEq(uint256(p.status), uint256(RealEstateRegistry.PropertyStatus.PendingVerification));
    }

    /**
     * TEST: Cannot List Property With Zero Valuation
     * WHAT: Checks $0 valuations rejected
     * WHY: Prevents meaningless listings
     * FAILS IF: Zero valuations allowed
     */
    function test_RevertIf_ZeroValuationListed() public {
        vm.prank(seller);
        vm.expectRevert("Valuation must be > 0");
        registry.listProperty(LOCATION, CITY, COUNTRY, 0, RealEstateRegistry.PropertyType.Residential);
    }

    /**
     * TEST: Cannot List Without Location
     * WHAT: Checks location field is mandatory
     * WHY: Property must have address
     * FAILS IF: Empty location allowed
     */
    function test_RevertIf_EmptyLocationListed() public {
        vm.prank(seller);
        vm.expectRevert("Location required");
        registry.listProperty("", CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
    }

    /**
     * TEST: Property IDs Increment Correctly
     * WHAT: Checks each listing gets unique sequential ID
     * WHY: IDs must be unique and traceable
     * FAILS IF: ID generation broken
     */
    function test_PropertyIdIncrementsCorrectly() public {
        vm.startPrank(seller);
        registry.listProperty("Property 1", CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);
        registry.listProperty("Property 2", CITY, COUNTRY, 600_000, RealEstateRegistry.PropertyType.Commercial);
        vm.stopPrank();

        assertEq(registry.getProperty(1).propertyId, 1);
        assertEq(registry.getProperty(2).propertyId, 2);
    }

    /**
     * TEST: Seller's Property List Updates
     * WHAT: Checks ownerProperties mapping includes new listing
     * WHY: Users should be able to see their own properties
     * FAILS IF: Property list not updated
     */
    function test_SellerPropertyListUpdates() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        uint256[] memory owned = registry.getOwnerProperties(seller);
        assertEq(owned.length, 1);
        assertEq(owned[0], 1);
    }

    /**
     * TEST: Property Starts in Pending Status
     * WHAT: Checks new listing is PendingVerification
     * WHY: Prevents unverified properties from being purchased
     * FAILS IF: Properties start as Verified
     */
    function test_PropertyStartsPending() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        assertEq(
            uint256(registry.getProperty(1).status), uint256(RealEstateRegistry.PropertyStatus.PendingVerification)
        );
    }

    // ═══════════════════════════════════════════════════════════════════
    // ✔️ PROPERTY VERIFICATION TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Agent Verifies Property
     * WHAT: Checks agent can change status from Pending to Verified
     * WHY: Properties become purchasable only after verification
     * FAILS IF: Verification doesn't work
     */
    /**
     * TEST: Agent Verifies Property
     * WHAT: Checks agent can change status from Pending to Verified
     * WHY: Properties become purchasable only after verification
     * FAILS IF: Verification doesn't work
     */
    function test_AgentVerifiesProperty() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        RealEstateRegistry.Property memory p = registry.getProperty(1);
        assertEq(uint256(p.status), uint256(RealEstateRegistry.PropertyStatus.Verified));
        assertEq(uint256(p.status), uint256(RealEstateRegistry.PropertyStatus.Verified));
        assertEq(registry.propertyVerifiedBy(1), agent);
    }

    /**
     * TEST: Only Agents Can Verify
     * WHAT: Checks non-agent cannot verify properties
     * WHY: Verification authority restricted to licensed agents
     * FAILS IF: Anyone can verify
     */
    function test_RevertIf_NonAgentVerifies() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(stranger);
        vm.expectRevert("Not an authorized agent");
        registry.verifyProperty(1, IPFS_HASH);
    }

    /**
     * TEST: IPFS Document Hash Stored
     * WHAT: Checks verification documents saved on chain
     * WHY: Immutable proof of what was verified
     * FAILS IF: IPFS hashes lost
     */
    function test_VerificationDocumentStored() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        string[] memory docs = registry.getPropertyDocuments(1);
        assertEq(docs.length, 1);
        assertEq(docs[0], IPFS_HASH);
    }

    /**
     * TEST: Agent Deal Counter Increments
     * WHAT: Checks agent's totalDeals increases with each verification
     * WHY: Builds agent reputation/track record on chain
     * FAILS IF: Deal counting broken
     */
    function test_AgentDealCounterIncrements() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        assertEq(registry.getAgent(agent).totalVerified, 1);
    }

    /**
     * TEST: Cannot Verify Already Verified Property
     * WHAT: Checks verified property cannot be verified again
     * WHY: Prevents double verification and manipulation
     * FAILS IF: Multiple verifications allowed
     */
    function test_RevertIf_VerifyAlreadyVerified() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        vm.prank(agent);
        vm.expectRevert("Not pending verification");
        registry.verifyProperty(1, IPFS_HASH);
    }

    /**
     * TEST: Cannot Verify Non-Existent Property
     * WHAT: Checks verifying invalid property ID fails
     * WHY: Prevents fake property verification
     * FAILS IF: Non-existent properties can be verified
     */
    function test_RevertIf_VerifyNonExistentProperty() public {
        vm.prank(agent);
        vm.expectRevert("Property does not exist");
        registry.verifyProperty(999, IPFS_HASH);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 💳 PROPERTY PURCHASE TESTS (The Complete Flow)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * COMPLETE PURCHASE FLOW TEST
     * WHAT: Tests the entire property purchase pipeline
     * WHY: Core functionality that must work end-to-end
     * STEPS:
     *   1. Seller lists property
     *   2. Agent verifies it
     *   3. Buyer approves JSD spending
     *   4. Buyer purchases property
     *   5. Ownership transfers on chain
     * FAILS IF: Any step breaks
     */
    function test_CompletePropertyPurchaseFlow() public {
        // Step 1: Seller lists property
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        // Step 2: Agent verifies
        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        // Step 3: Buyer approves registry to spend JSD
        uint256 price = registry.getProperty(1).listedPriceJsd;
        vm.prank(buyer);
        token.approve(address(registry), price);

        // Step 4: Record balances before purchase
        uint256 sellerBefore = token.balanceOf(seller);
        uint256 treasuryBefore = token.balanceOf(treasury);
        uint256 buyerBefore = token.balanceOf(buyer);

        // Step 5: Buyer purchases
        vm.prank(buyer);
        registry.purchaseProperty(1);

        // Step 6: Verify outcome
        assertEq(registry.getProperty(1).owner, buyer);
        assertGt(token.balanceOf(seller), sellerBefore); // Seller got paid
        assertGt(token.balanceOf(treasury), treasuryBefore); // Treasury got fee
        assertLt(token.balanceOf(buyer), buyerBefore); // Buyer paid
    }

    /**
     * TEST: Property Marked Sold After Purchase
     * WHAT: Checks property status changes to Sold
     * WHY: Cannot buy same property twice
     * FAILS IF: Property can be sold twice
     */
    function test_PropertyMarkedSoldAfterPurchase() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);

        vm.prank(buyer);
        registry.purchaseProperty(1);

        assertEq(uint256(registry.getProperty(1).status), uint256(RealEstateRegistry.PropertyStatus.Sold));
    }

    /**
     * TEST: Sale Recorded in Property History
     * WHAT: Checks transaction recorded permanently
     * WHY: Immutable ledger of all ownership changes
     * FAILS IF: History not kept
     */
    function test_SaleRecordedInPropertyHistory() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);

        vm.prank(buyer);
        registry.purchaseProperty(1);

        RealEstateRegistry.PropertyTransaction[] memory history = registry.getPropertyHistory(1);

        assertEq(history.length, 1);
        assertEq(history[0].from, seller);
        assertEq(history[0].to, buyer);
        assertEq(history[0].priceInJsd, price);
    }

    /**
     * TEST: Buyer Added to Owner Properties List
     * WHAT: Checks buyer can see their newly purchased property
     * WHY: Users need to track their holdings
     * FAILS IF: Ownership mapping not updated
     */
    function test_BuyerAddedToOwnerProperties() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(buyer);
        token.approve(address(registry), price);

        vm.prank(buyer);
        registry.purchaseProperty(1);

        uint256[] memory owned = registry.getOwnerProperties(buyer);
        assertEq(owned.length, 1);
        assertEq(owned[0], 1);
    }

    /**
     * TEST: Cannot Buy Without KYC
     * WHAT: Checks unverified buyer rejected
     * WHY: Compliance requires KYC before transactions
     * FAILS IF: Unverified buyers can purchase
     */
    function test_RevertIf_BuyerNotKYCVerified() public {
        address noKycBuyer = makeAddr("noKycBuyer");
        vm.deal(noKycBuyer, 10 ether);
        vm.prank(treasury);
        token.transfer(noKycBuyer, 10_000_000 * 10 ** 18);

        _listAndVerifyProperty();

        vm.prank(noKycBuyer);
        vm.expectRevert("KYC required");
        registry.purchaseProperty(1);
    }

    /**
     * TEST: Cannot Buy Unverified Property
     * WHAT: Checks pending property cannot be purchased
     * WHY: Only agent-verified properties are legitimate
     * FAILS IF: Unverified properties can be bought
     */
    function test_RevertIf_PropertyNotVerified() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(buyer);
        vm.expectRevert("Property not verified");
        registry.purchaseProperty(1);
    }

    /**
     * TEST: Seller Cannot Buy Own Property
     * WHAT: Checks self-purchase blocked
     * WHY: Prevents seller from buying back their own property
     * FAILS IF: Self-purchase allowed
     */
    function test_RevertIf_SellerBuysOwnProperty() public {
        _listAndVerifyProperty();
        uint256 price = registry.getProperty(1).listedPriceJsd;

        vm.prank(seller);
        token.approve(address(registry), price);

        vm.prank(seller);
        vm.expectRevert("Cannot buy own property");
        registry.purchaseProperty(1);
    }

    /**
     * TEST: Cannot Buy Property Under Dispute
     * WHAT: Checks disputed property frozen from purchase
     * WHY: Protects against buying property with legal issues
     * FAILS IF: Disputed properties can be bought
     */
    function test_RevertIf_PropertyHasDispute() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "Boundary dispute with neighbor");

        uint256 price = registry.getProperty(1).listedPriceJsd;
        vm.prank(buyer);
        token.approve(address(registry), price);

        vm.prank(buyer);
        vm.expectRevert("Property has dispute");
        registry.purchaseProperty(1);
    }

    /**
     * TEST: Buyer Must Have Sufficient JSD
     * WHAT: Checks insufficient balance rejected
     * WHY: Cannot charge more than wallet holds
     * FAILS IF: Overspending allowed
     */
    function test_RevertIf_BuyerInsufficientBalance() public {
        _listAndVerifyProperty();

        address poorBuyer = makeAddr("poorBuyer");
        vm.prank(owner);
        registry.verifyKyc(poorBuyer, 3, "NG");

        vm.deal(poorBuyer, 1 ether);
        vm.prank(treasury);
        token.transfer(poorBuyer, 1000 * 10 ** 18); // Very little

        vm.prank(poorBuyer);
        vm.expectRevert("Insufficient JSD balance");
        registry.purchaseProperty(1);
    }

    /**
     * TEST: Buyer Respects KYC Transaction Limit
     * WHAT: Checks high-value purchases blocked for low KYC level
     * WHY: Compliance requires transaction amount limits
     * FAILS IF: KYC limits not enforced
     */
    function test_RevertIf_BuyerExceedsKYCLimit() public {
        // List ultra-expensive property
        vm.prank(owner);
        registry.verifyKyc(seller, 1, "NG"); // Level 1 has low limits

        vm.prank(seller);
        registry.listProperty(
            LOCATION,
            CITY,
            COUNTRY,
            10_000_000, // $10M
            RealEstateRegistry.PropertyType.Residential
        );

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);

        // Level 1 buyer cannot afford it
        address level1Buyer = makeAddr("level1Buyer");
        vm.prank(owner);
        registry.verifyKyc(level1Buyer, 1, "NG");

        vm.prank(treasury);
        token.transfer(level1Buyer, 100_000_000 * 10 ** 18); // Plenty JSD

        vm.prank(level1Buyer);
        token.approve(address(registry), type(uint256).max);

        vm.prank(level1Buyer);
        vm.expectRevert("Exceeds your KYC transaction limit");
        registry.purchaseProperty(1);
    }

    // ═══════════════════════════════════════════════════════════════════
    // ⚖️ DISPUTE SYSTEM TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Anyone Can Raise Dispute
     * WHAT: Checks any user can flag a property
     * WHY: Community can alert to legal issues
     * FAILS IF: Dispute raising blocked
     */
    function test_AnyoneCanRaiseDispute() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "Title deed is forged");

        assertTrue(registry.getProperty(1).hasDispute);
    }

    /**
     * TEST: Owner Can Resolve Dispute
     * WHAT: Checks owner can unfreeze property after resolution
     * WHY: Allows property trading after legal matter settled
     * FAILS IF: Disputes cannot be resolved
     */
    function test_OwnerCanResolveDispute() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "Legal issue");

        vm.prank(owner);
        registry.resolveDispute(1);

        assertFalse(registry.getProperty(1).hasDispute);
    }

    /**
     * TEST: Only Owner Can Resolve Dispute
     * WHAT: Checks non-owner cannot force resolution
     * WHY: Prevents unauthorized dispute clearance
     * FAILS IF: Anyone can resolve disputes
     */
    function test_RevertIf_NonOwnerResolvesDispute() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.raiseDispute(1, "Dispute");

        vm.prank(stranger);
        vm.expectRevert();
        registry.resolveDispute(1);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 📊 VALUATION UPDATE TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Property Valuation Updates from Oracle
     * WHAT: Checks USD value and JSD price update
     * WHY: Properties revalued as market conditions change
     * FAILS IF: Valuation updates broken
     */
    function test_PropertyValuationUpdates() public {
        _listAndVerifyProperty();

        uint256 oldValuation = registry.getProperty(1).valuationUsd;

        // Simulate market up 20%
        realEstateFeed.updatePrice(120);

        registry.updatePropertyValuation(1);

        uint256 newValuation = registry.getProperty(1).valuationUsd;
        assertGt(newValuation, oldValuation);
    }

    /**
     * TEST: Anyone Can Trigger Valuation Update
     * WHAT: Checks valuation can be refreshed by any caller
     * WHY: Keeps prices current automatically
     * FAILS IF: Only specific users can update
     */
    function test_AnyoneCanTriggerValuationUpdate() public {
        _listAndVerifyProperty();

        vm.prank(stranger);
        registry.updatePropertyValuation(1);

        // Should not revert
        assertGt(registry.getProperty(1).valuationUsd, 0);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 📝 PROPERTY DELIST TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Seller Can Delist Their Property
     * WHAT: Checks property can be removed from market
     * WHY: Sellers may change mind about selling
     * FAILS IF: Delisting doesn't work
     */
    function test_SellerCanDelistProperty() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(seller);
        registry.delistProperty(1);

        assertEq(uint256(registry.getProperty(1).status), uint256(RealEstateRegistry.PropertyStatus.Unlisted));
    }

    /**
     * TEST: Only Owner Can Delist
     * WHAT: Checks stranger cannot delist other's property
     * WHY: Prevents grief (removing others' listings)
     * FAILS IF: Anyone can delist
     */
    function test_RevertIf_NonOwnerDelists() public {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(stranger);
        vm.expectRevert("Not the owner");
        registry.delistProperty(1);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🎲 FUZZ TESTS (Random Testing)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * FUZZ TEST: List Property Any Valuation
     * WHAT: Tests property listing with random USD values
     * WHY: Ensures contract handles all property price ranges
     * BENEFIT: Finds edge cases in valuation handling
     * Runs: ~100 times with different random amounts
     */
    function testFuzz_ListPropertyAnyValuation(uint256 valuation) public {
        valuation = bound(valuation, 1, 1_000_000_000); // $1 to $1B

        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, valuation, RealEstateRegistry.PropertyType.Land);

        assertEq(registry.getProperty(1).valuationUsd, valuation);
    }

    /**
     * FUZZ TEST: Multiple Sellers List Properties
     * WHAT: Tests system with many concurrent properties
     * WHY: Ensures no issues with high property count
     * BENEFIT: Tests concurrent listing logic
     * Runs: ~100 times with different scenarios
     */
    function testFuzz_MultipleSellersListProperties(uint8 sellerCount) public {
        sellerCount = uint8(bound(sellerCount, 1, 10));

        for (uint8 i = 0; i < sellerCount; i++) {
            address testSeller = makeAddr(string(abi.encodePacked("seller", i)));
            vm.prank(owner);
            registry.verifyKyc(testSeller, 3, "NG");

            vm.prank(testSeller);
            registry.listProperty(
                LOCATION, CITY, COUNTRY, VALUATION + (i * 100_000), RealEstateRegistry.PropertyType.Residential
            );
        }

        assertEq(registry.totalProperties(), sellerCount);
    }

    // ═══════════════════════════════════════════════════════════════════
    // HELPER FUNCTIONS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * @notice Helper: List and verify a property
     * Used by many tests that need a ready-to-purchase property
     */
    function _listAndVerifyProperty() internal {
        vm.prank(seller);
        registry.listProperty(LOCATION, CITY, COUNTRY, VALUATION, RealEstateRegistry.PropertyType.Residential);

        vm.prank(agent);
        registry.verifyProperty(1, IPFS_HASH);
    }
}
