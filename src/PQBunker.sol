// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {SafeERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {IPQBunker} from "./interfaces/IPQBunker.sol";

/// @title PQBunker
/// @notice Holds ERC-20 tokens that can only leave to recipients committed to before registration was
/// sealed. Sealing and unlocking require hash preimages on top of the owner's signature.
///
/// @dev Design notes and accepted risks:
///
/// - Finality is the owner's responsibility. Before moving on to the next action, the owner must
///   verify that the previous one (register, closeRegistration, unlock) is finalized on Ethereum.
///   In particular, `unlock` reveals `sUnlock`, so it must only be sent once `closeRegistration` is
///   final. The contract has no reliable way to verify finality itself.
///
/// - Every state-changing function is restricted to `owner`, in addition to the secrets. This stops
///   arbitrary addresses from spamming registrations of many hashes, which would increase the chance
///   of a hash being broken before an exploiter obtains the owner's key.
///
/// - `sUnlock` is shared by all registered recipients. Once it is revealed, whoever controls the
///   owner key chooses which registered recipient receives the funds, including for later deposits.
///   This is an accepted risk: funds can still only reach recipients the owner committed to, and the
///   design relies only on hashes, which remain the safest primitive in cryptography for now.
///
/// - Bunkers are deployed by PQBunkerFactory as minimal clones of this contract. `owner`, `hsSeal`
///   and `hsUnlock` are not storage: they are immutable arguments appended to each clone's code,
///   and the factory validates them. This contract has no constructor and is not meant to be used
///   directly.
contract PQBunker is IPQBunker {
    using SafeERC20 for IERC20;

    /// @dev Both flags share one storage slot and start false, so a new bunker needs no storage
    /// write at creation.
    bool private _closed;

    /// @dev Whether at least one hash has been registered. Only used to stop registration being
    /// closed while empty. Deliberately private with no getter: knowing that "some" hash is
    /// registered says nothing useful, so callers must check their own hash with `registered`.
    bool private _atLeastOneRegistered;

    /// @inheritdoc IPQBunker
    mapping(bytes32 hUnlockScript => bool) public registered;

    /// @inheritdoc IPQBunker
    function register(bytes32 hUnlockScript) external {
        if (_closed) revert RegistrationIsClosed();
        (address owner_,,) = _args();
        if (msg.sender != owner_) revert NotOwner();

        registered[hUnlockScript] = true;
        _atLeastOneRegistered = true;
        emit Registered(hUnlockScript);
    }

    /// @inheritdoc IPQBunker
    function closeRegistration(bytes32 sSeal) external {
        (address owner_, bytes32 hsSeal_,) = _args();
        if (msg.sender != owner_) revert NotOwner();
        if (!_atLeastOneRegistered) revert NothingRegistered();
        if (keccak256(abi.encodePacked(sSeal)) != hsSeal_) revert InvalidSeal();

        _closed = true;
        emit RegistrationClosed();
    }

    /// @inheritdoc IPQBunker
    function unlock(bytes32 sUnlock, address recipient, address[] calldata tokens) external {
        if (!_closed) revert RegistrationNotClosed();
        (address owner_,, bytes32 hsUnlock_) = _args();
        if (msg.sender != owner_) revert NotOwner();
        if (keccak256(abi.encodePacked(sUnlock)) != hsUnlock_) revert InvalidUnlockSecret();
        if (!registered[keccak256(abi.encodePacked(sUnlock, recipient))]) revert RecipientNotRegistered();

        _transferOut(tokens, recipient);
        emit Unlocked(recipient, tokens);
    }

    /// @inheritdoc IPQBunker
    function owner() external view returns (address owner_) {
        (owner_,,) = _args();
    }

    /// @inheritdoc IPQBunker
    function hsSeal() external view returns (bytes32 hsSeal_) {
        (, hsSeal_,) = _args();
    }

    /// @inheritdoc IPQBunker
    function hsUnlock() external view returns (bytes32 hsUnlock_) {
        (,, hsUnlock_) = _args();
    }

    /// @inheritdoc IPQBunker
    function open() external view returns (bool) {
        return !_closed;
    }

    /// @dev Sends the bunker's full balance of each token to `recipient`, skipping zero balances.
    function _transferOut(address[] calldata tokens, address recipient) internal {
        unchecked {
            for (uint256 i = 0; i < tokens.length; ++i) {
                uint256 balance = IERC20(tokens[i]).balanceOf(address(this));
                if (balance > 0) {
                    IERC20(tokens[i]).safeTransfer(recipient, balance);
                    emit TokenTransferredOut(tokens[i], recipient, balance);
                }
            }
        }
    }

    /// @dev Reads the immutable arguments the factory appended to this clone's code.
    function _args() private view returns (address owner_, bytes32 hsSeal_, bytes32 hsUnlock_) {
        return abi.decode(Clones.fetchCloneArgs(address(this)), (address, bytes32, bytes32));
    }
}
