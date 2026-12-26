# Changelog

All notable changes to **SalvAge** (`age-macos`) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.4.0] - 2026-12-26

### Added
- **Native Linux / Omarchy App (`linux/`)**: Full C++17 + Qt 6 Quick + CMake port of SalvAge featuring Post-Quantum Hybrid (`ML-KEM-768 + X25519`) default encryption, Protected PQ Keypair setup, Direct Text compose, Zero-Disk RAM Viewer & In-Place Editor with `EphemeralPassphraseDigest`, `age-inspect --json` auto-detection, offline passphrase strength estimator, `getrandom(2)` + `mlock`-pinned 24-word BIP-39 & physical dice-roll generator, Linux isolated `openpty`/`pipe2(O_CLOEXEC)` helper, atomic `0600` staging via `renameat2(RENAME_NOREPLACE)`, live Omarchy theme/rounding/language support (with RTL mirroring), `xdg-desktop-portal` file pickers, and a 17-test automated suite (`linux/tests/salvage_tests.cpp`).
- **Hyprland / Omarchy Screen-Capture Protection Docs**: Documented `no_screen_share` window rule for hiding SalvAge from screenshots, recordings, and screen sharing on Wayland/Hyprland.

---

## [1.3.3] - 2026-12-14

### Added
- **Physical Dice-Roll BIP-39 Generation (`Dice Roll…`)**: Generate 24-word BIP-39 phrases from 99+ physical six-sided dice rolls (256+ bits) with a live roll and entropy counter, supporting both **OS-mixed mode** (`SHA-256(rolls || SecRandomCopyBytes(32))`) and **pure deterministic dice mode** (`SHA-256(rolls)`, Coldcard-compatible for offline verification).
- **Display-Only (No-Clipboard) Mode**: Disable clipboard copying for generated 24-word phrases (enabled by default in Dice Roll mode and toggleable in the recovery grid) so phrases are read off-screen onto paper or steel without touching `NSPasteboard`.
- **Active Network Interface Warning**: Local POSIX `getifaddrs()` check (zero network traffic, zero extra frameworks) warns if Wi-Fi or Ethernet is active when generating a 24-word BIP-39 phrase.

### Security
- **`mlock`-Pinned Entropy Buffers & Reduced Heap Copies**: Pins raw 256-bit entropy and combined checksum buffers with `mlock()` so macOS does not page them to swap, wipes them with `memset_s()` before `munlock()`, and stores wordlist indices instead of a duplicate raw passphrase `String` in the view controller.

---

## [1.3.2] - 2026-12-07

### Added
- **One-Click Protected PQ Keypair Setup (`Create Protected PQ Keypair…`)**: Choose a folder and passphrase (with offline strength check) to generate a Post-Quantum Hybrid (`ML-KEM-768 + X25519`) keypair, save a clean cleartext `pq-public.txt` and passphrase-encrypted `pq-key-encrypted.age` together in that folder, zero and unlink the ephemeral plaintext key immediately, and auto-wire both Encrypt and Decrypt tabs.
- **One-Click Public Key Export (`Save .txt…`)**: Export a clean, unwrapped single-line `age1pq1…` public key file directly from both the Generate and Inspect Keychain cards.

---

## [1.3.1] - 2026-12-07

### Added
- **Native In-Memory Encrypted Identity Support**: Select passphrase-encrypted identity files (e.g., `pq-key-encrypted.age` / `pq-key-encrypted.txt`) directly in **Decrypt** (RAM Preview, Decrypt to File, and RAM Edit/Save) or **Encrypt**; SalvAge prompts for the key's passphrase and unlocks it purely in memory via isolated PTY without ever writing a plaintext private key to disk.
- **Offline Recovery Guide Button**: Added a **Recovery Guide** button above **Check Updates** in the sidebar with self-contained offline instructions (for both the repo helper script and independent recovery if this GitHub repo is unavailable), plus one-click **Save Guide as .txt…** and **Copy Guide**.
- **Long-Term Offline Recovery Kit Script**: Added `scripts/create_recovery_kit.sh` to assemble a self-verified offline archival kit containing C2SP `age` v1 specifications, `FiloSottile/age` Go source + `.proof` files, cross-platform static binaries (macOS, Linux, Windows), and `SHA256SUMS.txt`.

---

## [1.3.0] - 2026-12-07

### Added
- **In-RAM Edit & Atomic Re-Encrypt**: Click **Edit** in the Decrypt RAM Preview to modify encrypted text files in memory (180s idle auto-clear) and atomically re-encrypt back into the original `.age` file without retaining the passphrase in memory.
- **Zero-Retention Passphrase Verification**: Stores only an ephemeral per-session random-salted HMAC-SHA-256 (`EphemeralPassphraseDigest`, wiped via `memset_s`) to warn if a re-entered passphrase does not match the unlock passphrase before saving.

### Improved
- **Passphrase Confirmation UX (Encrypt Tab)**: Highlights the Confirm Passphrase box in red with an inline mismatch label, clears the highlight and banner immediately when cleared or corrected, and disables the Encrypt button while passphrases are empty or mismatched.

---

## [1.2.0] - 2026-12-07

### Added
- **100% Offline Passphrase Strength Estimator**: Real-time entropy and pattern meter (`PassphraseStrength`) with a confirmation warning before encrypting with weak or predictable passphrases.

### Security
- **Hardening (`SALV-001..007`)**: Control-character rejection in passphrases, crash-safe stale temp file cleanup, concealed/local-only clipboard with 60s auto-clear (`currentHostOnly`), screen-capture protection (`window.sharingType = .none`), and full-file recipient classification up to 1 MB.

---

## [1.1.0] - 2026-12-07

### Added
- Rebranded to **SalvAge** with custom quantum app icon and sidebar version pill.
- Automatic file-extension recovery via magic-byte / UTF-8 inspection when decrypting extensionless `.age` outputs.

### Security
- **Security Audit Remediation (`AGEMAC-001..014`, `AGE-REC-001..005`)**: Atomic `0600` temp file publication via `renamex_np(..., RENAME_EXCL)`, isolated PTY (`FD_CLOEXEC`, fail-closed `tcsetattr`, closed stray FDs `> 2`), prompt-only 30s timeout, guaranteed child reaping, Universal Hardened Runtime verification (`scripts/verify_bundle.sh`), and GitHub Actions CI + attested Release workflow.

---

## [1.0.0] - 2026-12-07

### Added
- Initial zero-dependency native macOS AppKit UI for [`FiloSottile/age`](https://github.com/FiloSottile/age) with Post-Quantum Hybrid (`ML-KEM-768 + X25519`) default encryption, Direct Text compose, RAM Preview with 60s auto-clear, `age-inspect` header metadata display, 256-bit BIP-39 24-word passphrase generator, and on-demand Homebrew `age` updater.
