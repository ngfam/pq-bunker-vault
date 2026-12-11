// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

/// @title IPQBunkerFactory
/// @notice Deploys PQBunker instances at deterministic addresses and ensures no hash commitment
/// is used by more than one of them.
interface IPQBunkerFactory {
    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice The bunker owner would be the zero address.
    error ZeroOwner();

    /// @notice `hsSeal` or `hsUnlock` is zero.
    error ZeroHash();

    /// @notice `hsSeal` and `hsUnlock` are the same value.
    error IdenticalHashes();

    /// @notice `hsSeal` or `hsUnlock` is already used by another bunker of this factory.
    error HashAlreadyUsed();

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Emitted when a new bunker is deployed.
    /// @param owner The bunker's owner, i.e. the caller of `createPostQuantumBunker`.
    /// @param bunker The address of the new bunker.
    /// @param hsSeal The bunker's commitment to its seal secret.
    /// @param hsUnlock The bunker's commitment to its unlock secret.
    event BunkerCreated(address indexed owner, address indexed bunker, bytes32 hsSeal, bytes32 hsUnlock);

    /*//////////////////////////////////////////////////////////////
                            STATE-CHANGING
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploys a bunker owned by the caller, committed to the given seal and unlock hashes.
    /// @dev Reverts if either hash is zero, if they are identical, or if either was already used,
    /// by anyone and in either role, for another bunker of this factory. The first creation to
    /// land claims its hashes, so only fund the bunker once its creation is finalized.
    /// @param hsSeal keccak256(abi.encodePacked(sSeal)), the commitment to the seal secret.
    /// @param hsUnlock keccak256(abi.encodePacked(sUnlock)), the commitment to the unlock secret.
    /// @return bunker The address of the new bunker.
    function createPostQuantumBunker(bytes32 hsSeal, bytes32 hsUnlock) external returns (address bunker);

    /*//////////////////////////////////////////////////////////////
                                 VIEWS
    //////////////////////////////////////////////////////////////*/

    /// @notice The PQBunker logic contract that every bunker of this factory is a minimal clone of.
    /// @return The implementation's address.
    function implementation() external view returns (address);

    /// @notice Whether a bunker of this factory already uses a hash as its seal or unlock hash.
    /// @param hash The hash to look up.
    /// @return True if `hash` can no longer be used to create a bunker.
    function hashUsed(bytes32 hash) external view returns (bool);

    /// @notice Returns the address a bunker would be deployed at on this chain if `owner` called
    /// `createPostQuantumBunker` with the same hashes.
    /// @dev Does not deploy anything, and does not check whether such a creation would succeed.
    /// @param owner The account that would create and own the bunker.
    /// @param hsSeal The commitment to the seal secret.
    /// @param hsUnlock The commitment to the unlock secret.
    /// @return bunker The predicted bunker address.
    function previewPostQuantumBunker(address owner, bytes32 hsSeal, bytes32 hsUnlock)
        external
        view
        returns (address bunker);
}
