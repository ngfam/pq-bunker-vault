// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

/// @title IPQBunker
/// @notice A bunker holding ERC-20 tokens that can only leave to recipients committed to before
/// registration was sealed.
/// @dev Lifecycle: register unlock scripts, close registration with the seal secret, then unlock
/// with the unlock secret. Every state-changing function is owner-only.
interface IPQBunker {
    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice The caller is not the bunker's owner.
    error NotOwner();

    /// @notice Registration has been closed, so nothing more can be registered.
    error RegistrationIsClosed();

    /// @notice Registration must be closed before unlocking.
    error RegistrationNotClosed();

    /// @notice Registration cannot be closed before at least one hUnlockScript is registered.
    error NothingRegistered();

    /// @notice The given value is not the preimage of `hsSeal`.
    error InvalidSeal();

    /// @notice The given value is not the preimage of `hsUnlock`.
    error InvalidUnlockSecret();

    /// @notice No hUnlockScript was registered for this unlock secret and recipient.
    error RecipientNotRegistered();

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Emitted when the owner registers an unlock script hash.
    /// @param hUnlockScript The registered hash, keccak256(abi.encodePacked(sUnlock, recipient)).
    event Registered(bytes32 indexed hUnlockScript);

    /// @notice Emitted when registration is closed by revealing the seal secret.
    event RegistrationClosed();

    /// @notice Emitted when the bunker is unlocked.
    /// @param recipient The registered recipient the tokens were swept to.
    /// @param tokens The token list passed to `unlock`, including tokens with a zero balance.
    event Unlocked(address indexed recipient, address[] tokens);

    /// @notice Emitted for each token actually transferred out during an unlock.
    /// @param token The ERC-20 token transferred.
    /// @param recipient The recipient of the transfer.
    /// @param amount The amount transferred, which is the bunker's full balance of `token`.
    event TokenTransferredOut(address indexed token, address indexed recipient, uint256 amount);

    /*//////////////////////////////////////////////////////////////
                            STATE-CHANGING
    //////////////////////////////////////////////////////////////*/

    /// @notice Registers an unlock script hash, committing to a recipient without revealing the
    /// unlock secret.
    /// @dev Owner only, and only while registration is open. Registrations cannot be removed.
    /// Registering the same hash again succeeds and changes nothing. The bunker does not expose
    /// how many hashes are registered, or whether any is: check a specific hash with `registered`.
    /// @param hUnlockScript keccak256(abi.encodePacked(sUnlock, recipient)).
    function register(bytes32 hUnlockScript) external;

    /// @notice Permanently closes registration by revealing the seal secret.
    /// @dev Owner only. Requires at least one registration, but does not check which: verify
    /// with `registered` that the intended hUnlockScript is there first, since closing is final.
    /// Wait for this call to be finalized before calling `unlock`, since `unlock` reveals the
    /// unlock secret.
    /// @param sSeal The preimage of `hsSeal`.
    function closeRegistration(bytes32 sSeal) external;

    /// @notice Reveals the unlock secret and sweeps the bunker's full balance of each listed token
    /// to a registered recipient.
    /// @dev Owner only, and only after registration is closed. Can be called repeatedly, for
    /// example to claim tokens deposited after an earlier unlock. Tokens with a zero balance are
    /// skipped. If any transfer fails, the whole call reverts.
    /// @param sUnlock The preimage of `hsUnlock`.
    /// @param recipient The recipient, which must have been registered together with `sUnlock`.
    /// @param tokens The ERC-20 tokens to sweep.
    function unlock(bytes32 sUnlock, address recipient, address[] calldata tokens) external;

    /*//////////////////////////////////////////////////////////////
                                 VIEWS
    //////////////////////////////////////////////////////////////*/

    /// @notice The account allowed to register, close registration and unlock.
    /// @return The owner's address.
    function owner() external view returns (address);

    /// @notice The commitment to the seal secret.
    /// @return keccak256(abi.encodePacked(sSeal)).
    function hsSeal() external view returns (bytes32);

    /// @notice The commitment to the unlock secret.
    /// @return keccak256(abi.encodePacked(sUnlock)).
    function hsUnlock() external view returns (bytes32);

    /// @notice Whether registration is still open.
    /// @return True until `closeRegistration` succeeds, false forever after.
    function open() external view returns (bool);

    /// @notice Whether an unlock script hash has been registered.
    /// @dev This is the only way to inspect registrations. Check your own hash here before
    /// closing registration, since closing is final.
    /// @param hUnlockScript The hash to look up.
    /// @return True if `hUnlockScript` was registered.
    function registered(bytes32 hUnlockScript) external view returns (bool);
}
