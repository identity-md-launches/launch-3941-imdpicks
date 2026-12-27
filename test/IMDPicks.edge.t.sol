// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IMDPicks} from "src/IMDPicks.sol";

/// @dev ERC-20 recipients need no callback, even when their fallback rejects every call.
contract RejectingTokenRecipient {
    fallback() external {
        revert("no callbacks");
    }
}

/// @notice Complements the existing deployment and launch tests with boundary and rollback cases.
/// forge-config: default.fuzz.runs = 1000
contract IMDPicksEdgeCasesTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 ether;
    IMDPicks internal token;
    address internal deployer = makeAddr("edge-deployer");
    address internal alice = makeAddr("edge-alice");
    address internal bob = makeAddr("edge-bob");
    address internal carol = makeAddr("edge-carol");

    function setUp() public {
        vm.prank(deployer);
        token = new IMDPicks();
    }

    function test_defaultAllowancesAndZeroAddressBalance() public view {
        assertEq(token.balanceOf(address(0)), 0);
        assertEq(token.allowance(deployer, deployer), 0);
        assertEq(token.allowance(deployer, alice), 0);
        assertEq(token.allowance(alice, deployer), 0);
        assertEq(token.allowance(address(0), alice), 0);
        assertEq(token.allowance(alice, address(0)), 0);
    }

    function test_oneWeiRoundTripDoesNotRoundOrChargeFees() public {
        vm.prank(deployer);
        assertTrue(token.transfer(alice, 1));
        assertEq(token.balanceOf(alice), 1);
        assertEq(token.balanceOf(deployer), SUPPLY - 1);
        vm.prank(alice);
        assertTrue(token.transfer(deployer, 1));
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_zeroTransferEmitsAndLeavesAllAccountingUnchanged() public {
        bytes32 beforeState = _accountingHash();
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(alice, bob, 0);
        vm.prank(alice);
        assertTrue(token.transfer(bob, 0));
        assertEq(_accountingHash(), beforeState);
    }

    function test_zeroDelegatedTransferNeedsNoBalanceOrAllowance() public {
        bytes32 beforeState = _accountingHash();
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(alice, carol, 0);
        vm.prank(bob);
        assertTrue(token.transferFrom(alice, carol, 0));
        assertEq(_accountingHash(), beforeState);
    }

    function test_selfTransferOfEntireSupplyEmitsWithoutCreatingValue() public {
        bytes32 beforeState = _accountingHash();
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(deployer, deployer, SUPPLY);
        vm.prank(deployer);
        assertTrue(token.transfer(deployer, SUPPLY));
        assertEq(_accountingHash(), beforeState);
    }

    function test_selfTransferStillRejectsInsufficientBalance() public {
        _reject(
            alice,
            abi.encodeCall(token.transfer, (alice, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 0, 1)
        );
        _reject(
            deployer,
            abi.encodeCall(token.transfer, (deployer, SUPPLY + 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, deployer, SUPPLY, SUPPLY + 1)
        );
    }

    function test_zeroAmountStillRejectsZeroReceiverAndZeroSpender() public {
        _reject(
            alice,
            abi.encodeCall(token.transfer, (address(0), 0)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
        _reject(
            bob,
            abi.encodeCall(token.transferFrom, (alice, address(0), 0)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
        _reject(
            alice,
            abi.encodeCall(token.approve, (address(0), 0)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0))
        );
    }

    /// @dev The zero caller is synthetic: these are guard checks, not a claim that a wallet can be zero.
    function test_zeroSenderAndApproverGuards() public {
        _reject(
            address(0),
            abi.encodeCall(token.transfer, (alice, 0)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidSender.selector, address(0))
        );
        _reject(
            address(0),
            abi.encodeCall(token.approve, (alice, type(uint256).max)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0))
        );
    }

    function test_transferFromZeroOwnerCannotMintEvenForZeroAmount() public {
        // OZ validates the owner while spending the zero allowance, before its transfer guard.
        _reject(
            bob,
            abi.encodeCall(token.transferFrom, (address(0), alice, 0)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0))
        );
        _reject(
            bob,
            abi.encodeCall(token.transferFrom, (address(0), alice, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, bob, 0, 1)
        );
    }

    function test_ownerUsingTransferFromNeedsSelfApproval() public {
        _reject(
            deployer,
            abi.encodeCall(token.transferFrom, (deployer, alice, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, deployer, 0, 1)
        );
        _approve(deployer, deployer, 1);
        vm.prank(deployer);
        assertTrue(token.transferFrom(deployer, alice, 1));
        assertEq(token.balanceOf(deployer), SUPPLY - 1);
        assertEq(token.balanceOf(alice), 1);
        assertEq(token.allowance(deployer, deployer), 0);
    }

    function test_delegatedSelfTransferConsumesAllowanceWithoutMovingBalance() public {
        _approve(deployer, alice, 7);
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(deployer, deployer, 3);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, deployer, 3));
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.allowance(deployer, alice), 4);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_spenderCanBeRecipientWithoutDoubleCrediting() public {
        _approve(deployer, alice, SUPPLY);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, alice, SUPPLY));
        assertEq(token.balanceOf(deployer), 0);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.allowance(deployer, alice), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_directTransferDoesNotSpendAnyAllowance() public {
        _approve(deployer, alice, 7);
        _approve(deployer, deployer, 9);
        vm.prank(deployer);
        assertTrue(token.transfer(alice, SUPPLY));
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(deployer), 0);
        assertEq(token.allowance(deployer, alice), 7);
        assertEq(token.allowance(deployer, deployer), 9);
    }

    function test_maximumMinusOneAllowanceIsFinite() public {
        _approve(deployer, alice, type(uint256).max - 1);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 1));
        assertEq(token.allowance(deployer, alice), type(uint256).max - 2);
        assertEq(token.balanceOf(bob), 1);
    }

    function test_exhaustedAllowanceCannotBeReplayedAndCanBeReplaced() public {
        _approve(deployer, alice, 2);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 2));
        assertEq(token.allowance(deployer, alice), 0);
        _reject(
            alice,
            abi.encodeCall(token.transferFrom, (deployer, bob, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 0, 1)
        );
        _approve(deployer, alice, 1);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 1));
        assertEq(token.balanceOf(bob), 3);
        assertEq(token.balanceOf(deployer), SUPPLY - 3);
        assertEq(token.allowance(deployer, alice), 0);
    }

    function test_infiniteApprovalSurvivesSpendsThenCanBeRevoked() public {
        _approve(deployer, alice, type(uint256).max);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 1));
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 2));
        assertEq(token.allowance(deployer, alice), type(uint256).max);
        _approve(deployer, alice, 0);
        _reject(
            alice,
            abi.encodeCall(token.transferFrom, (deployer, bob, 1)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 0, 1)
        );
        _approve(deployer, alice, 4);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 4));
        assertEq(token.allowance(deployer, alice), 0);
        assertEq(token.balanceOf(bob), 7);
    }

    function test_approvalsAreIsolatedByBothOwnerAndSpender() public {
        _approve(deployer, alice, 10);
        _approve(deployer, bob, 20);
        _approve(alice, bob, 30);
        _approve(bob, deployer, 40);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, carol, 4));
        _approve(deployer, alice, 0);
        assertEq(token.allowance(deployer, alice), 0);
        assertEq(token.allowance(deployer, bob), 20);
        assertEq(token.allowance(alice, bob), 30);
        assertEq(token.allowance(bob, deployer), 40);
        assertEq(token.balanceOf(carol), 4);
        assertEq(token.balanceOf(deployer), SUPPLY - 4);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(bob), 0);
    }

    function test_failedZeroReceiverSpendRestoresFiniteAndInfiniteAllowance() public {
        _approve(deployer, alice, 12);
        _reject(
            alice,
            abi.encodeCall(token.transferFrom, (deployer, address(0), 7)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
        assertEq(token.allowance(deployer, alice), 12);
        _approve(deployer, alice, type(uint256).max);
        _reject(
            alice,
            abi.encodeCall(token.transferFrom, (deployer, address(0), 7)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0))
        );
    }

    function test_maximumAmountRevertsAsInsufficientBalanceWithoutOverflow() public {
        bytes memory failure =
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, deployer, SUPPLY, type(uint256).max);
        _reject(deployer, abi.encodeCall(token.transfer, (alice, type(uint256).max)), failure);
        _approve(deployer, alice, type(uint256).max);
        _reject(alice, abi.encodeCall(token.transferFrom, (deployer, bob, type(uint256).max)), failure);
    }

    function test_transferToTokenContractIsAccountedForNotBurned() public {
        vm.prank(deployer);
        assertTrue(token.transfer(address(token), 1));
        _approve(deployer, alice, SUPPLY - 1);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, address(token), SUPPLY - 1));
        assertEq(token.balanceOf(address(token)), SUPPLY);
        assertEq(token.balanceOf(deployer), 0);
        assertEq(token.allowance(deployer, alice), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_contractRecipientsNeedNoCallback() public {
        RejectingTokenRecipient recipient = new RejectingTokenRecipient();
        vm.prank(deployer);
        assertTrue(token.transfer(address(recipient), 1));
        _approve(deployer, alice, 2);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, address(recipient), 2));
        assertEq(token.balanceOf(address(recipient)), 3);
        assertEq(token.balanceOf(deployer), SUPPLY - 3);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_nonpayableSelectorsRejectValueWithoutChangingAccounting() public {
        vm.deal(alice, 1 ether);
        _approve(deployer, alice, 1);
        bytes[4] memory data = [
            abi.encodeCall(token.transfer, (bob, 0)),
            abi.encodeCall(token.approve, (bob, 1)),
            abi.encodeCall(token.transferFrom, (deployer, bob, 1)),
            abi.encodeCall(token.totalSupply, ())
        ];
        bytes32 beforeState = _accountingHash();
        for (uint256 i = 0; i < data.length; i++) {
            vm.prank(alice);
            (bool ok,) = address(token).call{value: 1}(data[i]);
            assertFalse(ok, "nonpayable selector accepted ETH");
            assertEq(_accountingHash(), beforeState);
            assertEq(alice.balance, 1 ether);
            assertEq(address(token).balance, 0);
        }
    }

    function test_truncatedCalldataAndNoncanonicalAddressesCannotChangeState() public {
        bytes[3] memory calls = [
            abi.encodeCall(token.transfer, (alice, 1)),
            abi.encodeCall(token.approve, (alice, 1)),
            abi.encodeCall(token.transferFrom, (deployer, alice, 1))
        ];
        bytes32 beforeState = _accountingHash();
        for (uint256 i = 0; i < calls.length; i++) {
            bytes memory data = calls[i];
            uint256 fullLength = data.length;
            for (uint256 length = 0; length < fullLength; length++) {
                assembly ("memory-safe") {
                    mstore(data, length)
                }
                vm.prank(deployer);
                (bool ok,) = address(token).call(data);
                assertFalse(ok, "truncated arguments were accepted");
            }
            assembly ("memory-safe") {
                mstore(data, fullLength)
            }
        }
        // The high 96 bits of an ABI address word must be zero.
        _reject(
            deployer, abi.encodePacked(token.transfer.selector, bytes32(type(uint256).max), bytes32(uint256(1))), ""
        );
        assertEq(_accountingHash(), beforeState);
    }

    function testFuzz_approveWithoutFundsOverwritesRatherThanAdds(uint256 first, uint256 second) public {
        _approve(alice, bob, first);
        _approve(alice, bob, second);
        assertEq(token.allowance(alice, bob), second);
        bytes32 afterState = _accountingHash();
        _approve(alice, bob, second);
        assertEq(_accountingHash(), afterState, "repeating approve changes accounting");
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_failedDelegatedSpendIsAtomic(uint256 held, uint256 excess, bool infinite) public {
        held = bound(held, 0, SUPPLY);
        uint256 requested = held + bound(excess, 1, type(uint256).max - held);
        vm.prank(deployer);
        assertTrue(token.transfer(alice, held));
        _approve(alice, bob, infinite ? type(uint256).max : requested);
        _reject(
            bob,
            abi.encodeCall(token.transferFrom, (alice, carol, requested)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, held, requested)
        );
    }

    function testFuzz_revocationBlocksEveryPositiveSpend(uint256 allowed, uint256 amount) public {
        allowed = bound(allowed, 1, type(uint256).max);
        amount = bound(amount, 1, SUPPLY);
        _approve(deployer, alice, allowed);
        _approve(deployer, alice, 0);
        _reject(
            alice,
            abi.encodeCall(token.transferFrom, (deployer, bob, amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 0, amount)
        );
    }

    function testFuzz_splitDelegatedSpendMatchesSingleSpend(uint256 amount, uint256 first, bool infinite) public {
        amount = bound(amount, 0, SUPPLY);
        first = bound(first, 0, amount);
        _approve(deployer, alice, infinite ? type(uint256).max : amount);
        uint256 snapshot = vm.snapshotState();
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, amount));
        bytes32 singleSpend = _accountingHash();
        assertTrue(vm.revertToStateAndDelete(snapshot));
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, first));
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, amount - first));
        assertEq(_accountingHash(), singleSpend, "splitting a payment changed the result");
        assertEq(token.balanceOf(bob), amount);
        assertEq(token.balanceOf(deployer), SUPPLY - amount);
        assertEq(token.allowance(deployer, alice), infinite ? type(uint256).max : 0);
    }

    function testFuzz_repeatedTransferRoundTripsRestoreAccounting(uint256 amount, uint256 cycles) public {
        amount = bound(amount, 0, SUPPLY);
        cycles = bound(cycles, 1, 8);
        _approve(deployer, bob, 17);
        bytes32 beforeState = _accountingHash();
        for (uint256 i = 0; i < cycles; i++) {
            vm.prank(deployer);
            assertTrue(token.transfer(alice, amount));
            vm.prank(alice);
            assertTrue(token.transfer(deployer, amount));
            assertEq(_accountingHash(), beforeState, "round trip charged a fee or created value");
        }
    }

    function _approve(address owner, address spender, uint256 amount) internal {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Approval(owner, spender, amount);
        vm.prank(owner);
        assertTrue(token.approve(spender, amount));
        assertEq(token.allowance(owner, spender), amount);
    }

    function _reject(address caller, bytes memory data, bytes memory expectedError) internal {
        bytes32 beforeState = _accountingHash();
        vm.prank(caller);
        (bool ok, bytes memory returned) = address(token).call(data);
        assertFalse(ok, "invalid operation succeeded");
        assertEq(returned, expectedError, "unexpected revert data");
        assertEq(_accountingHash(), beforeState, "reverted call changed balances, allowances or supply");
    }

    /// @dev All recipients and approval pairs used by these rollback tests, including the zero address.
    function _accountingHash() internal view returns (bytes32) {
        address[6] memory accounts = [deployer, alice, bob, carol, address(token), address(0)];
        uint256[6] memory balances;
        uint256[36] memory allowances;
        for (uint256 i = 0; i < accounts.length; i++) {
            balances[i] = token.balanceOf(accounts[i]);
            for (uint256 j = 0; j < accounts.length; j++) {
                allowances[i * accounts.length + j] = token.allowance(accounts[i], accounts[j]);
            }
        }
        return keccak256(abi.encode(token.totalSupply(), balances, allowances));
    }
}
