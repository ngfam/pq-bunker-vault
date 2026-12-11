// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {PQBunker} from "./PQBunker.sol";
import {IPQBunkerFactory} from "./interfaces/IPQBunkerFactory.sol";

/// @title PQBunkerFactory
/// @notice Deploys bunkers as deterministic minimal clones of a single PQBunker implementation.
/// @dev Each clone carries its own (owner, hsSeal, hsUnlock) as immutable arguments. Clones have no
/// constructor, so this factory validates those arguments.
contract PQBunkerFactory is IPQBunkerFactory {
    /// @inheritdoc IPQBunkerFactory
    address public immutable implementation;

    /// @inheritdoc IPQBunkerFactory
    mapping(bytes32 hash => bool) public hashUsed;

    /// @dev Deploys the implementation that all bunkers of this factory are clones of.
    constructor() {
        implementation = address(new PQBunker());
    }

    /// @inheritdoc IPQBunkerFactory
    function createPostQuantumBunker(bytes32 hsSeal, bytes32 hsUnlock) public returns (address bunker) {
        // Clones have no constructor, so the bunker's arguments are validated here.
        if (msg.sender == address(0)) revert ZeroOwner();
        if (hsSeal == bytes32(0) || hsUnlock == bytes32(0)) revert ZeroHash();
        if (hsSeal == hsUnlock) revert IdenticalHashes();

        // Reusing a secret across bunkers is unsafe: revealing it for one bunker exposes the others.
        // Each hash can therefore be used once, by one user, for one bunker of this factory.
        // Since the first creation to land claims its hashes, do not fund a previewed address
        // before the bunker's creation is finalized.
        if (hashUsed[hsSeal] || hashUsed[hsUnlock]) revert HashAlreadyUsed();
        hashUsed[hsSeal] = true;
        hashUsed[hsUnlock] = true;

        bunker = Clones.cloneDeterministicWithImmutableArgs(
            implementation, abi.encode(msg.sender, hsSeal, hsUnlock), _salt(msg.sender, hsSeal, hsUnlock)
        );
        emit BunkerCreated(msg.sender, bunker, hsSeal, hsUnlock);
    }

    /// @inheritdoc IPQBunkerFactory
    function previewPostQuantumBunker(address owner, bytes32 hsSeal, bytes32 hsUnlock)
        public
        view
        returns (address bunker)
    {
        bunker = Clones.predictDeterministicAddressWithImmutableArgs(
            implementation, abi.encode(owner, hsSeal, hsUnlock), _salt(owner, hsSeal, hsUnlock)
        );
    }

    /// @dev CREATE2 salt for a bunker. Includes the chain id so addresses differ across chains.
    function _salt(address owner, bytes32 hsSeal, bytes32 hsUnlock) internal view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, owner, hsSeal, hsUnlock));
    }
}
