# ADR 0001: WalletCore crypto primitives without a third-party dependency

- **Status:** Accepted
- **Date:** 2026-12-02
- **Scope:** Recovery and signing primitives of the local `WalletCore` package (plan Task 2)

## Context

The recovery contract is BIP-39 English (twelve words, empty passphrase), seed via PBKDF2-HMAC-SHA512, then SLIP-0010 Ed25519 hardened derivation at `m/44'/501'/0'/0'`, with the address encoded as base58 of the SHA-256 digest of the Ed25519 public key. The design requires an ADR for every external dependency before integration, covering version, purpose, alternatives, license and maintenance. The app ships on iOS 17+ with Swift 6 and strict concurrency, and CI runs the native suite on a GitHub-hosted macOS runner.

## Decision

Use operating-system crypto primitives and implement the thin protocol glue inside `WalletCore`; add **no third-party crypto dependency**.

| Concern | Choice | Provider |
|---|---|---|
| Ed25519 key and signatures | `Curve25519.Signing` | CryptoKit (iOS 17 SDK) |
| PBKDF2-HMAC-SHA512 (2048 rounds) | `CCKeyDerivationPBKDF` | CommonCrypto (iOS 17 SDK) |
| HMAC-SHA512 SLIP-0010 chain | `HMAC<SHA512>` | CryptoKit (iOS 17 SDK) |
| Address digest | `SHA256` | CryptoKit (iOS 17 SDK) |
| Entropy | `SecRandomCopyBytes` | Security (iOS 17 SDK) |
| Keychain storage | Generic password item, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, synchronization off | Security (iOS 17 SDK) |
| BIP-39 English wordlist (2048 entries) | Packaged resource `bip39-english.txt` | Canonical list from [bitcoin/bips](https://github.com/bitcoin/bips/blob/master/bip-0039/english.txt) |
| base58 encoding | ~30 lines of in-place big-number division | Own implementation |

The custom code surface is deliberately small and purely mechanical: BIP-39 word/checksum handling, the SLIP-0010 HMAC chain, base58 encoding and the Keychain adapter. All numeric and cryptographic heavy lifting stays in OS libraries.

## Alternatives considered

- **TrustWallet Core (`trustwallet/wallet-core`)** — complete Solana support. Rejected: multi-megabyte C++/FFI binary footprint for one derivation path, added build complexity on the hosted runner, and a dependency surface far wider than the custody code needs. License: Apache-2.0.
- **secp256k1-based Solana libraries** — wrong curve; Solana uses Ed25519. Rejected.
- **swift-sodium** — solid Ed25519 wrapper, but duplicates CryptoKit capability and still leaves BIP-39/SLIP-0010 glue to write. License: MIT. Rejected to avoid a redundant dependency.
- **Unmaintained CocoaPods BIP-39/SLIP-0010 libraries** — no sustainable maintenance or concurrency guarantees for Swift 6. Rejected.

## License and provenance

- OS frameworks ship with the SDK; no additional license obligations.
- The BIP-39 English wordlist is distributed in the MIT-licensed `bitcoin/bips` repository. It is public standard data (like the recovery fixture), packaged inside the `WalletCore` target. The packaged copy is byte-identical to upstream (2048 entries, unique, lowercase) and is validated in CI by deriving the published recovery vector `HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk`.

## Consequences

- No dependency resolution or version pinning for crypto; OS security updates flow through the SDK.
- The custom glue must be verified against independent vectors: the published recovery vector anchors the whole chain end-to-end, and a deterministic second vector (`00…0f` entropy) anchors wordlist indexing, checksum handling and generation.
- If a future task needs Solana message/transaction serialization, this decision is revisited in a new ADR; custody and key derivation stay dependency-free.
