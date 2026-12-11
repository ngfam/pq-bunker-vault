// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Test, Vm} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {ERC20NoReturnMock} from "@openzeppelin/contracts/mocks/token/ERC20NoReturnMock.sol";
import {ERC20ReturnFalseMock} from "@openzeppelin/contracts/mocks/token/ERC20ReturnFalseMock.sol";
import {PQBunker} from "../src/PQBunker.sol";
import {PQBunkerFactory} from "../src/PQBunkerFactory.sol";
import {IPQBunker} from "../src/interfaces/IPQBunker.sol";

/// @dev Token whose `transfer` returns nothing, like USDT.
contract NoReturnToken is ERC20NoReturnMock {
    constructor() ERC20("NoReturn", "NRT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev Token whose `transfer` returns false instead of reverting, and moves nothing.
contract ReturnFalseToken is ERC20ReturnFalseMock {
    constructor() ERC20("ReturnFalse", "RFT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract PQBunkerTest is Test {
    bytes32 constant S_SEAL = keccak256("sSeal");
    bytes32 constant S_UNLOCK = keccak256("sUnlock");
    bytes32 constant HS_SEAL = keccak256(abi.encodePacked(S_SEAL));
    bytes32 constant HS_UNLOCK = keccak256(abi.encodePacked(S_UNLOCK));

    uint256 constant AMOUNT_A = 100e18;
    uint256 constant AMOUNT_B = 7;

    PQBunkerFactory factory;
    PQBunker bunker;
    ERC20Mock tokenA;
    ERC20Mock tokenB;

    address owner = makeAddr("owner");
    address recipient = makeAddr("recipient");
    address stranger = makeAddr("stranger");

    function setUp() public {
        factory = new PQBunkerFactory();
        vm.prank(owner);
        bunker = PQBunker(factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK));
        tokenA = new ERC20Mock();
        tokenB = new ERC20Mock();
        tokenA.mint(address(bunker), AMOUNT_A);
        tokenB.mint(address(bunker), AMOUNT_B);
    }

    /*//////////////////////////////////////////////////////////////
                             INITIAL STATE
    //////////////////////////////////////////////////////////////*/

    function test_InitialState() public view {
        assertEq(bunker.owner(), owner);
        assertEq(bunker.hsSeal(), HS_SEAL);
        assertEq(bunker.hsUnlock(), HS_UNLOCK);
        assertTrue(bunker.open());
    }

    function testFuzz_InitialState(address _owner, bytes32 _hsSeal, bytes32 _hsUnlock) public {
        vm.assume(_owner != address(0));
        vm.assume(_hsSeal != bytes32(0) && _hsUnlock != bytes32(0));
        vm.assume(_hsSeal != _hsUnlock);
        // The bunker from setUp already uses these.
        vm.assume(_hsSeal != HS_SEAL && _hsSeal != HS_UNLOCK);
        vm.assume(_hsUnlock != HS_SEAL && _hsUnlock != HS_UNLOCK);

        vm.prank(_owner);
        PQBunker b = PQBunker(factory.createPostQuantumBunker(_hsSeal, _hsUnlock));

        assertEq(b.owner(), _owner);
        assertEq(b.hsSeal(), _hsSeal);
        assertEq(b.hsUnlock(), _hsUnlock);
        assertTrue(b.open());
    }

    /// @dev Each clone has its own storage: state changes in one bunker do not leak into another.
    function test_ClonesDoNotShareState() public {
        vm.prank(owner);
        PQBunker other = PQBunker(factory.createPostQuantumBunker(keccak256("seal2"), keccak256("unlock2")));

        _registerAndClose(recipient);

        assertFalse(bunker.open());
        assertTrue(other.open());
        assertFalse(other.registered(_hScript(S_UNLOCK, recipient)));
    }

    /*//////////////////////////////////////////////////////////////
                                REGISTER
    //////////////////////////////////////////////////////////////*/

    function test_Register_EmitsAndCounts() public {
        bytes32 h = _hScript(S_UNLOCK, recipient);

        vm.expectEmit(address(bunker));
        emit IPQBunker.Registered(h);
        vm.prank(owner);
        bunker.register(h);

        assertTrue(bunker.open());
        assertTrue(bunker.registered(h));
        assertFalse(bunker.registered(keccak256("other")));
    }

    function test_Register_SameHashTwice() public {
        bytes32 a = keccak256("a");
        bytes32 b = keccak256("b");

        vm.startPrank(owner);
        bunker.register(a);
        bunker.register(b);
        // Registering the same hash again succeeds, emits again and changes nothing.
        vm.expectEmit(address(bunker));
        emit IPQBunker.Registered(b);
        bunker.register(b);
        vm.stopPrank();

        assertTrue(bunker.registered(a));
        assertTrue(bunker.registered(b));
    }

    /// @dev Each hash is tracked on its own: registering one says nothing about another.
    function test_Register_OnlyAffectsItsOwnHash() public {
        bytes32 mine = _hScript(S_UNLOCK, recipient);
        bytes32 other = _hScript(S_UNLOCK, stranger);
        assertFalse(bunker.registered(mine));
        assertFalse(bunker.registered(other));

        vm.prank(owner);
        bunker.register(other);

        assertTrue(bunker.registered(other));
        assertFalse(bunker.registered(mine));
    }

    function test_Register_RevertWhen_NotOwner() public {
        vm.prank(stranger);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        bunker.register(keccak256("a"));

        assertFalse(bunker.registered(keccak256("a")));
    }

    function test_Register_RevertWhen_Closed() public {
        _registerAndClose(recipient);

        vm.prank(owner);
        vm.expectRevert(IPQBunker.RegistrationIsClosed.selector);
        bunker.register(keccak256("late"));

        assertFalse(bunker.registered(keccak256("late")));
    }

    function test_Register_RevertWhen_ClosedAndNotOwner() public {
        _registerAndClose(recipient);

        // The open check comes first, so it is the one reported.
        vm.prank(stranger);
        vm.expectRevert(IPQBunker.RegistrationIsClosed.selector);
        bunker.register(keccak256("late"));
    }

    /*//////////////////////////////////////////////////////////////
                           CLOSE REGISTRATION
    //////////////////////////////////////////////////////////////*/

    function test_CloseRegistration_ByOwner() public {
        vm.prank(owner);
        bunker.register(keccak256("a"));

        vm.expectEmit(address(bunker));
        emit IPQBunker.RegistrationClosed();
        vm.prank(owner);
        bunker.closeRegistration(S_SEAL);

        assertFalse(bunker.open());
    }

    function test_CloseRegistration_RevertWhen_NotOwner() public {
        vm.prank(owner);
        bunker.register(keccak256("a"));

        // Knowing the seal secret is not enough.
        vm.prank(stranger);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        bunker.closeRegistration(S_SEAL);

        assertTrue(bunker.open());
    }

    function test_CloseRegistration_RevertWhen_NotOwnerAndNothingRegistered() public {
        // The owner check comes first, so it is the one reported.
        vm.prank(stranger);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        bunker.closeRegistration(S_SEAL);
    }

    function test_CloseRegistration_CanBeRepeated() public {
        _registerAndClose(recipient);

        vm.expectEmit(address(bunker));
        emit IPQBunker.RegistrationClosed();
        vm.prank(owner);
        bunker.closeRegistration(S_SEAL);

        assertFalse(bunker.open());
    }

    function test_CloseRegistration_RevertWhen_NothingRegistered() public {
        vm.prank(owner);
        vm.expectRevert(IPQBunker.NothingRegistered.selector);
        bunker.closeRegistration(S_SEAL);

        assertTrue(bunker.open());
    }

    function test_CloseRegistration_RevertWhen_InvalidSeal() public {
        vm.startPrank(owner);
        bunker.register(keccak256("a"));

        vm.expectRevert(IPQBunker.InvalidSeal.selector);
        bunker.closeRegistration(keccak256("wrong"));
        // Neither the unlock secret nor the commitment itself works as the seal.
        vm.expectRevert(IPQBunker.InvalidSeal.selector);
        bunker.closeRegistration(S_UNLOCK);
        vm.expectRevert(IPQBunker.InvalidSeal.selector);
        bunker.closeRegistration(HS_SEAL);
        vm.stopPrank();

        assertTrue(bunker.open());
    }

    /*//////////////////////////////////////////////////////////////
                                 UNLOCK
    //////////////////////////////////////////////////////////////*/

    function test_Unlock_TransfersAllTokensToRecipient() public {
        _registerAndClose(recipient);
        address[] memory tokens = _tokens();

        vm.expectEmit(address(bunker));
        emit IPQBunker.TokenTransferredOut(address(tokenA), recipient, AMOUNT_A);
        vm.expectEmit(address(bunker));
        emit IPQBunker.TokenTransferredOut(address(tokenB), recipient, AMOUNT_B);
        vm.expectEmit(address(bunker));
        emit IPQBunker.Unlocked(recipient, tokens);
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
        assertEq(tokenB.balanceOf(recipient), AMOUNT_B);
        assertEq(tokenA.balanceOf(address(bunker)), 0);
        assertEq(tokenB.balanceOf(address(bunker)), 0);
        // Nothing goes to the caller.
        assertEq(tokenA.balanceOf(owner), 0);
        assertEq(tokenB.balanceOf(owner), 0);
    }

    function testFuzz_Unlock_TransfersToRegisteredRecipient(address to, uint256 amount) public {
        vm.assume(to != address(0) && to != address(bunker));
        ERC20Mock token = new ERC20Mock();
        token.mint(address(bunker), amount);
        _registerAndClose(to);

        address[] memory tokens = new address[](1);
        tokens[0] = address(token);
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, to, tokens);

        assertEq(token.balanceOf(to), amount);
        assertEq(token.balanceOf(address(bunker)), 0);
    }

    function test_Unlock_OnlyListedTokensMove() public {
        _registerAndClose(recipient);
        address[] memory tokens = new address[](1);
        tokens[0] = address(tokenA);

        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
        assertEq(tokenB.balanceOf(recipient), 0);
        assertEq(tokenB.balanceOf(address(bunker)), AMOUNT_B);
    }

    function test_Unlock_SkipsZeroBalanceAndDuplicateTokens() public {
        _registerAndClose(recipient);
        ERC20Mock empty = new ERC20Mock();
        address[] memory tokens = new address[](3);
        tokens[0] = address(empty);
        tokens[1] = address(tokenA);
        tokens[2] = address(tokenA);

        vm.recordLogs();
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(_countLogs(vm.getRecordedLogs(), IPQBunker.TokenTransferredOut.selector), 1);
        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
        assertEq(empty.balanceOf(recipient), 0);
    }

    function test_Unlock_EmptyTokenList() public {
        _registerAndClose(recipient);
        address[] memory tokens = new address[](0);

        vm.expectEmit(address(bunker));
        emit IPQBunker.Unlocked(recipient, tokens);
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(tokenA.balanceOf(address(bunker)), AMOUNT_A);
        assertEq(tokenB.balanceOf(address(bunker)), AMOUNT_B);
    }

    function test_Unlock_CanBeRepeatedForLaterDeposits() public {
        _registerAndClose(recipient);
        address[] memory tokens = _tokens();

        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        tokenA.mint(address(bunker), 5);
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(tokenA.balanceOf(recipient), AMOUNT_A + 5);
        assertEq(tokenA.balanceOf(address(bunker)), 0);
    }

    function test_Unlock_EachRegisteredRecipientIsValid() public {
        address other = makeAddr("other");
        vm.startPrank(owner);
        bunker.register(_hScript(S_UNLOCK, recipient));
        bunker.register(_hScript(S_UNLOCK, other));
        bunker.closeRegistration(S_SEAL);

        address[] memory tokens = new address[](1);
        tokens[0] = address(tokenA);
        bunker.unlock(S_UNLOCK, recipient, tokens);
        tokens[0] = address(tokenB);
        bunker.unlock(S_UNLOCK, other, tokens);
        vm.stopPrank();

        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
        assertEq(tokenB.balanceOf(other), AMOUNT_B);
    }

    function test_Unlock_TokenWithoutReturnValue() public {
        NoReturnToken token = new NoReturnToken();
        token.mint(address(bunker), 55e6);
        _registerAndClose(recipient);

        address[] memory tokens = new address[](2);
        tokens[0] = address(token);
        tokens[1] = address(tokenA);

        vm.expectEmit(address(bunker));
        emit IPQBunker.TokenTransferredOut(address(token), recipient, 55e6);
        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, tokens);

        assertEq(token.balanceOf(recipient), 55e6);
        assertEq(token.balanceOf(address(bunker)), 0);
        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
    }

    /// @dev A token that reports failure by returning false must not be treated as transferred.
    /// The whole unlock reverts, and the owner can retry without the faulty token.
    function test_Unlock_RevertWhen_TokenReturnsFalse() public {
        ReturnFalseToken token = new ReturnFalseToken();
        token.mint(address(bunker), 9);
        _registerAndClose(recipient);

        address[] memory tokens = new address[](2);
        tokens[0] = address(tokenA);
        tokens[1] = address(token);

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, address(token)));
        bunker.unlock(S_UNLOCK, recipient, tokens);
        _assertFundsUntouched();
        assertEq(token.balanceOf(address(bunker)), 9);

        vm.prank(owner);
        bunker.unlock(S_UNLOCK, recipient, _tokens());
        assertEq(tokenA.balanceOf(recipient), AMOUNT_A);
        assertEq(tokenB.balanceOf(recipient), AMOUNT_B);
    }

    function test_Unlock_RevertWhen_RegistrationOpen() public {
        vm.startPrank(owner);
        bunker.register(_hScript(S_UNLOCK, recipient));

        vm.expectRevert(IPQBunker.RegistrationNotClosed.selector);
        bunker.unlock(S_UNLOCK, recipient, _tokens());
        vm.stopPrank();

        _assertFundsUntouched();
    }

    function test_Unlock_RevertWhen_NotOwner() public {
        _registerAndClose(recipient);

        vm.prank(stranger);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        bunker.unlock(S_UNLOCK, recipient, _tokens());

        // The registered recipient is not authorized either.
        vm.prank(recipient);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        bunker.unlock(S_UNLOCK, recipient, _tokens());

        _assertFundsUntouched();
    }

    function test_Unlock_RevertWhen_InvalidUnlockSecret() public {
        _registerAndClose(recipient);

        vm.startPrank(owner);
        vm.expectRevert(IPQBunker.InvalidUnlockSecret.selector);
        bunker.unlock(keccak256("wrong"), recipient, _tokens());
        // Neither the seal secret nor the commitment itself works as the unlock secret.
        vm.expectRevert(IPQBunker.InvalidUnlockSecret.selector);
        bunker.unlock(S_SEAL, recipient, _tokens());
        vm.expectRevert(IPQBunker.InvalidUnlockSecret.selector);
        bunker.unlock(HS_UNLOCK, recipient, _tokens());
        vm.stopPrank();

        _assertFundsUntouched();
    }

    function test_Unlock_RevertWhen_RecipientNotRegistered() public {
        _registerAndClose(recipient);

        vm.prank(owner);
        vm.expectRevert(IPQBunker.RecipientNotRegistered.selector);
        bunker.unlock(S_UNLOCK, stranger, _tokens());

        _assertFundsUntouched();
    }

    function test_Unlock_RevertWhen_RecipientRegisteredWithWrongSecret() public {
        vm.startPrank(owner);
        bunker.register(_hScript(keccak256("wrong"), recipient));
        bunker.register(_hScript(S_SEAL, recipient));
        bunker.register(keccak256(abi.encodePacked(recipient, S_UNLOCK)));
        bunker.closeRegistration(S_SEAL);

        vm.expectRevert(IPQBunker.RecipientNotRegistered.selector);
        bunker.unlock(S_UNLOCK, recipient, _tokens());
        vm.stopPrank();

        _assertFundsUntouched();
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _hScript(bytes32 sUnlock, address to) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(sUnlock, to));
    }

    function _registerAndClose(address to) internal {
        vm.startPrank(owner);
        bunker.register(_hScript(S_UNLOCK, to));
        bunker.closeRegistration(S_SEAL);
        vm.stopPrank();
    }

    function _tokens() internal view returns (address[] memory tokens) {
        tokens = new address[](2);
        tokens[0] = address(tokenA);
        tokens[1] = address(tokenB);
    }

    function _assertFundsUntouched() internal view {
        assertEq(tokenA.balanceOf(address(bunker)), AMOUNT_A);
        assertEq(tokenB.balanceOf(address(bunker)), AMOUNT_B);
    }

    function _countLogs(Vm.Log[] memory logs, bytes32 topic0) internal pure returns (uint256 count) {
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].topics[0] == topic0) ++count;
        }
    }
}
