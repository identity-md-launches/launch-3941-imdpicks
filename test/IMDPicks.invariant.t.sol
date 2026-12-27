// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IMDPicks} from "../src/IMDPicks.sol";

/// @notice Drives transfers, approvals and delegated transfers between a closed set of holders.
contract Handler is Test {
    IMDPicks public immutable token;
    address[] public actors;
    uint256 public calls;

    constructor(IMDPicks token_, address[] memory actors_) {
        token = token_;
        actors = actors_;
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        amount = bound(amount, 0, token.balanceOf(from));
        vm.prank(from);
        token.transfer(to, amount);
        calls++;
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount) external {
        vm.prank(_actor(ownerSeed));
        token.approve(_actor(spenderSeed), amount);
        calls++;
    }

    function transferFrom(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amount) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        address to = _actor(toSeed);
        uint256 balance = token.balanceOf(owner);
        uint256 allowed = token.allowance(owner, spender);
        amount = bound(amount, 0, balance < allowed ? balance : allowed);
        vm.prank(spender);
        token.transferFrom(owner, to, amount);
        calls++;
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }
}

contract IMDPicksInvariantTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 ether;

    IMDPicks internal token;
    Handler internal handler;
    address[] internal actors;

    function setUp() public {
        actors.push(makeAddr("factory"));
        actors.push(makeAddr("alice"));
        actors.push(makeAddr("bob"));
        actors.push(makeAddr("carol"));
        actors.push(makeAddr("dave"));

        vm.prank(actors[0]);
        token = new IMDPicks();
        handler = new Handler(token, actors);

        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = Handler.transfer.selector;
        selectors[1] = Handler.approve.selector;
        selectors[2] = Handler.transferFrom.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_totalSupplyIsFixed() public view {
        assertEq(token.totalSupply(), SUPPLY);
    }

    function invariant_holdersAccountForTheWholeSupply() public view {
        uint256 sum;
        for (uint256 i = 0; i < actors.length; i++) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, SUPPLY);
    }

    function invariant_tokenHoldsNothingItself() public view {
        assertEq(token.balanceOf(address(token)), 0);
        assertEq(address(token).balance, 0);
    }
}
