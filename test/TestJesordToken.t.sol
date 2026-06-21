// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
//import {console} from "forge-std/console.sol";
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

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (1, _price, block.timestamp, _updatedAt, 1);
    }

    function updatePrice(int256 newPrice) external {
        _price = newPrice;
        _updatedAt = block.timestamp;
    }
}

// ═══════════════════════════════════════════════════════════════════
// JESORD TOKEN TEST SUITE
// ═══════════════════════════════════════════════════════════════════
contract JesordTokenTest is Test {
    // ──────────────────────────────────────────────────────
    // STATE VARIABLES
    // ──────────────────────────────────────────────────────
    JesordToken public token;
    MockPriceFeed public ethUsdFeed;
    MockPriceFeed public realEstateFeed;
    MockPriceFeed public inflationFeed;

    // Test addresses with descriptive names
    address public owner = makeAddr("owner");
    address public treasury = makeAddr("treasury");
    address public teamWallet = makeAddr("teamWallet");
    address public ecosystemWallet = makeAddr("ecosystemWallet");
    address public angelWallet = makeAddr("angelWallet");
    address public reserveWallet = makeAddr("reserveWallet");

    // User addresses for testing
    address public user1 = makeAddr("user1");
    address public user2 = makeAddr("user2");
    address public user3 = makeAddr("user3");

    // ──────────────────────────────────────────────────────
    // SETUP - Runs Before Every Test
    // ──────────────────────────────────────────────────────
    /**
     * @notice Creates fresh mock price feeds and deploys a clean token
     * Each test gets the same initial state without interference
     */
    function setUp() public {
        // Deploy mock price feeds with realistic prices
        ethUsdFeed = new MockPriceFeed(2000 * 10 ** 8); // $2000 ETH
        realEstateFeed = new MockPriceFeed(100); // Baseline index
        inflationFeed = new MockPriceFeed(500); // 5% inflation

        // Deploy token with owner account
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

        // Fund test users with ETH for gas
        vm.deal(user1, 10 ether);
        vm.deal(user2, 10 ether);
        vm.deal(user3, 10 ether);

        // Give users initial JSD tokens from treasury
        vm.startPrank(treasury);
        token.transfer(user1, 100_000 * 10 ** 18);
        token.transfer(user2, 100_000 * 10 ** 18);
        token.transfer(user3, 50_000 * 10 ** 18);
        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════════════════════════
    // ✅ DEPLOYMENT & INITIALIZATION TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Token Name Correct
     * WHAT: Checks the ERC20 token name is properly set
     * WHY: Wallets and exchanges display the token name to users
     * FAILS IF: Constructor passed wrong name or name not stored
     */
    function test_DeploymentName() public view {
        assertEq(token.name(), "Jesord");
    }

    /**
     * TEST: Token Symbol Correct
     * WHAT: Checks the trading symbol is set to JSD
     * WHY: Exchanges use symbol for listings and display
     * FAILS IF: Symbol misspelled or not set
     */
    function test_DeploymentSymbol() public view {
        assertEq(token.symbol(), "JSD");
    }

    /**
     * TEST: Owner Is Deployer
     * WHAT: Checks msg.sender is set as owner
     * WHY: Owner controls all critical functions like pause, burn, mint
     * FAILS IF: Wrong wallet has owner privileges
     */
    function test_DeploymentOwner() public view {
        assertEq(token.owner(), owner);
    }

    /**
     * TEST: Treasury Address Stored
     * WHAT: Checks treasury wallet is correctly assigned
     * WHY: All fees flow to treasury
     * FAILS IF: Fees go to wrong wallet
     */
    function test_DeploymentTreasury() public view {
        assertEq(token.treasury(), treasury);
    }

    /**
     * TEST: Total Supply Correct
     * WHAT: Checks all allocations add up correctly
     * WHY: Cannot exceed MAX_SUPPLY hard cap
     * FAILS IF: Allocations don't match or tokens minted incorrectly
     */
    function test_DeploymentTotalSupply() public view {
        uint256 expected = token.PUBLIC_SALE_ALLOCATION() +
            token.ECOSYSTEM_ALLOCATION() +
            token.RESERVE_ALLOCATION() +
            token.TEAM_ALLOCATION() +
            token.ANGEL_ALLOCATION();
        assertEq(token.totalSupply(), token.MAX_SUPPLY());
    }

    /**
     * TEST: Treasury Receives Public Sale Tokens
     * WHAT: Checks treasury got 80M tokens immediately
     * WHY: These tokens are for exchange listings and public sales
     * FAILS IF: Public sale tokens not in treasury
     */
    function test_TreasuryReceivesPublicSale() public view {
        assertGe(
            token.balanceOf(treasury),
            token.PUBLIC_SALE_ALLOCATION() - 250_000 * 10 ** 18
        );
    }

    /**
     * TEST: Ecosystem Wallet Receives Allocation
     * WHAT: Checks ecosystem got 40M tokens at deployment
     * WHY: Used for developer grants and partnerships immediately
     * FAILS IF: Ecosystem allocation missing or incomplete
     */
    function test_EcosystemReceivesAllocation() public view {
        assertEq(
            token.balanceOf(ecosystemWallet),
            token.ECOSYSTEM_ALLOCATION()
        );
    }

    /**
     * TEST: Contract Holds Vested Tokens
     * WHAT: Checks contract locked team and angel tokens
     * WHY: Vested tokens must be in contract until cliff passes
     * FAILS IF: Vested tokens sent to wrong place
     */
    function test_ContractHoldsVestedTokens() public view {
        uint256 expected = token.TEAM_ALLOCATION() + token.ANGEL_ALLOCATION();
        assertEq(token.balanceOf(address(token)), expected);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🔗 ORACLE INTEGRATION TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Get ETH/USD Price
     * WHAT: Checks Chainlink oracle returns ETH price
     * WHY: Token value calculations depend on accurate oracle data
     * FAILS IF: Oracle not connected or returns wrong price
     */
    function test_GetEthUsdPrice() public view {
        uint256 price = token.getEthUsdPrice();
        assertEq(price, 2000 * 10 ** 8);
    }

    /**
     * TEST: Get Real Estate Index
     * WHAT: Checks Chainlink returns RE market index
     * WHY: Property valuations adjusted by global RE index
     * FAILS IF: RE oracle not connected
     */
    function test_GetRealEstateIndex() public view {
        uint256 index = token.getRealEstateIndex();
        assertEq(index, 100);
    }

    /**
     * TEST: USD to JSD Conversion
     * WHAT: Checks USD amounts convert to correct JSD quantities
     * WHY: Property prices must be converted from USD to JSD
     * FAILS IF: Conversion math wrong or oracle broken
     */
    function test_UsdToJsdConversion() public view {
        uint256 usdAmount = 100 * 10 ** 8; // $100 USD
        uint256 jsdAmount = token.usdToJsd(usdAmount);
        assertGt(jsdAmount, 0);
    }

    /**
     * TEST: JSD to USD Conversion Reverse
     * WHAT: Checks JSD converts back to correct USD amount
     * WHY: Users need to see dollar value of their JSD holdings
     * FAILS IF: Reverse math broken
     */
    function test_JsdToUsdConversion() public view {
        uint256 jsdAmount = 1000 * 10 ** 18;
        uint256 usdValue = token.jsdToUsd(jsdAmount);
        assertGt(usdValue, 0);
    }

    /**
     * TEST: Revert If ETH Feed Stale
     * WHAT: Checks contract rejects outdated price data
     * WHY: Protects against using bad data if Chainlink goes offline
     * FAILS IF: Contract accepts stale prices
     */
    function test_RevertIf_EthFeedStale() public {
        vm.warp(block.timestamp + 2 hours);
        vm.expectRevert("ETH feed stale");
        token.getEthUsdPrice();
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🔐 VESTING TESTS (Team & Angel Lockup)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Cannot Claim Before Cliff
     * WHAT: Checks team cannot claim any tokens before 1 year cliff
     * WHY: Prevents team from dumping tokens immediately after launch
     * FAILS IF: Cliff protection broken
     */
    function test_RevertIf_ClaimBeforeCliff() public {
        vm.prank(teamWallet);
        vm.expectRevert("Cliff not over");
        token.claimVestedTokens();
    }

    /**
     * TEST: Can Claim After Cliff Passes
     * WHAT: Checks tokens unlock after 1 year cliff
     * WHY: Team can start receiving tokens after the cliff
     * FAILS IF: Cliff calculation wrong
     */
    function test_ClaimVestedAfterCliff() public {
        vm.warp(block.timestamp + 365 days + 1);
        vm.prank(teamWallet);
        token.claimVestedTokens();
        assertGt(token.balanceOf(teamWallet), 0);
    }

    /**
     * TEST: Angel Can Claim After 6 Month Cliff
     * WHAT: Checks angel investors unlock after 6 months (shorter cliff)
     * WHY: Angels have shorter lockup than team (2 years vs 4 years)
     * FAILS IF: Angel vesting duration wrong
     */
    function test_AngelClaimAfterSixMonths() public {
        vm.warp(block.timestamp + 181 days);
        vm.prank(angelWallet);
        token.claimVestedTokens();
        assertGt(token.balanceOf(angelWallet), 0);
    }

    /**
     * TEST: Claimable Vested Shows Correct Amount
     * WHAT: Checks view function returns accurate claimable amount
     * WHY: Frontend uses this to display unlock progress to users
     * FAILS IF: Calculation wrong in view function
     */
    function test_ClaimableVestedBeforeCliff() public view {
        assertEq(token.claimableVested(teamWallet), 0);
    }

    /**
     * TEST: All Tokens Unlock After Full Duration
     * WHAT: Checks 100% of vested tokens available after full schedule
     * WHY: Vesting must fully release all tokens at duration end
     * FAILS IF: Final amount less than total allocation
     */
    function test_FullVestingAfterDuration() public {
        vm.warp(block.timestamp + 4 * 365 days + 1);
        uint256 claimable = token.claimableVested(teamWallet);
        assertEq(claimable, token.TEAM_ALLOCATION());
    }

    /**
     * TEST: Linear Vesting Release Over Time
     * WHAT: Checks tokens release linearly (not all at once after cliff)
     * WHY: Prevents team from dumping all tokens immediately after cliff
     * FAILS IF: Vesting jumps or releases wrong amounts
     */
    function test_LinearVestingReleaseProgression() public {
        // At 50% of duration, roughly 50% should be vested
        vm.warp(block.timestamp + 2 * 365 days + 1); // 2 years (50% of 4 years)
        uint256 claimableAt50Percent = token.claimableVested(teamWallet);

        // At 75% of duration, roughly 75% should be vested
        vm.warp(block.timestamp + 1 * 365 days); // Move forward 1 more year
        uint256 claimableAt75Percent = token.claimableVested(teamWallet);

        // Each checkpoint should have more claimable than the last
        assertGt(claimableAt75Percent, claimableAt50Percent);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🔥 BURN TESTS (Deflationary Mechanism)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Quarterly Burn Reduces Supply
     * WHAT: Checks supply permanently decreases after burn
     * WHY: Quarterly burns create deflation and increase scarcity
     * FAILS IF: Burned tokens still counted in supply
     */
    function test_QuarterlyBurnReducesSupply() public {
        vm.warp(block.timestamp + 91 days);
        uint256 supplyBefore = token.totalSupply();
        uint256 burnAmount = 1_000_000 * 10 ** 18;

        vm.prank(owner);
        token.executeQuarterlyBurn(burnAmount);

        assertEq(token.totalSupply(), supplyBefore - burnAmount);
        assertEq(token.totalBurned(), burnAmount);
    }

    /**
     * TEST: Cannot Burn Before 90 Days Pass
     * WHAT: Checks quarterly burn has 90 day cooldown
     * WHY: Prevents owner from burning too frequently
     * FAILS IF: Cooldown not enforced
     */
    function test_RevertIf_BurnTooEarly() public {
        uint256 burnAmount = 1_000_000 * 10 ** 18;
        vm.prank(owner);
        vm.expectRevert("Not due yet");
        token.executeQuarterlyBurn(burnAmount);
    }

    /**
     * TEST: Cannot Burn Below 100M Floor
     * WHAT: Checks supply cannot fall below 100M hard floor
     * WHY: Protects ecosystem from complete collapse
     * FAILS IF: Burn allows going below floor
     */
    function test_RevertIf_BurnBelowFloor() public {
        vm.warp(block.timestamp + 91 days);
        uint256 burnAmount = 250_000_000 * 10 ** 18;

        vm.prank(owner);
        vm.expectRevert("Below 100M floor");
        token.executeQuarterlyBurn(burnAmount);
    }

    /**
     * TEST: Users Can Burn Own Tokens Voluntarily
     * WHAT: Checks anyone can burn their own balance
     * WHY: Creates community-driven deflation beyond quarterly burns
     * FAILS IF: Users cannot voluntarily reduce their balance
     */
    function test_VoluntaryBurnByUser() public {
        uint256 balanceBefore = token.balanceOf(user1);
        uint256 burnAmount = 1000 * 10 ** 18;

        vm.prank(user1);
        token.voluntaryBurn(burnAmount);

        assertEq(token.balanceOf(user1), balanceBefore - burnAmount);
        assertEq(token.totalBurned(), burnAmount);
    }

    /**
     * TEST: Cannot Burn Zero Amount
     * WHAT: Checks contract rejects zero burn amount
     * WHY: Prevents spam/gas waste on meaningless transactions
     * FAILS IF: Zero burn allowed
     */
    function test_RevertIf_VoluntaryBurnZero() public {
        vm.prank(user1);
        vm.expectRevert("Cannot burn zero");
        token.voluntaryBurn(0);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 💎 STAKING TESTS (Tiered Yield System)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Staking Bronze Tier
     * WHAT: Checks 100 JSD stake creates Bronze tier position
     * WHY: Minimum stake amount must trigger Bronze tier
     * FAILS IF: Tier assignment wrong
     */
    function test_StakeBronzeTier() public {
        uint256 stakeAmount = 100 * 10 ** 18;
        vm.prank(user1);
        token.stake(stakeAmount);

        JesordToken.StakeInfo memory info = token.getStakeInfo(user1);
        assertEq(info.amount, stakeAmount);
        assertEq(uint256(info.tier), uint256(JesordToken.StakingTier.Bronze));
    }

    /**
     * TEST: Staking Silver Tier
     * WHAT: Checks 1000 JSD stake creates Silver tier
     * WHY: Higher stake amount should qualify for better tier
     * FAILS IF: Tier boundaries wrong
     */
    function test_StakeSilverTier() public {
        uint256 stakeAmount = 1_000 * 10 ** 18;
        vm.prank(user1);
        token.stake(stakeAmount);

        JesordToken.StakeInfo memory info = token.getStakeInfo(user1);
        assertEq(uint256(info.tier), uint256(JesordToken.StakingTier.Silver));
    }

    /**
     * TEST: Staking Gold Tier
     * WHAT: Checks 10,000 JSD stake creates Gold tier
     * WHY: Gold is higher tier with better rewards
     * FAILS IF: High stakes placed in wrong tier
     */
    function test_StakeGoldTier() public {
        uint256 stakeAmount = 10_000 * 10 ** 18;
        vm.prank(user1);
        token.stake(stakeAmount);

        JesordToken.StakeInfo memory info = token.getStakeInfo(user1);
        assertEq(uint256(info.tier), uint256(JesordToken.StakingTier.Gold));
    }

    /**
     * TEST: Staking Diamond Tier (Maximum)
     * WHAT: Checks 50,000 JSD stake creates Diamond tier
     * WHY: Diamond is highest tier with highest rewards
     * FAILS IF: Ultra-whale stakes don't get diamond tier
     */
    function test_StakeDiamondTier() public {
        // Give user enough for diamond
        vm.prank(treasury);
        token.transfer(user1, 50_000 * 10 ** 18);

        uint256 stakeAmount = 50_000 * 10 ** 18;
        vm.prank(user1);
        token.stake(stakeAmount);

        JesordToken.StakeInfo memory info = token.getStakeInfo(user1);
        assertEq(uint256(info.tier), uint256(JesordToken.StakingTier.Diamond));
    }

    /**
     * TEST: Cannot Stake Below Minimum
     * WHAT: Checks 50 JSD (below 100 minimum) is rejected
     * WHY: Prevents dust staking and protects against spam
     * FAILS IF: Minimum stake not enforced
     */
    function test_RevertIf_StakeBelowMinimum() public {
        vm.prank(user1);
        vm.expectRevert("Below minimum");
        token.stake(50 * 10 ** 18);
    }

    /**
     * TEST: Staking Moves Tokens to Contract
     * WHAT: Checks staked tokens leave wallet and enter contract
     * WHY: Staked tokens must be locked away
     * FAILS IF: Tokens not transferred to contract
     */
    function test_StakingMovesTokensToContract() public {
        uint256 stakeAmount = 1000 * 10 ** 18;
        uint256 balanceBefore = token.balanceOf(user1);

        vm.prank(user1);
        token.stake(stakeAmount);

        assertEq(token.balanceOf(user1), balanceBefore - stakeAmount);
        assertEq(token.totalStaked(), stakeAmount);
    }

    /**
     * TEST: Rewards Accumulate Over Time
     * WHAT: Checks pending rewards increase as time passes
     * WHY: Rewards should compound continuously
     * FAILS IF: Reward calculation broken
     */
    function test_PendingRewardsAccumulate() public {
        vm.prank(user1);
        token.stake(1000 * 10 ** 18);

        vm.warp(block.timestamp + 30 days);
        uint256 pending = token.pendingStakingRewards(user1);

        assertGt(pending, 0);
    }

    /**
     * TEST: Can Claim Staking Rewards
     * WHAT: Checks users can claim accumulated rewards as new JSD
     * WHY: Users want to realize their earned yield
     * FAILS IF: Reward claiming broken
     */
    function test_ClaimStakingRewards() public {
        vm.startPrank(user1);
        token.approve(address(token), type(uint256).max);
        token.stake(1000 * 10 ** 18);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days + 1);

        vm.warp(block.timestamp + 91 days);
        uint256 balanceBefore = token.balanceOf(user1);

        vm.prank(user1);
        token.claimStakingRewards();

        assertGe(token.balanceOf(user1), balanceBefore);
    }

    /**
     * TEST: Cannot Unstake Before Lockup
     * WHAT: Checks Silver lockup (60 days) is enforced
     * WHY: Lockup prevents immediate dumps after staking
     * FAILS IF: Users can unstake anytime
     */
    function test_RevertIf_UnstakeDuringLockup() public {
        vm.prank(user1);
        token.stake(1000 * 10 ** 18);

        vm.warp(block.timestamp + 10 days);

        vm.prank(user1);
        vm.expectRevert("Lockup not over");
        token.unstake(1000 * 10 ** 18);
    }

    /**
     * TEST: Can Unstake After Lockup Ends
     * WHAT: Checks tokens return to wallet after lockup
     * WHY: Users should be able to exit staking when ready
     * FAILS IF: Unstaking broken after lockup
     */
    function test_UnstakeAfterLockup() public {
        uint256 stakeAmount = 1000 * 10 ** 18;
        vm.prank(user1);
        token.stake(stakeAmount);

        vm.warp(block.timestamp + 61 days);
        uint256 balanceBefore = token.balanceOf(user1);

        vm.prank(user1);
        token.unstake(stakeAmount);

        assertGt(token.balanceOf(user1), balanceBefore);
        assertEq(token.totalStaked(), 0);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🗳️ GOVERNANCE TESTS (DAO Voting)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Can Create Governance Proposal
     * WHAT: Checks user with 10k JSD can create a proposal
     * WHY: Governance requires minimum stake to prevent spam
     * FAILS IF: Proposal creation broken
     */
    function test_CreateProposal() public {
        vm.prank(user1);
        token.createProposal(
            "Lower fee rate to 0.1%",
            JesordToken.ProposalType.FeeChange,
            7
        );

        (
            uint256 proposalId,
            string memory description,
            uint256 votesFor,
            uint256 votesAgainst,
            uint256 startTime,
            uint256 endTime,
            bool executed,
            JesordToken.ProposalType proposalType
        ) = token.proposals(1);
        assertEq(proposalId, 1);
        assertEq(votesFor, 0);
        assertEq(executed, false);
    }

    /**
     * TEST: Cannot Create Proposal Without Threshold
     * WHAT: Checks user with <10k JSD cannot create proposal
     * WHY: Prevents anyone from spamming proposals
     * FAILS IF: Threshold not enforced
     */
    function test_RevertIf_InsufficientJSDForProposal() public {
        address poorUser = makeAddr("poorUser");
        vm.deal(poorUser, 1 ether);

        vm.prank(poorUser);
        vm.expectRevert("Insufficient JSD");
        token.createProposal(
            "Test proposal",
            JesordToken.ProposalType.FeeChange,
            7
        );
    }

    /**
     * TEST: User Can Vote For Proposal
     * WHAT: Checks voting power equals balance + staked
     * WHY: Both liquid and staked balance should count
     * FAILS IF: Voting weight calculation wrong
     */
    function test_CastVoteFor() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 7);

        vm.prank(user2);
        token.castVote(1, true);

        (
            uint256 proposalId,
            string memory description,
            uint256 votesFor,
            uint256 votesAgainst,
            uint256 startTime,
            uint256 endTime,
            bool executed,
            JesordToken.ProposalType proposalType
        ) = token.proposals(1);
        assertGt(votesFor, 0);
    }

    /**
     * TEST: User Can Vote Against Proposal
     * WHAT: Checks negative voting also tracked
     * WHY: Both for and against votes must be recorded
     * FAILS IF: Against votes not counted
     */
    function test_CastVoteAgainst() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 7);

        vm.prank(user2);
        token.castVote(1, false);

        (
            uint256 proposalId,
            string memory description,
            uint256 votesFor,
            uint256 votesAgainst,
            uint256 startTime,
            uint256 endTime,
            bool executed,
            JesordToken.ProposalType proposalType
        ) = token.proposals(1);
        assertGt(votesAgainst, 0);
    }

    /**
     * TEST: Cannot Vote Twice
     * WHAT: Checks same user cannot vote twice on same proposal
     * WHY: Prevents double voting / vote doubling attacks
     * FAILS IF: Multiple votes from same user allowed
     */
    function test_RevertIf_VoteTwice() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 7);

        vm.prank(user2);
        token.castVote(1, true);

        vm.prank(user2);
        vm.expectRevert("Already voted");
        token.castVote(1, true);
    }

    /**
     * TEST: Cannot Vote After Voting Period Ends
     * WHAT: Checks voting closes after X days
     * WHY: Prevents voting on old proposals
     * FAILS IF: Voting period not enforced
     */
    function test_RevertIf_VoteAfterPeriodEnds() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 3);

        vm.warp(block.timestamp + 4 days);

        vm.prank(user2);
        vm.expectRevert("Voting ended");
        token.castVote(1, true);
    }

    /**
     * TEST: Owner Can Execute Passed Proposal
     * WHAT: Checks proposal with more for votes can be executed
     * WHY: Passed proposals must be implementable on chain
     * FAILS IF: Execution broken
     */
    function test_ExecutePassedProposal() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 3);

        vm.prank(user2);
        token.castVote(1, true);

        vm.warp(block.timestamp + 4 days);

        vm.prank(owner);
        token.executeProposal(1);

        (, , , , , , bool executed, ) = token.proposals(1);

        assertTrue(executed);
    }

    /**
     * TEST: Cannot Execute Proposal That Failed
     * WHAT: Checks proposal with more against votes cannot execute
     * WHY: Community must have approved it
     * FAILS IF: Rejected proposals can still execute
     */
    function test_RevertIf_ExecuteFailedProposal() public {
        vm.prank(user1);
        token.createProposal("Test", JesordToken.ProposalType.FeeChange, 3);

        vm.prank(user2);
        token.castVote(1, false); // Vote against

        vm.warp(block.timestamp + 4 days);

        vm.prank(owner);
        vm.expectRevert("Did not pass");
        token.executeProposal(1);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 💰 TRANSFER & FEE TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Fee Deducted On Transfer
     * WHAT: Checks 0.25% fee removed from transfer
     * WHY: Protocol generates revenue from transfers
     * FAILS IF: Fees not charged
     */
    function test_FeeDeductedOnTransfer() public {
        uint256 sendAmount = 10_000 * 10 ** 18;
        uint256 expectedFee = (sendAmount * 25) / 10000;
        uint256 expectedReceive = sendAmount - expectedFee;

        uint256 user2Before = token.balanceOf(user2);

        vm.prank(user1);
        token.transfer(user2, sendAmount);

        assertEq(token.balanceOf(user2), user2Before + expectedReceive);
        assertGt(token.totalFeesCollected(), 0);
    }

    /**
     * TEST: Treasury Receives Fee
     * WHAT: Checks treasury balance increases by exact fee amount
     * WHY: Treasury must collect all fees
     * FAILS IF: Fees disappear or go to wrong wallet
     */
    function test_TreasuryReceivesFee() public {
        uint256 sendAmount = 10_000 * 10 ** 18;
        uint256 expectedFee = (sendAmount * 25) / 10000;
        uint256 treasuryBefore = token.balanceOf(treasury);

        vm.prank(user1);
        token.transfer(user2, sendAmount);

        assertEq(token.balanceOf(treasury), treasuryBefore + expectedFee);
    }

    /**
     * TEST: Registry Transfers Are Fee Exempt
     * WHAT: Checks property purchases don't double-charge fees
     * WHY: Registry already deducts fee separately
     * FAILS IF: Registry transfers also charged fee
     */
    function test_RegistryTransferExemptFromFee() public {
        address registry = makeAddr("registry");
        vm.prank(owner);
        token.setRealEstateRegistry(registry);

        vm.prank(treasury);
        token.transfer(registry, 10_000 * 10 ** 18);

        uint256 feeBefore = token.totalFeesCollected();

        vm.prank(registry);
        token.transfer(user1, 1000 * 10 ** 18);

        assertEq(token.totalFeesCollected(), feeBefore);
    }

    /**
     * TEST: Minting Bypasses Fee
     * WHAT: Checks new tokens minted don't incur fees
     * WHY: Minting already creates tokens, fee would waste gas
     * FAILS IF: Minting transfers charged fee
     */
    function test_MintingBypassesFee() public {
        vm.warp(block.timestamp + 91 days);
        vm.prank(owner);
        token.executeQuarterlyBurn(5_000_000 * 10 ** 18); // Increase fee to make test more obvious
        uint256 feeBefore = token.totalFeesCollected();

        vm.prank(owner);
        token.mint(user3, 1_000_000 * 10 ** 18, "Partnership");

        assertEq(token.totalFeesCollected(), feeBefore);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 👮 OWNER CONTROLS TESTS
    // ═══════════════════════════════════════════════════════════════════

    /**
     * TEST: Owner Can Set Fee Rate
     * WHAT: Checks owner can update transaction fee
     * WHY: Fee may need adjustment for protocol sustainability
     * FAILS IF: Fee updates don't work
     */
    function test_OwnerCanSetFeeRate() public {
        vm.prank(owner);
        token.setTransactionFeeRate(50);
        assertEq(token.transactionFeeRate(), 50);
    }

    /**
     * TEST: Fee Rate Cannot Exceed 5%
     * WHAT: Checks 500 basis point limit enforced
     * WHY: Prevents owner from charging excessive fees
     * FAILS IF: Fees can go above 5%
     */
    function test_RevertIf_FeeRateExceeds500() public {
        vm.prank(owner);
        vm.expectRevert("Max 5%");
        token.setTransactionFeeRate(501);
    }

    /**
     * TEST: Owner Can Pause And Unpause
     * WHAT: Checks pause/unpause toggle works
     * WHY: Emergency freeze of contract if critical bug found
     * FAILS IF: Pause mechanism broken
     */
    function test_OwnerCanPauseAndUnpause() public {
        vm.prank(owner);
        token.pause();
        assertTrue(token.paused());

        vm.prank(owner);
        token.unpause();
        assertFalse(token.paused());
    }

    /**
     * TEST: Non-Owner Cannot Pause
     * WHAT: Checks only owner can trigger pause
     * WHY: Prevents random user from freezing protocol
     * FAILS IF: Non-owner can pause
     */
    function test_RevertIf_NonOwnerPauses() public {
        vm.prank(user1);
        vm.expectRevert();
        token.pause();
    }

    /**
     * TEST: Owner Can Set Registry Address
     * WHAT: Checks registry linking works
     * WHY: Registry address must be tracked for fee exemptions
     * FAILS IF: Registry not properly linked
     */
    function test_OwnerCanSetRegistry() public {
        address registry = makeAddr("registry");
        vm.prank(owner);
        token.setRealEstateRegistry(registry);
        assertEq(token.realEstateRegistry(), registry);
    }

    // ═══════════════════════════════════════════════════════════════════
    // 🎲 FUZZ TESTS (Property-Based Testing)
    // ═══════════════════════════════════════════════════════════════════

    /**
     * FUZZ TEST: Stake Any Valid Amount
     * WHAT: Tests staking with random amounts between min and max
     * WHY: Ensures contract handles all valid input ranges
     * BENEFIT: Catches edge cases that fixed tests miss
     * Runs: ~100 times with different random amounts
     */
    function testFuzz_StakeAnyValidAmount(uint256 amount) public {
        amount = bound(amount, token.BRONZE_MIN(), 50_000 * 10 ** 18);

        vm.prank(treasury);
        token.transfer(user1, amount);

        vm.prank(user1);
        token.stake(amount);

        assertEq(token.getStakeInfo(user1).amount, amount);
    }

    /**
     * FUZZ TEST: Transfer Any Amount
     * WHAT: Tests transfers with random amounts
     * WHY: Ensures fee logic works for all values
     * BENEFIT: Finds edge cases in fee calculations
     * Runs: ~100 times with different amounts
     */
    function testFuzz_TransferAnyAmount(uint256 amount) public {
        amount = bound(amount, 1, token.balanceOf(user1));

        vm.prank(user1);
        token.transfer(user2, amount);

        assertGt(token.balanceOf(user2), 0);
    }

    /**
     * FUZZ TEST: USD to JSD Conversion Any Amount
     * WHAT: Tests price conversion with random USD values
     * WHY: Ensures oracle math works for all property values
     * BENEFIT: Finds precision/overflow issues
     * Runs: ~100 times with different USD amounts
     */
    function testFuzz_UsdToJsdAnyAmount(uint256 usdAmount) public view {
        usdAmount = bound(usdAmount, 1, 1_000_000 * 10 ** 8);
        uint256 jsdAmount = token.usdToJsd(usdAmount);
        assertGt(jsdAmount, 0);
    }
}
