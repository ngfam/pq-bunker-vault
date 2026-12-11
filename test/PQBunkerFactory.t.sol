// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PQBunker} from "../src/PQBunker.sol";
import {PQBunkerFactory} from "../src/PQBunkerFactory.sol";
import {IPQBunker} from "../src/interfaces/IPQBunker.sol";
import {IPQBunkerFactory} from "../src/interfaces/IPQBunkerFactory.sol";

contract PQBunkerFactoryTest is Test {
    bytes32 constant HS_SEAL = keccak256("hsSeal");
    bytes32 constant HS_UNLOCK = keccak256("hsUnlock");

    PQBunkerFactory public factory;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        factory = new PQBunkerFactory();
    }

    /*//////////////////////////////////////////////////////////////
                                 CREATE
    //////////////////////////////////////////////////////////////*/

    function test_Create_DeploysBunkerWithParams() public {
        vm.prank(alice);
        address addr = factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        assertGt(addr.code.length, 0);
        PQBunker bunker = PQBunker(addr);
        // The caller owns the bunker, not the factory.
        assertEq(bunker.owner(), alice);
        assertEq(bunker.hsSeal(), HS_SEAL);
        assertEq(bunker.hsUnlock(), HS_UNLOCK);
        assertTrue(bunker.open());
        assertEq(bunker.countRegistered(), 0);
    }

    function test_Create_EmitsBunkerCreatedWithReturnedAddress() public {
        address predicted = factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK);

        vm.expectEmit(address(factory));
        emit IPQBunkerFactory.BunkerCreated(alice, predicted, HS_SEAL, HS_UNLOCK);
        vm.prank(alice);
        address bunker = factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        assertEq(bunker, predicted);
    }

    function test_Create_DifferentHashes() public {
        vm.prank(alice);
        address a = factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);
        vm.prank(alice);
        address b = factory.createPostQuantumBunker(keccak256("seal2"), keccak256("unlock2"));
        vm.prank(bob);
        address c = factory.createPostQuantumBunker(keccak256("seal3"), keccak256("unlock3"));

        assertNotEq(a, b);
        assertNotEq(a, c);
        assertNotEq(b, c);
        assertEq(PQBunker(b).owner(), alice);
        assertEq(PQBunker(c).owner(), bob);
    }

    function test_Create_MarksHashesUsed() public {
        assertFalse(factory.hashUsed(HS_SEAL));
        assertFalse(factory.hashUsed(HS_UNLOCK));

        vm.prank(alice);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        assertTrue(factory.hashUsed(HS_SEAL));
        assertTrue(factory.hashUsed(HS_UNLOCK));
        assertFalse(factory.hashUsed(keccak256("other")));
    }

    function test_Create_RevertWhen_Duplicate() public {
        vm.startPrank(alice);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);
        vm.stopPrank();
    }

    function test_Create_RevertWhen_SealHashReused() public {
        _assertReuseReverts(alice, HS_SEAL);
    }

    function test_Create_RevertWhen_UnlockHashReused() public {
        _assertReuseReverts(alice, HS_UNLOCK);
    }

    /// @dev A hash belongs to the first user who creates a bunker with it.
    function test_Create_RevertWhen_SealHashReusedByAnotherUser() public {
        _assertReuseReverts(bob, HS_SEAL);
    }

    function test_Create_RevertWhen_UnlockHashReusedByAnotherUser() public {
        _assertReuseReverts(bob, HS_UNLOCK);
    }

    function test_Create_RevertWhen_SameHashesDifferentOwner() public {
        vm.prank(alice);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        vm.prank(bob);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);
    }

    /// @dev Alice creates a bunker, then `second` tries to reuse `usedHash` in either role.
    function _assertReuseReverts(address second, bytes32 usedHash) internal {
        bytes32 fresh = keccak256("fresh");
        vm.prank(alice);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);

        vm.startPrank(second);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(usedHash, fresh);
        vm.expectRevert(IPQBunkerFactory.HashAlreadyUsed.selector);
        factory.createPostQuantumBunker(fresh, usedHash);
        vm.stopPrank();

        // A failed creation does not burn the fresh hash.
        assertFalse(factory.hashUsed(fresh));
    }

    function test_Create_RevertWhen_ZeroHash() public {
        vm.startPrank(alice);
        vm.expectRevert(IPQBunkerFactory.ZeroHash.selector);
        factory.createPostQuantumBunker(bytes32(0), HS_UNLOCK);
        vm.expectRevert(IPQBunkerFactory.ZeroHash.selector);
        factory.createPostQuantumBunker(HS_SEAL, bytes32(0));
        vm.stopPrank();
    }

    function test_Create_RevertWhen_ZeroOwner() public {
        vm.prank(address(0));
        vm.expectRevert(IPQBunkerFactory.ZeroOwner.selector);
        factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);
    }

    function test_Create_RevertWhen_IdenticalHashes() public {
        vm.prank(alice);
        vm.expectRevert(IPQBunkerFactory.IdenticalHashes.selector);
        factory.createPostQuantumBunker(HS_SEAL, HS_SEAL);
    }

    /*//////////////////////////////////////////////////////////////
                             IMPLEMENTATION
    //////////////////////////////////////////////////////////////*/

    function test_Implementation_IsDeployedOnce() public {
        address impl = factory.implementation();
        assertGt(impl.code.length, 0);

        vm.prank(alice);
        address a = factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK);
        vm.prank(bob);
        address b = factory.createPostQuantumBunker(keccak256("seal2"), keccak256("unlock2"));

        // Bunkers are small clones, not copies of the implementation.
        assertEq(factory.implementation(), impl);
        assertLt(a.code.length, impl.code.length);
        assertEq(a.code.length, b.code.length);
        assertNotEq(a, impl);
    }

    /// @dev The implementation carries no clone arguments, so it has no usable owner.
    function test_Implementation_CannotBeUsedDirectly() public {
        PQBunker impl = PQBunker(factory.implementation());
        address[] memory tokens = new address[](0);

        vm.startPrank(alice);
        vm.expectRevert();
        impl.register(keccak256("a"));
        vm.expectRevert();
        impl.closeRegistration(keccak256("a"));
        vm.expectRevert();
        impl.unlock(keccak256("a"), alice, tokens);
        vm.stopPrank();

        assertTrue(impl.open());
        assertEq(impl.countRegistered(), 0);
    }

    /*//////////////////////////////////////////////////////////////
                                PREVIEW
    //////////////////////////////////////////////////////////////*/

    function testFuzz_Preview_MatchesCreate(address owner, bytes32 hsSeal, bytes32 hsUnlock) public {
        vm.assume(owner != address(0));
        vm.assume(hsSeal != bytes32(0) && hsUnlock != bytes32(0));
        vm.assume(hsSeal != hsUnlock);

        address predicted = factory.previewPostQuantumBunker(owner, hsSeal, hsUnlock);
        assertEq(predicted.code.length, 0);

        vm.prank(owner);
        address bunker = factory.createPostQuantumBunker(hsSeal, hsUnlock);

        assertEq(bunker, predicted);
        // The preview is stable once the bunker exists.
        assertEq(factory.previewPostQuantumBunker(owner, hsSeal, hsUnlock), bunker);
    }

    function test_Preview_IsIndependentOfCaller() public {
        vm.prank(alice);
        address asAlice = factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK);
        vm.prank(bob);
        address asBob = factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK);

        assertEq(asAlice, asBob);
    }

    function test_Preview_DependsOnOwnerHashesAndChain() public {
        address base = factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK);

        assertNotEq(base, factory.previewPostQuantumBunker(bob, HS_SEAL, HS_UNLOCK));
        assertNotEq(base, factory.previewPostQuantumBunker(alice, keccak256("other"), HS_UNLOCK));
        assertNotEq(base, factory.previewPostQuantumBunker(alice, HS_SEAL, keccak256("other")));

        vm.chainId(block.chainid + 1);
        assertNotEq(base, factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK));
    }

    function test_Preview_MatchesCreateAfterChainChange() public {
        vm.chainId(block.chainid + 1);
        address predicted = factory.previewPostQuantumBunker(alice, HS_SEAL, HS_UNLOCK);

        vm.prank(alice);
        assertEq(factory.createPostQuantumBunker(HS_SEAL, HS_UNLOCK), predicted);
    }
}
