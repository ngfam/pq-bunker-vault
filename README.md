# PQ Bunker

A post-quantum "bunker" for ERC-20 tokens. Funds can only leave to recipients the owner committed
to in advance, and those commitments are protected by hash preimages on top of the owner's
signature. If the owner's ECDSA key is ever forged, the attacker still cannot redirect the funds.

> This code is unaudited. Do not use it with real funds.

## How it works

A bunker is created with two commitments, `hsSeal = keccak256(sSeal)` and
`hsUnlock = keccak256(sUnlock)`, where `sSeal` and `sUnlock` are random 32-byte secrets kept
off-chain.

1. **Register.** The owner registers unlock scripts,
   `hUnlockScript = keccak256(abi.encodePacked(sUnlock, recipient))`, committing to recipients
   without revealing `sUnlock`.
2. **Seal.** The owner calls `closeRegistration(sSeal)`. No recipient can be added afterwards.
3. **Unlock.** The owner calls `unlock(sUnlock, recipient, tokens)`. If the pair matches a
   registered script, the full balance of each listed token goes to `recipient`. This can be
   repeated for later deposits.

An attacker holding only the owner key cannot register their own address (needs `sUnlock`),
cannot seal (needs `sSeal`), and after sealing can only send funds to already-registered
recipients.

## Contracts

| File                                                 | Description                                      |
| ---------------------------------------------------- | ------------------------------------------------ |
| [`src/PQBunker.sol`](src/PQBunker.sol)               | Bunker logic: `register`, `closeRegistration`, `unlock`. All owner-only. |
| [`src/PQBunkerFactory.sol`](src/PQBunkerFactory.sol) | Deploys bunkers as deterministic minimal clones. |
| [`src/interfaces/`](src/interfaces)                  | Interfaces, events and errors.                   |

The factory exposes:

- `createPostQuantumBunker(hsSeal, hsUnlock)` — deploys a bunker owned by the caller.
- `previewPostQuantumBunker(owner, hsSeal, hsUnlock)` — returns the address without deploying.
  It depends on the chain id, the owner and both commitments.
- `hashUsed(hash)` — each hash can be used once, by one user, in one bunker of the factory.

## Things to know

- **Wait for finality between actions.** The owner must verify that each action is finalized on
  Ethereum before the next one, especially the seal before `unlock`. The contract cannot verify
  this itself.
- **Use fresh secrets for every bunker and chain.** A revealed `sUnlock` exposes any other
  still-open bunker that shares it. The factory only catches reuse among its own bunkers.
- **Fund a bunker only after its creation is finalized,** not at its previewed address.
- **Sealing is final.** Check `registered(hUnlockScript)` for your own hash before sealing; a
  missing script or lost secret means the funds are unrecoverable. The bunker deliberately does
  not expose whether, or how many, hashes are registered in general.
- **All actions are owner-only,** so arbitrary addresses cannot spam registrations of many
  hashes, which would increase the chance of one being broken before an exploiter obtains the
  owner's key.
- **With several registered recipients, the owner key picks among them** once `sUnlock` is
  public. This is an accepted risk of a purely hash-based design.
- **ERC-20 only.** Native ETH is not supported.

## Usage

Requires [Foundry](https://book.getfoundry.sh/) and the git submodules.

```shell
forge build
forge test
forge coverage --no-match-coverage test
```

Computing the hashes with `cast`:

```shell
cast keccak $S_SEAL                                   # hsSeal
cast keccak $S_UNLOCK                                 # hsUnlock
cast keccak $(cast concat-hex $S_UNLOCK $RECIPIENT)   # hUnlockScript
```
