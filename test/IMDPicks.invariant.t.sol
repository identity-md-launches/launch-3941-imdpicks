// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IMDPicks} from "../src/IMDPicks.sol";

/// @notice Drives successful and rejected operations among five holders and a passive token sink.
/// @dev The ledger starts from the specified constructor allocation, never from balanceOf().
/// Inputs are bounded against that ledger so an incorrect token balance cannot hide a defect.
contract Handler is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 ether;

    IMDPicks public immutable token;
    address[] public actors;
    uint256 public calls;
    uint256 public successfulMoves;
    uint256 public rejectedCalls;
    mapping(address => uint256) public received;
    mapping(address => uint256) public sent;
    mapping(address => mapping(address => uint256)) public expectedAllowance;

    constructor(IMDPicks token_, address[] memory actors_) {
        token = token_;
        actors = actors_;
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function expectedBalance(address account) public view returns (uint256) {
        uint256 initial = account == actors[0] ? SUPPLY : 0;
        return initial + received[account] - sent[account];
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = _actor(fromSeed);
        address to = _recipient(toSeed);
        amount = bound(amount, 0, expectedBalance(from));
        _transfer(from, to, amount);
        calls++;
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount) external {
        _approve(_actor(ownerSeed), _actor(spenderSeed), amount);
        calls++;
    }

    function revoke(uint256 ownerSeed, uint256 spenderSeed) external {
        _approve(_actor(ownerSeed), _actor(spenderSeed), 0);
        calls++;
    }

    function transferFrom(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amount) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        address to = _recipient(toSeed);
        uint256 balance = expectedBalance(owner);
        uint256 allowed = expectedAllowance[owner][spender];
        amount = bound(amount, 0, balance < allowed ? balance : allowed);
        _transferFrom(owner, spender, to, amount);
        calls++;
    }

    /// @dev Exercises a nonzero delegated spend without relying on an earlier random approval.
    function approveAndSpend(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 amount, bool infinite)
        external
    {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 balance = expectedBalance(owner);
        amount = bound(amount, balance == 0 ? 0 : 1, balance);
        _approve(owner, spender, infinite ? type(uint256).max : amount);
        _transferFrom(owner, spender, _recipient(toSeed), amount);
        calls++;
    }

    function transferFullBalance(uint256 fromSeed, uint256 toSeed) external {
        address from = _actor(fromSeed);
        _transfer(from, _recipient(toSeed), expectedBalance(from));
        calls++;
    }

    /// @dev A self-transfer still checks the balance and emits Transfer, but creates no value.
    function selfTransfer(uint256 ownerSeed, uint256 amount) external {
        address owner = _actor(ownerSeed);
        _transfer(owner, owner, bound(amount, 0, expectedBalance(owner)));
        calls++;
    }

    /// @dev The two token calls and the conservation check execute together in one handler call.
    function roundTrip(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        uint256 fromBefore = expectedBalance(from);
        uint256 toBefore = expectedBalance(to);
        amount = bound(amount, 0, fromBefore);
        _transfer(from, to, amount);
        _transfer(to, from, amount);
        assertEq(token.balanceOf(from), fromBefore, "round trip changed the sender's balance");
        assertEq(token.balanceOf(to), toBefore, "round trip changed the other holder's balance");
        calls++;
    }

    function rejectOverBalance(uint256 ownerSeed, uint256 toSeed, uint256 extra) external {
        address owner = _actor(ownerSeed);
        uint256 balance = expectedBalance(owner);
        uint256 amount = balance + bound(extra, 1, type(uint256).max - balance);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, owner, balance, amount));
        vm.prank(owner);
        token.transfer(_recipient(toSeed), amount);
        rejectedCalls++;
        calls++;
    }

    function rejectOverAllowance(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, uint256 allowed) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        allowed = bound(allowed, 0, SUPPLY - 1);
        _approve(owner, spender, allowed);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, allowed + 1)
        );
        vm.prank(spender);
        token.transferFrom(owner, _recipient(toSeed), allowed + 1);
        rejectedCalls++;
        calls++;
    }

    /// @dev Reverts after the allowance path: the invariant must catch any unrolled-back spend.
    function rejectDelegatedOverBalance(uint256 ownerSeed, uint256 spenderSeed, uint256 toSeed, bool infinite)
        external
    {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        uint256 balance = expectedBalance(owner);
        uint256 amount = balance + 1;
        _approve(owner, spender, infinite ? type(uint256).max : amount);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, owner, balance, amount));
        vm.prank(spender);
        token.transferFrom(owner, _recipient(toSeed), amount);
        rejectedCalls++;
        calls++;
    }

    function rejectZeroReceiver(uint256 ownerSeed, uint256 spenderSeed, uint256 amount, bool delegated) external {
        address owner = _actor(ownerSeed);
        address spender = _actor(spenderSeed);
        amount = bound(amount, 0, expectedBalance(owner));
        if (delegated) _approve(owner, spender, amount);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(delegated ? spender : owner);
        if (delegated) token.transferFrom(owner, address(0), amount);
        else token.transfer(address(0), amount);
        rejectedCalls++;
        calls++;
    }

    function rejectZeroSpender(uint256 ownerSeed, uint256 amount) external {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        vm.prank(_actor(ownerSeed));
        token.approve(address(0), amount);
        rejectedCalls++;
        calls++;
    }

    function _transfer(address from, address to, uint256 amount) private {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(from, to, amount);
        vm.prank(from);
        assertTrue(token.transfer(to, amount), "transfer must return true");
        _recordMove(from, to, amount);
    }

    function _approve(address owner, address spender, uint256 amount) private {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Approval(owner, spender, amount);
        vm.prank(owner);
        assertTrue(token.approve(spender, amount), "approve must return true");
        expectedAllowance[owner][spender] = amount;
    }

    function _transferFrom(address owner, address spender, address to, uint256 amount) private {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(owner, to, amount);
        vm.prank(spender);
        assertTrue(token.transferFrom(owner, to, amount), "transferFrom must return true");
        if (expectedAllowance[owner][spender] != type(uint256).max) expectedAllowance[owner][spender] -= amount;
        _recordMove(owner, to, amount);
    }

    function _recordMove(address from, address to, uint256 amount) private {
        // Gross credits and debits also reconcile self-transfers; neither is read from the token.
        sent[from] += amount;
        received[to] += amount;
        if (amount > 0) successfulMoves++;
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }

    function _recipient(uint256 seed) private view returns (address) {
        uint256 index = seed % (actors.length + 1);
        // A token can hold its own tokens. It is a sink, never an impersonated sender.
        return index == actors.length ? address(token) : actors[index];
    }
}

