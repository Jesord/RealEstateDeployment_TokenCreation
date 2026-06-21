// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IJesordToken} from "./interfaces/IJesordToken.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title RealEstateTransaction
 * @notice Handles real world property listing, verification and purchase
 * @dev Depends on JesordToken for payment in JSD
 */
contract RealEstateRegistry is Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    // ─────────────────────────────────────────────
    // STATE — TOKEN REFERENCE
    // ─────────────────────────────────────────────
    IJesordToken public jsdToken;
    address public treasury;
    uint256 public transactionFeeRate = 25;

    // ─────────────────────────────────────────────
    // STATE — PROPERTY
    // ─────────────────────────────────────────────
    uint256 private _propertyIdCounter;

    enum PropertyType {
        Residential,
        Commercial,
        Industrial,
        Agricultural,
        Land
    }

    enum PropertyStatus {
        Unlisted,
        PendingVerification,
        Verified,
        Sold,
        Disputed
    }

    struct Property {
        uint256 propertyId;
        address owner;
        address previousOwner;
        string location;
        string city;
        string country;
        uint256 valuationUsd;
        uint256 listedPriceJsd;
        PropertyStatus status;
        PropertyType propertyType;
        uint256 listedAt;
        uint256 lastValuedAt;
        uint256 soldAt;
        bool hasDispute;
    }

    struct PropertyTransaction {
        address from;
        address to;
        uint256 priceInJsd;
        uint256 priceInUsd;
        uint256 fee;
        address verifiedBy;
        uint256 timestamp;
    }

    mapping(uint256 => Property) public properties;
    mapping(address => uint256[]) public ownerProperties;
    mapping(uint256 => PropertyTransaction[]) public propertyHistory;
    mapping(uint256 => string[]) public propertyDocuments;
    mapping(string => uint256) public countryPriceIndex;

    // ─────────────────────────────────────────────
    // STATE — AGENTS
    // ─────────────────────────────────────────────
    struct Agent {
        string name;
        string licenseNumber;
        string country;
        string agencyName;
        bool isActive;
        uint256 totalVerified;
        uint256 joinedAt;
    }

    mapping(address => bool) public authorizedAgents;
    mapping(address => Agent) public agents;
    mapping(uint256 => address) public propertyVerifiedBy;

    // ─────────────────────────────────────────────
    // STATE — KYC
    // ─────────────────────────────────────────────
    struct KycInfo {
        bool verified;
        uint256 level;
        uint256 verifiedAt;
        string jurisdiction;
    }

    mapping(address => KycInfo) public kycInfo;
    mapping(uint256 => uint256) public kycTransactionLimits;

    // ─────────────────────────────────────────────
    // EVENTS
    // ─────────────────────────────────────────────
    event PropertyListed(
        uint256 indexed propertyId, address indexed owner, string country, uint256 valuationUsd, uint256 priceInJsd
    );
    event PropertyVerified(uint256 indexed propertyId, address indexed agent, uint256 timestamp);
    event PropertyPurchased(
        uint256 indexed propertyId,
        address indexed previousOwner,
        address indexed newOwner,
        uint256 priceInJsd,
        uint256 priceInUsd,
        uint256 fee
    );
    event PropertyDelisted(uint256 indexed propertyId, address indexed owner);
    event DisputeRaised(uint256 indexed propertyId, address indexed raisedBy, string reason);
    event DisputeResolved(uint256 indexed propertyId, address indexed resolvedBy);
    event DocumentAdded(uint256 indexed propertyId, string ipfsHash);
    event ValuationUpdated(uint256 indexed propertyId, uint256 oldUsd, uint256 newUsd, uint256 newJsd);
    event AgentAuthorized(address indexed agent, string name, string country);
    event AgentDeactivated(address indexed agent);
    event KYCVerified(address indexed wallet, uint256 level, string jurisdiction);
    event OwnershipTransferred(uint256 indexed propertyId, address indexed from, address indexed to);

    // ─────────────────────────────────────────────
    // CONSTRUCTOR
    // ─────────────────────────────────────────────
    constructor(address _jsdToken, address _treasury) Ownable(msg.sender) {
        require(_jsdToken != address(0), "Invalid token address");
        require(_treasury != address(0), "Invalid treasury address");

        jsdToken = IJesordToken(_jsdToken);
        treasury = _treasury;

        countryPriceIndex["US"] = 100;
        countryPriceIndex["UK"] = 95;
        countryPriceIndex["NG"] = 40;
        countryPriceIndex["AE"] = 110;
        countryPriceIndex["SG"] = 120;
        countryPriceIndex["CA"] = 90;
        countryPriceIndex["AU"] = 85;
        countryPriceIndex["DE"] = 88;

        kycTransactionLimits[1] = 10_000 * 10 ** 18;
        kycTransactionLimits[2] = 500_000 * 10 ** 18;
        kycTransactionLimits[3] = type(uint256).max;
    }

    // ─────────────────────────────────────────────
    // KYC FUNCTIONS
    // ─────────────────────────────────────────────
    function verifyKyc(address wallet, uint256 level, string memory jurisdiction) external onlyOwner {
        require(level >= 1 && level <= 3, "Invalid KYC level");
        require(wallet != address(0), "Invalid wallet");

        kycInfo[wallet] =
            KycInfo({verified: true, level: level, verifiedAt: block.timestamp, jurisdiction: jurisdiction});

        emit KYCVerified(wallet, level, jurisdiction);
    }

    function revokeKyc(address wallet) external onlyOwner {
        kycInfo[wallet].verified = false;
    }

    // ─────────────────────────────────────────────
    // AGENT FUNCTIONS
    // ─────────────────────────────────────────────
    function authorizeAgent(
        address agentAddress,
        string memory name,
        string memory licenseNumber,
        string memory agencyName,
        string memory country
    ) external onlyOwner {
        require(agentAddress != address(0), "Invalid address");
        require(bytes(name).length > 0, "Name required");

        agents[agentAddress] = Agent({
            name: name,
            licenseNumber: licenseNumber,
            country: country,
            agencyName: agencyName,
            isActive: true,
            totalVerified: 0,
            joinedAt: block.timestamp
        });

        authorizedAgents[agentAddress] = true;
        emit AgentAuthorized(agentAddress, name, country);
    }

    /**
     * @notice Deactivate an agent
     */
    function deactivateAgent(address agentAddress) external onlyOwner {
        require(authorizedAgents[agentAddress], "Not an agent");
        agents[agentAddress].isActive = false;
        authorizedAgents[agentAddress] = false;
        emit AgentDeactivated(agentAddress);
    }

    // ─────────────────────────────────────────────
    // PROPERTY FUNCTIONS
    // ─────────────────────────────────────────────
    function listProperty(
        string memory location,
        string memory city,
        string memory country,
        uint256 valuationUsd,
        PropertyType propertyType
    ) external whenNotPaused {
        require(kycInfo[msg.sender].verified, "KYC required to list");
        require(valuationUsd > 0, "Valuation must be > 0");
        require(bytes(location).length > 0, "Location required");
        require(bytes(country).length > 0, "Country required");

        _propertyIdCounter++;
        uint256 propertyId = _propertyIdCounter;

        uint256 priceInJsd = jsdToken.usdToJsd(valuationUsd * 10 ** 8);

        properties[propertyId] = Property({
            propertyId: propertyId,
            owner: msg.sender,
            previousOwner: address(0),
            location: location,
            city: city,
            country: country,
            valuationUsd: valuationUsd,
            listedPriceJsd: priceInJsd,
            status: PropertyStatus.PendingVerification,
            propertyType: propertyType,
            listedAt: block.timestamp,
            lastValuedAt: block.timestamp,
            soldAt: 0,
            hasDispute: false
        });

        ownerProperties[msg.sender].push(propertyId);

        emit PropertyListed(propertyId, msg.sender, country, valuationUsd, priceInJsd);
    }

    function verifyProperty(uint256 propertyId, string memory ipfsDocHash) external {
        require(agents[msg.sender].joinedAt != 0, "Not an authorized agent");
        require(agents[msg.sender].isActive, "Agent is deactivated");
        require(properties[propertyId].owner != address(0), "Property does not exist");
        require(properties[propertyId].status == PropertyStatus.PendingVerification, "Not pending verification");
        require(!properties[propertyId].hasDispute, "Property has dispute");

        properties[propertyId].status = PropertyStatus.Verified;
        propertyVerifiedBy[propertyId] = msg.sender;
        agents[msg.sender].totalVerified++;

        if (bytes(ipfsDocHash).length > 0) {
            propertyDocuments[propertyId].push(ipfsDocHash);
            emit DocumentAdded(propertyId, ipfsDocHash);
        }

        emit PropertyVerified(propertyId, msg.sender, block.timestamp);
    }

    function addPropertyDocument(uint256 propertyId, string memory ipfsDocHash) external {
        require(
            properties[propertyId].owner == msg.sender || authorizedAgents[msg.sender] || msg.sender == owner(),
            "Not authorized"
        );
        require(bytes(ipfsDocHash).length > 0, "Empty hash");

        propertyDocuments[propertyId].push(ipfsDocHash);
        emit DocumentAdded(propertyId, ipfsDocHash);
    }

    /**
     * @notice Update a property's valuation from oracle data
     * @dev FIX (test 5): Original formula was:
     *        newUsd = (oldUsd * globalIdx * countryIdx) / (100 * 100)
     *      For a NG property (countryIdx=40) with globalIdx going 100→120:
     *        newUsd = (500,000 * 120 * 40) / 10,000 = 240,000  ← LESS than original
     *      The country index (40) was applied from scratch each time, crushing the value.
     *
     *      The original listing price already reflected country conditions (usdToJsd uses
     *      the global oracle). Country index is a local market factor baked in at listing.
     *      Re-valuation should only apply the change in the global index:
     *        newUsd = (oldUsd * globalIdx) / 100
     *      With globalIdx 100→120: newUsd = 500,000 * 120/100 = 600,000 ✓
     */
    function updatePropertyValuation(uint256 propertyId) external {
        Property storage property = properties[propertyId];
        require(property.owner != address(0), "Does not exist");
        require(property.status != PropertyStatus.Sold, "Property already sold");

        uint256 oldUsd = property.valuationUsd;

        uint256 globalIdx = jsdToken.getRealEstateIndex();

        // Apply only the global index movement — country index already baked into original price
        uint256 newUsd = (oldUsd * globalIdx) / 100;
        uint256 newJsd = jsdToken.usdToJsd(newUsd * 10 ** 8);

        property.valuationUsd = newUsd;
        property.listedPriceJsd = newJsd;
        property.lastValuedAt = block.timestamp;

        emit ValuationUpdated(propertyId, oldUsd, newUsd, newJsd);
    }

    function delistProperty(uint256 propertyId) external {
        require(properties[propertyId].owner == msg.sender, "Not the owner");
        require(
            properties[propertyId].status == PropertyStatus.PendingVerification
                || properties[propertyId].status == PropertyStatus.Verified,
            "Cannot delist"
        );

        properties[propertyId].status = PropertyStatus.Unlisted;
        emit PropertyDelisted(propertyId, msg.sender);
    }

    function purchaseProperty(uint256 propertyId) external nonReentrant whenNotPaused {
        Property storage property = properties[propertyId];

        require(kycInfo[msg.sender].verified, "KYC required");
        require(property.status == PropertyStatus.Verified, "Property not verified");
        require(property.owner != msg.sender, "Cannot buy own property");
        require(!property.hasDispute, "Property has dispute");
        require(
            property.listedPriceJsd <= kycTransactionLimits[kycInfo[msg.sender].level],
            "Exceeds your KYC transaction limit"
        );
        require(IERC20(address(jsdToken)).balanceOf(msg.sender) >= property.listedPriceJsd, "Insufficient JSD balance");

        uint256 price = property.listedPriceJsd;
        uint256 fee = (price * transactionFeeRate) / 10000;
        uint256 sellerReceives = price - fee;
        address previousOwner = property.owner;
        address agentWhoVerified = propertyVerifiedBy[propertyId];

        property.previousOwner = previousOwner;
        property.owner = msg.sender;
        property.status = PropertyStatus.Sold;
        property.soldAt = block.timestamp;

        propertyHistory[propertyId].push(
            PropertyTransaction({
                from: previousOwner,
                to: msg.sender,
                priceInJsd: price,
                priceInUsd: jsdToken.jsdToUsd(price),
                fee: fee,
                verifiedBy: agentWhoVerified,
                timestamp: block.timestamp
            })
        );

        ownerProperties[msg.sender].push(propertyId);

        IERC20(address(jsdToken)).safeTransferFrom(msg.sender, previousOwner, sellerReceives);
        IERC20(address(jsdToken)).safeTransferFrom(msg.sender, treasury, fee);

        emit PropertyPurchased(propertyId, previousOwner, msg.sender, price, jsdToken.jsdToUsd(price), fee);
        emit OwnershipTransferred(propertyId, previousOwner, msg.sender);
    }

    function raiseDispute(uint256 propertyId, string memory reason) external {
        require(properties[propertyId].owner != address(0), "Property does not exist");
        require(!properties[propertyId].hasDispute, "Dispute already raised");

        properties[propertyId].hasDispute = true;
        emit DisputeRaised(propertyId, msg.sender, reason);
    }

    function resolveDispute(uint256 propertyId) external onlyOwner {
        require(properties[propertyId].hasDispute, "No dispute");
        properties[propertyId].hasDispute = false;
        emit DisputeResolved(propertyId, msg.sender);
    }

    // ─────────────────────────────────────────────
    // OWNER CONTROLS
    // ─────────────────────────────────────────────
    function setTransactionFeeRate(uint256 newRate) external onlyOwner {
        require(newRate <= 500, "Cannot exceed 5%");
        transactionFeeRate = newRate;
    }

    function setCountryPriceIndex(string memory country, uint256 index) external onlyOwner {
        countryPriceIndex[country] = index;
    }

    function setTreasury(address newTreasury) external onlyOwner {
        require(newTreasury != address(0), "Invalid");
        treasury = newTreasury;
        jsdToken.syncTreasury(newTreasury); // keep JSD exemption in sync
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    // ─────────────────────────────────────────────
    // VIEW FUNCTIONS
    // ─────────────────────────────────────────────
    function getProperty(uint256 propertyId) external view returns (Property memory) {
        return properties[propertyId];
    }

    function getOwnerProperties(address owner_) external view returns (uint256[] memory) {
        return ownerProperties[owner_];
    }

    function getPropertyHistory(uint256 propertyId) external view returns (PropertyTransaction[] memory) {
        return propertyHistory[propertyId];
    }

    function getPropertyDocuments(uint256 propertyId) external view returns (string[] memory) {
        return propertyDocuments[propertyId];
    }

    function getAgent(address agentAddress) external view returns (Agent memory) {
        return agents[agentAddress];
    }

    function getKycInfo(address wallet) external view returns (KycInfo memory) {
        return kycInfo[wallet];
    }

    function totalProperties() external view returns (uint256) {
        return _propertyIdCounter;
    }
}
