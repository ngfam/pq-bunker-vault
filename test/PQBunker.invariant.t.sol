// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {PQBunker} from "../src/PQBunker.sol";
import {PQBunkerFactory} from "../src/PQBunkerFactory.sol";

/// @dev Drives one bunker with random sequences of owner and stranger actions, with valid and
/// invalid inputs, and records what actually succeeded.
contract BunkerHandler is Test {
    bytes32 public constant S_SEAL = keccak256("sSeal");
    bytes32 public constant S_UNLOCK = keccak256("sUnlock");
    bytes32 constant WRONG_SECRET = keccak256("wrong");

    PQBunker public bunker;
    ERC20Mock public token;
    address public owner;
    address public stranger = makeAddr("stranger");
    address[] public candidates;

    // What the handler knows to be true, independently of the bunker's own storage.
    uint256 public totalDeposited;
    bool public closed;
    uint256 public countAtClose;
    mapping(address candidate => bool) public isRegisteredRecipient;
    mapping(bytes32 hash => bool) public everRegistered;
    bytes32[] public rejectedHashes;

    // Things that must never happen.
    bool public registeredAfterClose;
    bool public closedWithWrongSeal;
    bool public unlockedWhileOpen;
    bool public unlockedWithWrongSecret;
    bool public unlockedToUnregistered;
    bool public strangerSucceeded;

    // Sanity counters, to confirm the interesting paths are reached.
    uint256 public successfulUnlocks;

    constructor(PQBunker _bunker, ERC20Mock _token, address _owner) {
        bunker = _bunker;
        token = _token;
        owner = _owner;
        for (uint256 i = 0; i < 4; ++i) {
            candidates.push(makeAddr(string.concat("candidate", vm.toString(i))));
        }
    }

    function candidatesLength() external view returns (uint256) {
        return candidates.length;
    }

    function rejectedHashesLength() external view returns (uint256) {
        return rejectedHashes.length;
    }

    function deposit(uint256 amount) external {
        amount = bound(amount, 0, 1e24);
        token.mint(address(bunker), amount);
        totalDeposited += amount;
    }

    /// @dev Owner registers the correct script for one of the candidates.
    function registerRecipient(uint256 seed) external {
        address candidate = candidates[seed % candidates.length];
        if (_register(keccak256(abi.encodePacked(S_UNLOCK, candidate)))) {
            isRegisteredRecipient[candidate] = true;
        }
    }

    /// @dev Owner registers an arbitrary hash.
    function registerDecoy(bytes32 hash) external {
        _register(hash);
    }

    function close(bool correctSeal) external {
        vm.prank(owner);
        try bunker.closeRegistration(correctSeal ? S_SEAL : WRONG_SECRET) {
            if (!correctSeal) closedWithWrongSeal = true;
            if (!closed) {
                closed = true;
                countAtClose = bunker.countRegistered();
            }
        } catch {}
    }

    function unlock(uint256 seed, bool correctSecret) external {
        address candidate = candidates[seed % candidates.length];
        vm.prank(owner);
        try bunker.unlock(correctSecret ? S_UNLOCK : WRONG_SECRET, candidate, _tokens()) {
            if (!closed) unlockedWhileOpen = true;
            if (!correctSecret) unlockedWithWrongSecret = true;
            if (!isRegisteredRecipient[candidate]) unlockedToUnregistered = true;
            ++successfulUnlocks;
        } catch {}
    }

    /// @dev A stranger who knows both secrets tries every state-changing function.
    function strangerAttempt(uint256 action, uint256 seed) external {
        address candidate = candidates[seed % candidates.length];
        action = action % 4;

        vm.prank(stranger);
        if (action == 0) {
            try bunker.register(keccak256(abi.encodePacked(S_UNLOCK, stranger))) {
                strangerSucceeded = true;
            } catch {}
        } else if (action == 1) {
            try bunker.closeRegistration(S_SEAL) {
                strangerSucceeded = true;
            } catch {}
        } else if (action == 2) {
            try bunker.unlock(S_UNLOCK, stranger, _tokens()) {
                strangerSucceeded = true;
            } catch {}
        } else {
            try bunker.unlock(S_UNLOCK, candidate, _tokens()) {
                strangerSucceeded = true;
            } catch {}
        }
    }

    function _register(bytes32 hash) internal returns (bool ok) {
        vm.prank(owner);
        try bunker.register(hash) {
            if (closed) registeredAfterClose = true;
            everRegistered[hash] = true;
            ok = true;
        } catch {
            if (!everRegistered[hash]) rejectedHashes.push(hash);
        }
    }

    function _tokens() internal view returns (address[] memory tokens) {
        tokens = new address[](1);
        tokens[0] = address(token);
    }
}

contract PQBunkerInvariantTest is Test {
    PQBunker bunker;
    ERC20Mock token;
    BunkerHandler handler;

    address owner = makeAddr("owner");

    function setUp() public {
        PQBunkerFactory factory = new PQBunkerFactory();
        token = new ERC20Mock();

        bytes32 sSeal = keccak256("sSeal");
        bytes32 sUnlock = keccak256("sUnlock");
        vm.prank(owner);
        bunker = PQBunker(
            factory.createPostQuantumBunker(keccak256(abi.encodePacked(sSeal)), keccak256(abi.encodePacked(sUnlock)))
        );

        handler = new BunkerHandler(bunker, token, owner);
        assertEq(handler.S_SEAL(), sSeal);
        assertEq(handler.S_UNLOCK(), sUnlock);

        targetContract(address(handler));
    }

    /// @dev Tokens are either still in the bunker or with a recipient registered before sealing.
    function invariant_FundsOnlyReachRegisteredRecipients() public view {
        uint256 held = token.balanceOf(address(bunker));
        for (uint256 i = 0; i < handler.candidatesLength(); ++i) {
            address candidate = handler.candidates(i);
            uint256 balance = token.balanceOf(candidate);
            if (!handler.isRegisteredRecipient(candidate)) {
                assertEq(balance, 0, "unregistered candidate received funds");
            }
            held += balance;
        }

        assertEq(held, handler.totalDeposited(), "funds leaked or went missing");
        assertEq(token.balanceOf(handler.stranger()), 0, "stranger received funds");
        assertEq(token.balanceOf(owner), 0, "owner received funds");
    }

    /// @dev Once sealed, the bunker never reopens and its set of registrations never changes.
    function invariant_SealIsFinal() public view {
        assertEq(bunker.open(), !handler.closed());
        if (handler.closed()) {
            assertEq(bunker.countRegistered(), handler.countAtClose(), "registration count changed after seal");
        }
        assertFalse(handler.registeredAfterClose(), "registered after seal");
        for (uint256 i = 0; i < handler.rejectedHashesLength(); ++i) {
            assertFalse(bunker.registered(handler.rejectedHashes(i)), "rejected hash is registered");
        }
    }

    /// @dev No guard was ever bypassed.
    function invariant_GuardsHold() public view {
        assertFalse(handler.closedWithWrongSeal(), "sealed with wrong seal");
        assertFalse(handler.unlockedWhileOpen(), "unlocked while open");
        assertFalse(handler.unlockedWithWrongSecret(), "unlocked with wrong secret");
        assertFalse(handler.unlockedToUnregistered(), "unlocked to unregistered recipient");
        assertFalse(handler.strangerSucceeded(), "stranger call succeeded");
    }
}
