<p align="left">
  <img src="Resources/AppIcon.png" alt="SalvAge Quantum Icon" width="72" />
</p>

# SalvAge (`v1.3.2`)

A minimal, zero-dependency native macOS AppKit UI for [`FiloSottile/age`](https://github.com/FiloSottile/age) — designed to eliminate lingering plaintext files on disk and default to **Post-Quantum Hybrid (`ML-KEM-768 + X25519`)** encryption.

> **Note:** `SalvAge` (`age-macos`) is an independent open-source macOS frontend that delegates 100% of cryptography to your locally installed `age`, `age-keygen`, and `age-inspect` binaries.

---

## 85-Second Walkthrough

[![Watch the SalvAge 85-Second Walkthrough](Resources/explainer-poster.png)](Resources/SalvAge-Explainer.mp4)

▶ **[Watch / Download `SalvAge-Explainer.mp4` (1080p, 1m 25s)](Resources/SalvAge-Explainer.mp4)** — covers generating a Protected Post-Quantum Keypair (`pq-public.txt` + `pq-key-encrypted.age`), everyday one-click encryption, and zero-disk RAM decryption.

---

## Features

- **Post-Quantum Encryption by Default (`mlkem768x25519`)**
  - Defaults to `age` v1.3+/v1.4+ **ML-KEM-768 + X25519** hybrid recipients (`age1pq1…`) and direct identity encryption (`age -e -i key.txt`, so you never have to copy-paste ~2,000-character PQ public keys), plus native in-memory support for **passphrase-encrypted identity files** (unlocks encrypted key files in RAM without ever writing a plaintext private key to disk).
  - Includes one-click **Protected PQ Keypair** setup (saves a cleartext `pq-public.txt` for everyday encryption and a passphrase-encrypted `pq-key-encrypted.age` into one folder—with zero plaintext private key left on disk), one-click **Save Public Key** export, optional **ASCII Armor (`-a` PEM)** output, and `scrypt` passphrase mode with an optional **24-word Bitcoin-style BIP-39 recovery phrase generator** (256-bit `SecRandomCopyBytes` OS entropy + SHA-256 checksum) and a **100% offline passphrase strength estimator** that warns before encrypting with weak or predictable passphrases.
- **Zero-Disk Plaintext Workflows & Atomic `0600` Output**
  - **RAM Preview & In-Place Edit (Decrypt)**: Streams decrypted UTF-8 text straight from `age`'s `stdout` pipe into memory (no plaintext temp file written to your SSD), with a **60-second auto-clear countdown**, tab-switch clear, and quit clear. Click **Edit** to modify text in RAM (180s idle auto-clear) and atomically re-encrypt back into the original `.age` file — **without retaining your passphrase in memory** (re-entry is verified against an ephemeral per-session random-salted HMAC-SHA-256 to catch typos before saving, or re-encrypted directly with your identity key file).
  - **Decrypt to File**: Stages output in a `0600` sibling temporary file that is unlinked on any error and atomically promoted only on exit code `0`.
  - **Direct Text Compose (Encrypt)**: Type or paste sensitive notes directly in memory (with smart quotes/dashes and text substitutions disabled) and stream them over a `stdin` pipe into an encrypted `.age` container without creating a plaintext file first.
- **Header Metadata Inspection (`age-inspect`)**
  - Clearly states the active cryptographic suite (`Key Wrap` stanza, `STREAM · ChaCha20-Poly1305 + HKDF-SHA-256` payload cipher, encoding, and Quantum-Safety status) before encryption and displays detected header metadata via `age-inspect --json` for encrypted files.
- **In-App `age` Updater (via Homebrew)**
  - Check for and apply upstream `age` releases via **age vault → Check for age Updates…** (`Cmd + U`) or the sidebar **Check Updates** button, delegating TLS and SHA-256 bottle verification to Homebrew (`shell=false`).
- **Auditable, Zero-Dependency Native Build**
  - Pure Swift + AppKit + a small C `openpty` helper (`Sources/`), signed with macOS Hardened Runtime (`--options runtime`). No Xcode required—compiles in ~3 seconds with Apple Command Line Tools.

---

## Quick Start (Build from Source — Recommended)

1. **Install `age`** (v1.4+ recommended for default Post-Quantum support):
   ```bash
   brew install age
   ```

2. **Clone & build** (requires macOS 13+ and Command Line Tools: `xcode-select --install`):
   ```bash
   git clone https://github.com/similar-bespoke/age-macos.git
   cd age-macos
   ./build.sh
   open SalvAge.app
   ```

   Optionally copy it to `/Applications`:
   ```bash
   cp -R SalvAge.app /Applications/
   ```

   To build and verify a **Universal (`arm64` + `x86_64`)** app bundle:
   ```bash
   ./build.sh --universal
   ./scripts/verify_bundle.sh --require-universal SalvAge.app
   ```

### Verifying Prebuilt GitHub Releases

Release zips on the **Releases** tab are built in GitHub Actions and include both `SHA256SUMS.txt` and **GitHub Artifact Attestations** (`actions/attest-build-provenance`). Verify build provenance before extracting:

```bash
gh attestation verify SalvAge-macos-universal.zip --repo similar-bespoke/age-macos
shasum -a 256 -c SHA256SUMS.txt
```

Because prebuilt releases are ad-hoc signed rather than notarized with an Apple Developer ID certificate, building locally from source with `./build.sh` is the recommended installation path.

---

## Long-Term Recovery Kit (Offline / Multi-Decade Archival)

Because SalvAge writes standard `age-encryption.org/v1` files with zero proprietary wrapping, you can build a self-contained offline recovery kit to store unencrypted alongside your encrypted backups:

```bash
./scripts/create_recovery_kit.sh --archive
# Optional: pin a version or output path
./scripts/create_recovery_kit.sh --version v1.4.0 --output ~/Desktop/age-recovery-kit
```

The script fetches and verifies:
- **Official C2SP `age` v1 specifications** (`spec/age.md` and `spec/age-plugin.md`) so a decryptor can be rebuilt from scratch even decades from now
- **Official `FiloSottile/age` Go source tarball** + BSD-3-Clause license + `.proof` provenance file
- **Official static binaries** for macOS (`arm64` / `amd64`), Linux (`amd64` / `arm64`), and Windows (`amd64` / `arm64`) + `.proof` files
- **`RECOVERY_README.txt`** (plain-text offline decryption & build instructions) and a self-verified **`SHA256SUMS.txt`** manifest

---

## Security & Architecture

See **[SECURITY.md](SECURITY.md)** for full details on atomic file publication, private PTY passphrase handling, memory-scrubbing scope, and host recommendations.

```text
Sources/
├── CAgePTY/
│   ├── include/pty_helper.h   # C interface for isolated PTY + stdin/stdout pipes
│   └── pty_helper.c           # FD_CLOEXEC openpty + fail-closed termios + execv
└── AgeUI/
    ├── AgeRunner.swift        # Atomic 0600 file runner, PTY/pipes, age-inspect, brew
    ├── BIP39Generator.swift   # 256-bit CSPRNG 24-word BIP-39 mnemonic generator
    ├── PassphraseStrength.swift # Offline passphrase strength & entropy estimator
    ├── NordicComponents.swift # Custom Nordic Split AppKit UI components
    ├── MainViewController.swift
    └── AgeUIApp.swift         # SIGPIPE ignore, native macOS menu bar & quit clear
scripts/
├── create_recovery_kit.sh     # Builds offline cross-platform + spec + source recovery kit
└── verify_bundle.sh           # Shared CI & Release arch, linkage, and signature check
```

---

## License

Released under the [MIT License](LICENSE). Built for use with [`age`](https://github.com/FiloSottile/age) by Filippo Valsorda and contributors.
