# age-macos (`age vault`)

A minimal, zero-dependency native macOS AppKit UI for [`FiloSottile/age`](https://github.com/FiloSottile/age) — designed to eliminate lingering plaintext files on disk and default to **Post-Quantum Hybrid (`ML-KEM-768 + X25519`)** encryption.

> **Note:** `age-macos` is an independent open-source macOS frontend that delegates 100% of cryptography to your locally installed `age`, `age-keygen`, and `age-inspect` binaries.

---

## Features

- **Post-Quantum Encryption by Default (`mlkem768x25519`)**
  - Defaults to `age` v1.3+/v1.4+ **ML-KEM-768 + X25519** hybrid recipients (`age1pq1…`) and direct identity encryption (`age -e -i key.txt`, so you never have to copy-paste ~2,000-character PQ public keys).
  - Includes one-click `0600` Post-Quantum keypair generation, optional **ASCII Armor (`-a` PEM)** output, and `scrypt` passphrase mode with an optional **24-word Bitcoin-style BIP-39 recovery phrase generator** (256-bit `SecRandomCopyBytes` OS entropy + SHA-256 checksum).
- **Zero-Disk Plaintext Workflows**
  - **RAM Viewer (Decrypt)**: Streams decrypted UTF-8 text straight from `age`'s `stdout` pipe into an isolated read-only memory view (no temp file written to your SSD), complete with a **60-second auto-wipe countdown**, tab-switch wipe, and quit wipe.
  - **Direct Text Compose (Encrypt)**: Type or paste sensitive notes directly in RAM and stream them over a `stdin` pipe into an encrypted `.age` container without creating a plaintext file first.
- **Live & Verified Cipher Telemetry (`age-inspect`)**
  - Clearly states the active cryptographic methods (`Key Wrap` stanza, `STREAM · ChaCha20-Poly1305 + HKDF-SHA-256` payload cipher, encoding, and Quantum-Safety status) before encryption, verifies the output header via `age-inspect --json` after encryption, and automatically inspects any `.age` file dropped onto **Decrypt**.
- **In-App `age` Updater (via Homebrew)**
  - Check for and apply upstream `age` releases via **age vault → Check for age Updates…** (`Cmd + U`) or the sidebar **Check Updates** button, delegating TLS and SHA-256 bottle verification to Homebrew (`shell=false`).
- **Auditable, Zero-Dependency Native Build**
  - Pure Swift + AppKit + a 130-line C `openpty` helper (`Sources/`). No Xcode required—compiles in ~3 seconds with Apple Command Line Tools.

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
   open AgeUI.app
   ```

   Optionally move it to `/Applications`:
   ```bash
   cp -R AgeUI.app /Applications/
   ```

   To build a **Universal (`arm64` + `x86_64`)** app bundle:
   ```bash
   ./build.sh --universal
   ```

### Downloading Prebuilt Releases & macOS Gatekeeper

Prebuilt `AgeUI-macos-universal.zip` bundles on the **Releases** tab are compiled automatically in public GitHub Actions runners (with `SHA256SUMS.txt`) and ad-hoc signed without an Apple Developer ID certificate. If macOS Gatekeeper blocks a browser-downloaded build, either build locally in 3 seconds with `./build.sh` or clear the download quarantine attribute after verifying its SHA-256 hash:

```bash
shasum -a 256 -c SHA256SUMS.txt
xattr -dr com.apple.quarantine AgeUI.app
```

---

## Security & Architecture

See **[SECURITY.md](SECURITY.md)** for full details on process isolation, private PTY passphrase handling, `memset_s` buffer scrubbing, and host recommendations.

```text
Sources/
├── CAgePTY/
│   ├── include/pty_helper.h   # C interface for isolated PTY + stdin/stdout pipes
│   └── pty_helper.c           # Async-signal-safe openpty + setsid + TIOCSCTTY + execv
└── AgeUI/
    ├── AgeRunner.swift        # Direct age / age-keygen / age-inspect / brew runner
    ├── BIP39Generator.swift   # 256-bit CSPRNG 24-word BIP-39 mnemonic generator
    ├── NordicComponents.swift # Custom Nordic Split AppKit UI components
    ├── MainViewController.swift
    └── AgeUIApp.swift         # App lifecycle, native macOS menu bar & quit wipe
```

---

## License

Released under the [MIT License](LICENSE). Built for use with [`age`](https://github.com/FiloSottile/age) by Filippo Valsorda and contributors.
