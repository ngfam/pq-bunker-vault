// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {PQBunker} from "../src/PQBunker.sol";
import {PQBunkerFactory} from "../src/PQBunkerFactory.sol";
import {IPQBunker} from "../src/interfaces/IPQBunker.sol";
import {IPQBunkerFactory} from "../src/interfaces/IPQBunkerFactory.sol";

/// @notice End-to-end flows: two users, several bunkers each, a mix of unique and shared tokens.
contract PQBunkerE2ETest is Test {
    uint256 constant BUNKERS_PER_USER = 3;
    uint256 constant SHARED_TOKENS = 3;
    uint256 constant DECOYS = 4;

    /// @dev The only bunker of each user that gets the correct hUnlockScript registered.
    uint256 constant ALICE_CORRECT_INDEX = 0;
    uint256 constant BOB_CORRECT_INDEX = 1;

    struct Vault {
        PQBunker bunker;
        bytes32 sSeal;
        bytes32 sUnlock;
        ERC20Mock uniqueToken;
        uint256 uniqueAmount;
        uint256[] sharedAmounts;
    }

    PQBunkerFactory factory;
    ERC20Mock[] sharedTokens;
    mapping(address user => Vault[]) vaults;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address aliceRecipient = makeAddr("aliceRecipient");
    address bobRecipient = makeAddr("bobRecipient");
    address stranger = makeAddr("stranger");

    function setUp() public {
        factory = new PQBunkerFactory();
        for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
            sharedTokens.push(new ERC20Mock());
        }
        _createAndFundBunkers(alice, "alice");
        _createAndFundBunkers(bob, "bob");
    }

    /*//////////////////////////////////////////////////////////////
                                 TESTS
    //////////////////////////////////////////////////////////////*/

    function test_E2E_Setup() public view {
        assertGt(BUNKERS_PER_USER, 2);
        assertEq(vaults[alice].length, BUNKERS_PER_USER);
        assertEq(vaults[bob].length, BUNKERS_PER_USER);

        // Every bunker is owned by its creator and funded with its unique token and all shared tokens.
        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            assertEq(vaults[alice][i].bunker.owner(), alice);
            assertEq(vaults[bob][i].bunker.owner(), bob);
            _assertUntouched(vaults[alice][i]);
            _assertUntouched(vaults[bob][i]);
        }
    }

    /// @dev The hashes of Alice's bunker cannot be reused by Bob or by Alice.
    function test_E2E_UsedHashesCannotBeReused() public {
        Vault storage a = vaults[alice][0];
        bytes32 hsSeal = a.bunker.hsSeal();
        bytes32 hsUnlock = a.bunker.hsUnlock();
        bytes32 fresh = keccak256("fresh");

        vm.startPrank(bob);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(hsSeal, hsUnlock);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(hsSeal, fresh);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(fresh, hsUnlock);
        vm.stopPrank();

        vm.prank(alice);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(fresh, hsUnlock);
    }

    function testFuzz_E2E_OnlyCorrectlyRegisteredBunkerUnlocks(uint256 seed) public {
        _registerAndClose(alice, aliceRecipient, ALICE_CORRECT_INDEX, seed);
        _registerAndClose(bob, bobRecipient, BOB_CORRECT_INDEX, ~seed);

        _unlockAllAndAssert(alice, aliceRecipient, ALICE_CORRECT_INDEX);
        _unlockAllAndAssert(bob, bobRecipient, BOB_CORRECT_INDEX);

        _assertRecipientHoldsOnly(alice, aliceRecipient, ALICE_CORRECT_INDEX);
        _assertRecipientHoldsOnly(bob, bobRecipient, BOB_CORRECT_INDEX);
    }

    /// @dev Multi-claiming: unlocking does not retire the bunker. Tokens that arrive after an unlock
    /// can be claimed again by Alice, to the same registered recipient, as many times as needed.
    function test_E2E_LaterDepositsCanBeClaimedAfterUnlock() public {
        _registerAndClose(alice, aliceRecipient, ALICE_CORRECT_INDEX, 1);
        Vault storage v = vaults[alice][ALICE_CORRECT_INDEX];
        address bunker = address(v.bunker);
        ERC20Mock shared = sharedTokens[0];

        // First claim empties the bunker.
        vm.prank(alice);
        v.bunker.unlock(v.sUnlock, aliceRecipient, _tokenList(v));
        _assertDrained(v, aliceRecipient);

        // Someone sends more of a token the bunker held before, plus a token it never held.
        ERC20Mock newToken = new ERC20Mock();
        uint256 lateUnique = 11e18;
        uint256 lateShared = 22e18;
        uint256 lateNew = 33e18;
        v.uniqueToken.mint(stranger, lateUnique);
        shared.mint(stranger, lateShared);
        newToken.mint(stranger, lateNew);
        vm.startPrank(stranger);
        v.uniqueToken.transfer(bunker, lateUnique);
        shared.transfer(bunker, lateShared);
        newToken.transfer(bunker, lateNew);
        vm.stopPrank();

        // The depositor cannot pull the funds back out, even though sUnlock is now public.
        address[] memory tokens = new address[](3);
        tokens[0] = address(v.uniqueToken);
        tokens[1] = address(shared);
        tokens[2] = address(newToken);
        vm.prank(stranger);
        vm.expectRevert(IPQBunker.NotOwner.selector);
        v.bunker.unlock(v.sUnlock, stranger, tokens);

        // Second claim: Alice collects the late deposits with the same secret and recipient.
        vm.prank(alice);
        v.bunker.unlock(v.sUnlock, aliceRecipient, tokens);

        assertEq(v.uniqueToken.balanceOf(aliceRecipient), v.uniqueAmount + lateUnique);
        assertEq(shared.balanceOf(aliceRecipient), v.sharedAmounts[0] + lateShared);
        assertEq(newToken.balanceOf(aliceRecipient), lateNew);
        assertEq(v.uniqueToken.balanceOf(bunker), 0);
        assertEq(shared.balanceOf(bunker), 0);
        assertEq(newToken.balanceOf(bunker), 0);

        // Third claim, after yet another deposit.
        uint256 later = 5e18;
        newToken.mint(stranger, later);
        vm.prank(stranger);
        newToken.transfer(bunker, later);
        vm.prank(alice);
        v.bunker.unlock(v.sUnlock, aliceRecipient, tokens);

        assertEq(newToken.balanceOf(aliceRecipient), lateNew + later);
        assertEq(newToken.balanceOf(bunker), 0);

        // Late deposits still only go to a registered recipient.
        newToken.mint(bunker, 1);
        vm.prank(alice);
        vm.expectRevert(IPQBunker.RecipientNotRegistered.selector);
        v.bunker.unlock(v.sUnlock, alice, tokens);

        // Alice's other bunkers, which only have random hashes, are unaffected.
        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            if (i != ALICE_CORRECT_INDEX) _assertUntouched(vaults[alice][i]);
        }
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _createAndFundBunkers(address user, string memory label) internal {
        uint256 userOffset = uint160(user) % 1e18;

        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            bytes32 sSeal = keccak256(abi.encode(label, "sSeal", i));
            bytes32 sUnlock = keccak256(abi.encode(label, "sUnlock", i));

            vm.prank(user);
            address bunker = factory.createPostQuantumBunker(
                keccak256(abi.encodePacked(sSeal)), keccak256(abi.encodePacked(sUnlock))
            );

            Vault storage v = vaults[user].push();
            v.bunker = PQBunker(bunker);
            v.sSeal = sSeal;
            v.sUnlock = sUnlock;

            // One token only this bunker holds.
            v.uniqueToken = new ERC20Mock();
            v.uniqueAmount = 1000e18 + i * 1e18 + userOffset;
            v.uniqueToken.mint(user, v.uniqueAmount);
            vm.prank(user);
            v.uniqueToken.transfer(bunker, v.uniqueAmount);

            // Shared tokens, with a different amount in every bunker.
            for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
                uint256 amount = (k + 1) * 10e18 + i * 1e18 + userOffset;
                v.sharedAmounts.push(amount);
                sharedTokens[k].mint(user, amount);
                vm.prank(user);
                sharedTokens[k].transfer(bunker, amount);
            }
        }
    }

    /// @dev Registers DECOYS random hashes in every bunker of `user`; the bunker at `correctIndex`
    /// additionally gets the correct hUnlockScript, slotted in between the random ones.
    function _registerAndClose(address user, address recipient, uint256 correctIndex, uint256 seed) internal {
        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            Vault storage v = vaults[user][i];
            uint256 correctPosition = uint256(keccak256(abi.encode(seed, i, "position"))) % DECOYS;

            vm.startPrank(user);
            for (uint256 j = 0; j < DECOYS; ++j) {
                if (i == correctIndex && j == correctPosition) {
                    v.bunker.register(keccak256(abi.encodePacked(v.sUnlock, recipient)));
                }
                v.bunker.register(keccak256(abi.encode(seed, user, i, j)));
            }
            v.bunker.closeRegistration(v.sSeal);
            vm.stopPrank();

            assertFalse(v.bunker.open());
            // The only thing a user can check is whether their own hash is registered.
            assertEq(v.bunker.registered(keccak256(abi.encodePacked(v.sUnlock, recipient))), i == correctIndex);
        }
    }

    function _unlockAllAndAssert(address user, address recipient, uint256 correctIndex) internal {
        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            Vault storage v = vaults[user][i];
            address[] memory tokens = _tokenList(v);

            vm.prank(user);
            if (i == correctIndex) {
                v.bunker.unlock(v.sUnlock, recipient, tokens);
                _assertDrained(v, recipient);
            } else {
                vm.expectRevert(IPQBunker.RecipientNotRegistered.selector);
                v.bunker.unlock(v.sUnlock, recipient, tokens);
                _assertUntouched(v);
            }
        }
    }

    function _tokenList(Vault storage v) internal view returns (address[] memory tokens) {
        tokens = new address[](SHARED_TOKENS + 1);
        tokens[0] = address(v.uniqueToken);
        for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
            tokens[k + 1] = address(sharedTokens[k]);
        }
    }

    function _assertUntouched(Vault storage v) internal view {
        assertEq(v.uniqueToken.balanceOf(address(v.bunker)), v.uniqueAmount);
        for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
            assertEq(sharedTokens[k].balanceOf(address(v.bunker)), v.sharedAmounts[k]);
        }
    }

    function _assertDrained(Vault storage v, address recipient) internal view {
        assertEq(v.uniqueToken.balanceOf(address(v.bunker)), 0);
        assertEq(v.uniqueToken.balanceOf(recipient), v.uniqueAmount);
        for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
            assertEq(sharedTokens[k].balanceOf(address(v.bunker)), 0);
        }
    }

    /// @dev The recipient ends up with exactly the contents of the one unlocked bunker.
    function _assertRecipientHoldsOnly(address user, address recipient, uint256 correctIndex) internal view {
        for (uint256 i = 0; i < BUNKERS_PER_USER; ++i) {
            Vault storage v = vaults[user][i];
            assertEq(v.uniqueToken.balanceOf(recipient), i == correctIndex ? v.uniqueAmount : 0);
        }
        for (uint256 k = 0; k < SHARED_TOKENS; ++k) {
            assertEq(sharedTokens[k].balanceOf(recipient), vaults[user][correctIndex].sharedAmounts[k]);
        }
    }
}
