// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IMDPicks} from "../src/IMDPicks.sol";

/// @notice Stands in for a factory that deploys the token from its creation code with CREATE2 and then pays
/// the supply out, as the launch does.
contract FactoryStandIn {
    function deploy(bytes memory code, bytes32 salt) external returns (address deployed) {
        assembly ("memory-safe") {
            deployed := create2(0, add(code, 32), mload(code), salt)
        }
        require(deployed != address(0), "constructor failed");
    }

    function move(IERC20 token, address to, uint256 amount) external returns (bool) {
        return token.transfer(to, amount);
    }
}

contract IMDPicksTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 ether;

    IMDPicks internal token;

    address internal deployer = makeAddr("deployer");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    function setUp() public {
        vm.prank(deployer);
        token = new IMDPicks();
    }

    // ---------------------------------------------------------------- metadata and supply

    function test_metadata() public view {
        assertEq(token.name(), "IMDPicks");
        assertEq(token.symbol(), "IMDPICKS");
        assertEq(token.decimals(), 18);
    }

    function test_supplyIsOneBillionWith18Decimals() public view {
        assertEq(token.TOTAL_SUPPLY(), 1_000_000_000 * 10 ** 18);
        assertEq(token.TOTAL_SUPPLY(), SUPPLY);
        assertEq(token.totalSupply(), 1_000_000_000_000_000_000_000_000_000);
    }

    function test_wholeSupplyMintedToDeployer() public view {
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(address(token)), 0);
    }

    function test_constructorEmitsSingleMintTransfer() public {
        vm.recordLogs();
        vm.prank(carol);
        IMDPicks fresh = new IMDPicks();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "exactly one event: the mint");
        assertEq(logs[0].emitter, address(fresh));
        assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"));
        assertEq(logs[0].topics[1], bytes32(0));
        assertEq(logs[0].topics[2], bytes32(uint256(uint160(carol))));
        assertEq(abi.decode(logs[0].data, (uint256)), SUPPLY);
    }

    function test_mintsToMsgSenderNotTxOrigin() public {
        // A contract deployer (the launch factory) receives the supply, not the wallet that sent the transaction.
        FactoryStandIn factory = new FactoryStandIn();
        vm.prank(alice, alice);
        address deployed = factory.deploy(type(IMDPicks).creationCode, bytes32(uint256(7)));
        IMDPicks t = IMDPicks(deployed);
        assertEq(t.balanceOf(address(factory)), SUPPLY);
        assertEq(t.balanceOf(alice), 0);
        assertEq(t.totalSupply(), SUPPLY);
    }

    function test_creationCodeTakesNoConstructorArguments() public {
        // Appending anything to the creation code is unnecessary: the bare creation code deploys a working token.
        FactoryStandIn factory = new FactoryStandIn();
        address a = factory.deploy(type(IMDPicks).creationCode, bytes32(uint256(1)));
        address b = factory.deploy(type(IMDPicks).creationCode, bytes32(uint256(2)));
        assertTrue(a != b);
        assertEq(a.codehash, b.codehash);
        assertEq(a.codehash, address(token).codehash);
    }

    // ---------------------------------------------------------------- transfer

    function test_transferMovesExactAmount() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(deployer, alice, 123 ether);
        vm.prank(deployer);
        assertTrue(token.transfer(alice, 123 ether));
        assertEq(token.balanceOf(alice), 123 ether);
        assertEq(token.balanceOf(deployer), SUPPLY - 123 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_transferWholeBalance() public {
        vm.prank(deployer);
        token.transfer(alice, SUPPLY);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(deployer), 0);
    }

    function test_transferZeroAmountSucceeds() public {
        vm.prank(alice);
        assertTrue(token.transfer(bob, 0));
        assertEq(token.balanceOf(bob), 0);
    }

    function test_transferToSelfLeavesBalance() public {
        vm.prank(deployer);
        assertTrue(token.transfer(deployer, 5 ether));
        assertEq(token.balanceOf(deployer), SUPPLY);
    }

    function test_revertWhen_transferExceedsBalance() public {
        vm.prank(deployer);
        token.transfer(alice, 10 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 10 ether, 11 ether)
        );
        vm.prank(alice);
        token.transfer(bob, 11 ether);
    }

    function test_revertWhen_transferFromEmptyAccount() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, bob, 0, 1));
        vm.prank(bob);
        token.transfer(alice, 1);
    }

    function test_revertWhen_transferToZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(deployer);
        token.transfer(address(0), 1 ether);
        assertEq(token.totalSupply(), SUPPLY, "sending to the zero address is not a burn");
    }

    function test_revertWhen_deployerTriesToSendMoreThanSupply() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, deployer, SUPPLY, SUPPLY + 1)
        );
        vm.prank(deployer);
        token.transfer(alice, SUPPLY + 1);
    }

    // ---------------------------------------------------------------- approve / transferFrom

    function test_approveSetsAllowanceAndEmits() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Approval(deployer, alice, 50 ether);
        vm.prank(deployer);
        assertTrue(token.approve(alice, 50 ether));
        assertEq(token.allowance(deployer, alice), 50 ether);
    }

    function test_approveOverwritesPreviousAllowance() public {
        vm.startPrank(deployer);
        token.approve(alice, 50 ether);
        token.approve(alice, 7 ether);
        vm.stopPrank();
        assertEq(token.allowance(deployer, alice), 7 ether);
    }

    function test_transferFromSpendsAllowance() public {
        vm.prank(deployer);
        token.approve(alice, 50 ether);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 20 ether));
        assertEq(token.balanceOf(bob), 20 ether);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(deployer), SUPPLY - 20 ether);
        assertEq(token.allowance(deployer, alice), 30 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_infiniteAllowanceIsNotDecreased() public {
        vm.prank(deployer);
        token.approve(alice, type(uint256).max);
        vm.prank(alice);
        token.transferFrom(deployer, bob, 20 ether);
        assertEq(token.allowance(deployer, alice), type(uint256).max);
    }

    function test_revertWhen_transferFromWithoutAllowance() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 0, 1));
        vm.prank(alice);
        token.transferFrom(deployer, alice, 1);
        assertEq(token.balanceOf(deployer), SUPPLY);
    }

    function test_revertWhen_transferFromExceedsAllowance() public {
        vm.prank(deployer);
        token.approve(alice, 5 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 5 ether, 5 ether + 1)
        );
        vm.prank(alice);
        token.transferFrom(deployer, bob, 5 ether + 1);
    }

    function test_revertWhen_transferFromExceedsBalance() public {
        vm.prank(deployer);
        token.transfer(alice, 1 ether);
        vm.prank(alice);
        token.approve(bob, 10 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 1 ether, 2 ether));
        vm.prank(bob);
        token.transferFrom(alice, carol, 2 ether);
        assertEq(token.allowance(alice, bob), 10 ether, "a reverted spend leaves the allowance");
    }

    function test_revertWhen_transferFromToZeroAddress() public {
        vm.prank(deployer);
        token.approve(alice, 5 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(alice);
        token.transferFrom(deployer, address(0), 1 ether);
    }

    function test_revertWhen_approveZeroSpender() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        vm.prank(deployer);
        token.approve(address(0), 1 ether);
    }

    function test_deployerHasNoPowerOverHolders() public {
        // The deployer is an ordinary holder once it has paid tokens out: it cannot pull them back.
        vm.prank(deployer);
        token.transfer(alice, 100 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, deployer, 0, 1));
        vm.prank(deployer);
        token.transferFrom(alice, deployer, 1);
        assertEq(token.balanceOf(alice), 100 ether);
    }

    // ---------------------------------------------------------------- launch flows are exact

    function test_launchFlowsMoveExactAmounts() public {
        // 10% to the swarm's distributor, 80% to the pool, the remaining 10% to the requester, then a claim.
        FactoryStandIn factory = new FactoryStandIn();
        IMDPicks t = IMDPicks(factory.deploy(type(IMDPicks).creationCode, bytes32(uint256(42))));
        address distributor = makeAddr("distributor");
        address poolManager = makeAddr("poolManager");
        address remainderTo = makeAddr("remainderTo");

        uint256 swarm = (SUPPLY * 1_000) / 10_000;
        uint256 pool = (SUPPLY * 8_000) / 10_000;
        uint256 remainder = SUPPLY - swarm - pool;

        assertTrue(factory.move(t, distributor, swarm));
        assertTrue(factory.move(t, poolManager, pool));
        assertTrue(factory.move(t, remainderTo, remainder));

        assertEq(t.balanceOf(distributor), swarm, "swarm share short");
        assertEq(t.balanceOf(poolManager), pool, "pool seed short");
        assertEq(t.balanceOf(remainderTo), remainder, "remainder short");
        assertEq(remainder, SUPPLY / 10);
        assertEq(t.balanceOf(address(factory)), 0, "factory paid everything out");

        vm.prank(distributor);
        assertTrue(t.transfer(alice, swarm));
        assertEq(t.balanceOf(alice), swarm, "claim short");
        assertEq(t.balanceOf(distributor), 0);

        // A swap out of and back into the pool manager moves exactly what it says.
        vm.prank(poolManager);
        t.transfer(bob, 1_234 ether);
        vm.prank(bob);
        t.transfer(poolManager, 1_234 ether);
        assertEq(t.balanceOf(poolManager), pool);
        assertEq(t.balanceOf(bob), 0);
        assertEq(t.totalSupply(), SUPPLY);
    }

    // ---------------------------------------------------------------- nothing privileged exists

    function test_noMintBurnOrAdminEntryPointExists() public {
        vm.prank(deployer);
        token.transfer(alice, 1_000 ether);

        // Encode each real ABI shape: an address in a bool slot could reject during decoding
        // even if the privileged function existed. Exercise both boolean values as well.
        bytes[29] memory payloads = [
            abi.encodeWithSignature("mint(address,uint256)", alice, 1 ether),
            abi.encodeWithSignature("mint(uint256)", 1 ether),
            abi.encodeWithSignature("mint()"),
            abi.encodeWithSignature("issue(uint256)", 1 ether),
            abi.encodeWithSignature("burn(uint256)", 1 ether),
            abi.encodeWithSignature("burnFrom(address,uint256)", alice, 1 ether),
            abi.encodeWithSignature("owner()"),
            abi.encodeWithSignature("setOwner(address)", alice),
            abi.encodeWithSignature("transferOwnership(address)", alice),
            abi.encodeWithSignature("renounceOwnership()"),
            abi.encodeWithSignature("upgradeTo(address)", alice),
            abi.encodeWithSignature("initialize(address)", alice),
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("unpause()"),
            abi.encodeWithSignature("setMinter(address)", alice),
            abi.encodeWithSignature("blacklist(address)", alice),
            abi.encodeWithSignature("blocklist(address)", alice),
            abi.encodeWithSignature("freeze(address)", alice),
            abi.encodeWithSignature("freezeAccount(address)", alice),
            abi.encodeWithSignature("setBlacklist(address,bool)", alice, true),
            abi.encodeWithSignature("setBlacklist(address,bool)", alice, false),
            abi.encodeWithSignature("lock(address)", alice),
            abi.encodeWithSignature("disableTransfers()"),
            abi.encodeWithSignature("setTransfersEnabled(bool)", true),
            abi.encodeWithSignature("setTransfersEnabled(bool)", false),
            abi.encodeWithSignature("seize(address)", alice),
            abi.encodeWithSignature("seize(address,uint256)", alice, 1 ether),
            abi.encodeWithSignature("setBlocked(address,bool)", alice, true),
            abi.encodeWithSignature("setBlocked(address,bool)", alice, false)
        ];
        address[3] memory callers = [deployer, alice, address(this)];
        for (uint256 i = 0; i < payloads.length; i++) {
            for (uint256 c = 0; c < callers.length; c++) {
                vm.prank(callers[c]);
                (bool ok,) = address(token).call(payloads[i]);
                assertFalse(ok, "an unimplemented mint, burn or admin selector succeeded");
            }
        }
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(alice), 1_000 ether);
        assertEq(token.balanceOf(deployer), SUPPLY - 1_000 ether);

        vm.prank(alice);
        assertTrue(token.transfer(bob, 500 ether));
        assertEq(token.balanceOf(bob), 500 ether);
    }

    function test_revertWhen_etherIsSentToToken() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(token).call{value: 1 ether}("");
        assertFalse(ok, "the token has no receive or fallback");
        assertEq(address(token).balance, 0);
    }

    function test_revertWhen_unknownSelectorIsCalled() public {
        (bool ok,) = address(token).call(abi.encodeWithSignature("doesNotExist()"));
        assertFalse(ok);
    }

    /// @dev Walks the reachable runtime code the way the launch floor does: no DELEGATECALL, CALLCODE or
    /// SELFDESTRUCT, and additionally no CALL, STATICCALL, CREATE or CREATE2, since the token calls nothing.
    function test_runtimeCodeHasNoCallsDelegatecallsOrSelfdestruct() public view {
        bytes memory runtime = address(token).code;
        assertGt(runtime.length, 0);
        assertLe(runtime.length, 24_576, "EIP-170");
        bool reachable = true;
        for (uint256 i = 0; i < runtime.length; i++) {
            uint8 op = uint8(runtime[i]);
            if (op == 0x5B) reachable = true;
            if (op >= 0x60 && op <= 0x7F) {
                i += (op - 0x5F);
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xF4, "DELEGATECALL");
                assertTrue(op != 0xF2, "CALLCODE");
                assertTrue(op != 0xFF, "SELFDESTRUCT");
                assertTrue(op != 0xF1, "CALL");
                assertTrue(op != 0xFA, "STATICCALL");
                assertTrue(op != 0xF0, "CREATE");
                assertTrue(op != 0xF5, "CREATE2");
            }
            if (op == 0x00 || op == 0x56 || op == 0xF3 || op == 0xFD || op == 0xFE || op == 0xFF) reachable = false;
        }
    }

    // ---------------------------------------------------------------- fuzz

    function testFuzz_transferConservesBalances(address to, uint256 amount) public {
        vm.assume(to != address(0) && to != deployer);
        amount = bound(amount, 0, SUPPLY);
        vm.prank(deployer);
        assertTrue(token.transfer(to, amount));
        assertEq(token.balanceOf(to), amount);
        assertEq(token.balanceOf(deployer), SUPPLY - amount);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_revertWhen_transferExceedsBalance(address from, address to, uint256 held, uint256 extra) public {
        vm.assume(from != address(0) && from != deployer && to != address(0));
        held = bound(held, 0, SUPPLY);
        extra = bound(extra, 1, type(uint256).max - held);
        vm.prank(deployer);
        token.transfer(from, held);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, held, held + extra)
        );
        vm.prank(from);
        token.transfer(to, held + extra);
    }

    function testFuzz_transferFromSpendsExactly(address spender, address to, uint256 allowed, uint256 amount) public {
        vm.assume(spender != address(0) && to != address(0) && to != deployer);
        allowed = bound(allowed, 0, type(uint256).max - 1);
        amount = bound(amount, 0, allowed < SUPPLY ? allowed : SUPPLY);
        vm.prank(deployer);
        token.approve(spender, allowed);
        vm.prank(spender);
        assertTrue(token.transferFrom(deployer, to, amount));
        assertEq(token.balanceOf(to), amount);
        assertEq(token.balanceOf(deployer), SUPPLY - amount);
        assertEq(token.allowance(deployer, spender), allowed - amount);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_revertWhen_transferFromExceedsAllowance(address spender, uint256 allowed, uint256 amount) public {
        vm.assume(spender != address(0));
        allowed = bound(allowed, 0, SUPPLY - 1);
        amount = bound(amount, allowed + 1, SUPPLY);
        vm.prank(deployer);
        token.approve(spender, allowed);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, amount)
        );
        vm.prank(spender);
        token.transferFrom(deployer, bob, amount);
    }

    function testFuzz_arbitraryCalldataNeverChangesSupply(address caller, bytes calldata data) public {
        vm.assume(caller != address(0));
        vm.prank(caller);
        (bool ok,) = address(token).call(data);
        ok;
        assertEq(token.totalSupply(), SUPPLY);
    }
}
