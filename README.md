<p align="left">
  <img src="Resources/AppIcon.png" alt="SalvAge Quantum Icon" width="72" />
</p>

# SalvAge (`v1.4.0`)

A minimal, auditable native desktop UI for [`FiloSottile/age`](https://github.com/FiloSottile/age) for **macOS (AppKit)** and **Linux / Omarchy (Qt 6 Quick)** — designed to eliminate lingering plaintext files on disk and default to **Post-Quantum Hybrid (`ML-KEM-768 + X25519`)** encryption.

> **Note:** `SalvAge` is an independent open-source frontend that delegates 100% of cryptography to your locally installed `age`, `age-keygen`, and `age-inspect` binaries.

**Supported Platforms:**
- **macOS (Apple Silicon & Intel)** — Pure Swift + AppKit (`Sources/`), zero third-party dependencies.
- **Linux / Omarchy (Wayland / Hyprland & X11)** — Native C++17 + Qt 6 Quick (`linux/`), live Omarchy theme & language support, `xdg-desktop-portal` file dialogs, and full automated test suite.

---

## 85-Second Walkthrough

https://github.com/user-attachments/assets/11074c99-6e88-435b-a6f1-6c9f1fa6aa75

▶ **[Watch `SalvAge-Explainer.mp4` (1080p, 1m 25s)](Resources/SalvAge-Explainer.mp4)** — covers generating a Protected Post-Quantum Keypair (`pq-public.txt` + `pq-key-encrypted.age`), everyday one-click encryption, and zero-disk RAM decryption.

---

## Features

- **Post-Quantum Encryption by Default (`mlkem768x25519`)**
  - Defaults to `age` v1.3+/v1.4+ **ML-KEM-768 + X25519** hybrid recipients (`age1pq1…`) and direct identity encryption (`age -e -i key.txt`, so you never have to copy-paste ~2,000-character PQ public keys), plus native in-memory support for **passphrase-encrypted identity files** (unlocks encrypted key files in RAM without ever writing a plaintext private key to disk).
  - Includes one-click **Protected PQ Keypair** setup (saves a cleartext `pq-public.txt` for everyday encryption and a passphrase-encrypted `pq-key-encrypted.age` into one folder—with zero plaintext private key left on disk), one-click **Save Public Key** export, optional **ASCII Armor (`-a` PEM)** output, and `scrypt` passphrase mode with an optional **24-word Bitcoin-style BIP-39 recovery phrase generator** (`mlock`-pinned 256-bit `SecRandomCopyBytes` entropy, **physical dice-roll entropy** pure or OS-mixed, active-network warning, and display-only no-clipboard mode) plus a **100% offline passphrase strength estimator**.
- **Zero-Disk Plaintext Workflows & Atomic `0600` Output**
  - **RAM Preview & In-Place Edit (Decrypt)**: Streams decrypted UTF-8 text straight from `age`'s `stdout` pipe into memory (no plaintext temp file written to your SSD), with a **60-second auto-clear countdown**, tab-switch clear, and quit clear. Click **Edit** to modify text in RAM (180s idle auto-clear) and atomically re-encrypt back into the original `.age` file — **without retaining your passphrase in memory** (re-entry is verified against an ephemeral per-session random-salted HMAC-SHA-256 to catch typos before saving, or re-encrypted directly with your identity key file).
  - **Decrypt to File**: Stages output in a `0600` sibling temporary file that is unlinked on any error and atomically promoted only on exit code `0`.
  - **Direct Text Compose (Encrypt)**: Type or paste sensitive notes directly in memory (with smart quotes/dashes and text substitutions disabled) and stream them over a `stdin` pipe into an encrypted `.age` container without creating a plaintext file first.
- **Header Metadata Inspection (`age-inspect`)**
  - Clearly states the active cryptographic suite (`Key Wrap` stanza, `STREAM · ChaCha20-Poly1305 + HKDF-SHA-256` payload cipher, encoding, and Quantum-Safety status) before encryption and displays detected header metadata via `age-inspect --json` for encrypted files.
- **In-App `age` Updater (macOS via Homebrew)**
  - Check for and apply upstream `age` releases via **age vault → Check for age Updates…** (`Cmd + U`) or the sidebar **Check Updates** button, delegating TLS and SHA-256 bottle verification to Homebrew (`shell=false`). On Arch / Omarchy Linux, `age` updates directly with your system package manager (`pacman`).
- **Auditable, Native Builds (macOS & Linux / Omarchy)**
  - **macOS**: Pure Swift + AppKit + a small C `openpty` helper (`Sources/`), signed with macOS Hardened Runtime (`--options runtime`). No Xcode required—compiles in ~3 seconds with Apple Command Line Tools.
  - **Linux / Omarchy**: Native C++17 + Qt 6 Quick + CMake (`linux/`), following Omarchy's live theme palette, light/dark mode, Hyprland window rounding, and desktop language (including RTL mirroring), with `xdg-desktop-portal` file pickers and an automated 17-test suite (`./bin/test`).

---

## Quick Start — macOS (Build from Source — Recommended)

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

## Quick Start — Linux / Omarchy (Native C++ & Qt 6 Quick)

<p align="left">
  <img src="linux/docs/screenshot.png" alt="SalvAge on Omarchy Linux" width="760" />
</p>

1. **Install dependencies** (Arch Linux / Omarchy — `age` v1.4+ recommended for default Post-Quantum support):
   ```bash
   sudo pacman -S --needed age base-devel cmake qt6-base qt6-declarative qt6-svg qt6-wayland
   ```

2. **Clone, build, test, and install to your app launcher**:
   ```bash
   git clone https://github.com/similar-bespoke/age-macos.git
   cd age-macos/linux
   ./bin/build
   ./bin/test -V
   cmake --install build --prefix ~/.local
   ```
   SalvAge now appears in your app launcher (`Super + Space` on Omarchy) and can also be launched with a file path directly (`salvage secret.age` opens Decrypt and inspects the header; `salvage notes.txt` opens Encrypt).

3. **Hide SalvAge from screenshots & screen sharing on Hyprland / Omarchy (Recommended)**:
   - On **Omarchy** (`~/.config/hypr/hyprland.lua`):
     ```lua
     o.window("^salvage$", { no_screen_share = true })
     ```
   - On **standard Hyprland** (`~/.config/hypr/hyprland.conf`):
     ```ini
     windowrulev2 = no_screen_share on, class:^salvage$
     ```
   Reload with `hyprctl reload`. See [`linux/README.md`](linux/README.md) for full Linux keyboard shortcuts and details.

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
Sources/                         # macOS native Swift + AppKit app
├── CAgePTY/
│   ├── include/pty_helper.h     # C interface for isolated PTY + stdin/stdout pipes
│   └── pty_helper.c             # FD_CLOEXEC openpty + fail-closed termios + execv
└── AgeUI/
    ├── AgeRunner.swift          # Atomic 0600 file runner, PTY/pipes, age-inspect, brew
    ├── BIP39Generator.swift     # 256-bit CSPRNG 24-word BIP-39 mnemonic generator
    ├── PassphraseStrength.swift # Offline passphrase strength & entropy estimator
    ├── NordicComponents.swift   # Custom Nordic Split AppKit UI components
    ├── MainViewController.swift
    └── AgeUIApp.swift           # SIGPIPE ignore, native macOS menu bar & quit clear
linux/                           # Linux / Omarchy native C++17 + Qt 6 Quick app
├── CMakeLists.txt               # Single-binary build, tests, and desktop install rules
├── bin/{build,test}             # Build and offscreen CTest runners
├── share/salvage.{desktop,svg}  # App launcher entry and vector icon
├── src/                         # pty_helper, age_engine, bip39, strength, portal picker, QML UI, i18n
└── tests/salvage_tests.cpp      # 17 unit, end-to-end age crypto, i18n, and offscreen UI tests
scripts/
├── create_recovery_kit.sh       # Builds offline cross-platform + spec + source recovery kit
└── verify_bundle.sh             # Shared CI & Release arch, linkage, and signature check
```

---

## License

Released under the [MIT License](LICENSE). Built for use with [`age`](https://github.com/FiloSottile/age) by Filippo Valsorda and contributors.