/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 64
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

        // Fund every actor through the actual API so all actions can immediately move value.
        for (uint256 i = 1; i < actors.length; i++) {
            handler.transfer(0, i, SUPPLY / actors.length);
        }

        bytes4[] memory selectors = new bytes4[](13);
        selectors[0] = Handler.transfer.selector;
        selectors[1] = Handler.approve.selector;
        selectors[2] = Handler.transferFrom.selector;
        selectors[3] = Handler.revoke.selector;
        selectors[4] = Handler.approveAndSpend.selector;
        selectors[5] = Handler.transferFullBalance.selector;
        selectors[6] = Handler.selfTransfer.selector;
        selectors[7] = Handler.roundTrip.selector;
        selectors[8] = Handler.rejectOverBalance.selector;
        selectors[9] = Handler.rejectOverAllowance.selector;
        selectors[10] = Handler.rejectDelegatedOverBalance.selector;
        selectors[11] = Handler.rejectZeroReceiver.selector;
        selectors[12] = Handler.rejectZeroSpender.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_totalSupplyIsFixed() public view {
        assertEq(token.totalSupply(), SUPPLY);
    }

    function invariant_holdersAccountForTheWholeSupply() public view {
        uint256 sum = token.balanceOf(address(token));
        for (uint256 i = 0; i < actors.length; i++) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, SUPPLY);
    }

    function invariant_eachBalanceMatchesAuthorizedTransfers() public view {
        for (uint256 i = 0; i < actors.length; i++) {
            assertEq(token.balanceOf(actors[i]), handler.expectedBalance(actors[i]), "holder ledger mismatch");
        }
        assertEq(token.balanceOf(address(token)), handler.expectedBalance(address(token)), "sink ledger mismatch");
        assertEq(token.balanceOf(address(0)), 0, "zero address must never acquire tokens");
        assertEq(token.balanceOf(address(handler)), 0, "handler must never receive tokens");
    }

    function invariant_allowancesMatchOnlyApprovalsAndAuthorizedSpends() public view {
        for (uint256 i = 0; i < actors.length; i++) {
            for (uint256 j = 0; j < actors.length; j++) {
                assertEq(
                    token.allowance(actors[i], actors[j]),
                    handler.expectedAllowance(actors[i], actors[j]),
                    "allowance ledger mismatch"
                );
            }
            assertEq(token.allowance(actors[i], address(0)), 0);
            assertEq(token.allowance(address(0), actors[i]), 0);
            assertEq(token.allowance(address(token), actors[i]), 0);
            assertEq(token.allowance(actors[i], address(token)), 0);
        }
    }

    /// @dev Liveness after each random sequence: any remaining holder can move its whole balance.
    function afterInvariant() public {
        assertGt(handler.calls(), actors.length - 1, "random actions must execute beyond setup");
        for (uint256 i = 0; i < actors.length; i++) {
            handler.transferFullBalance(i, (i + 1) % actors.length);
        }
        invariant_totalSupplyIsFixed();
        invariant_holdersAccountForTheWholeSupply();
        invariant_eachBalanceMatchesAuthorizedTransfers();
        invariant_allowancesMatchOnlyApprovalsAndAuthorizedSpends();
    }

    /// @dev Pins nonzero model transitions and rejection branches independently of random selection.
    function test_handlerExercisesAccountingAndRejections() public {
        handler.approveAndSpend(0, 1, 2, 1, false);
        handler.approveAndSpend(2, 3, 0, 1, true);
        handler.transferFrom(2, 3, 2, 1);
        handler.revoke(2, 3);
        handler.selfTransfer(1, 1);
        handler.roundTrip(1, 2, 1);
        handler.rejectOverBalance(0, 1, 1);
        handler.rejectOverAllowance(0, 1, 2, 1);
        handler.rejectDelegatedOverBalance(0, 1, 2, false);
        handler.rejectDelegatedOverBalance(0, 1, 2, true);
        handler.rejectZeroReceiver(0, 1, 0, false);
        handler.rejectZeroReceiver(0, 1, 1, true);
        handler.rejectZeroSpender(0, type(uint256).max);
        handler.transfer(0, actors.length, 1);
        assertGt(token.balanceOf(address(token)), 0, "the sink must be reachable");
        assertGt(handler.successfulMoves(), actors.length - 1);
        assertEq(handler.rejectedCalls(), 7);
        afterInvariant();
    }
}
