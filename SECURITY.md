# Security Policy & Threat Model

`SalvAge` is an independent, minimal native frontend for [`FiloSottile/age`](https://github.com/FiloSottile/age) on **macOS (AppKit)** and **Linux / Omarchy (Qt 6 Quick)**. It is not affiliated with or endorsed by Filippo Valsorda.

## Design Principles

1. **Zero Custom Cryptography**
   All encryption, decryption, keypair generation, and header inspection are delegated directly to the official `age`, `age-keygen`, and `age-inspect` CLI binaries installed on your system. The built-in 24-word BIP-39 generator uses OS cryptographic randomness (`SecRandomCopyBytes` on macOS, `getrandom(2)` on Linux) inside `mlock`-pinned buffers and SHA-256 (`CryptoKit.SHA256` on macOS, `QCryptographicHash::Sha256` on Linux) against the canonical 2,048-word English wordlist.

2. **Minimal Native Dependencies**
   - **macOS**: Compiles directly from Swift + a small C PTY helper using Apple Command Line Tools (`clang` + `swiftc`), linking solely against Apple system frameworks (`AppKit`, `Foundation`, `CoreFoundation`, `CryptoKit`, `Security`, `libSystem`), signed with macOS Hardened Runtime (`--options runtime`).
   - **Linux / Omarchy**: Compiles from C++17 + Qt 6 Quick (`linux/`) using system Qt 6 and libc (`openpty`, `pipe2`, `getrandom`, `renameat2`, `explicit_bzero`, `mlock`) with zero vendored crypto libraries.

3. **No Shell Invocation & Argument Isolation**
   Child processes are spawned directly via `execv` / `Foundation.Process` with explicit argument arrays (`shell=false`), require absolute paths, and insert `"--"` end-of-options markers before positional paths to prevent flag/argument injection.

4. **Isolated Pseudo-Terminal (PTY) for Passphrases**
   `age` intentionally reads passphrases from `/dev/tty` rather than CLI arguments or `stdin`. `age-macos` allocates an isolated PTY (`openpty` + `setsid` + `TIOCSCTTY`) with `FD_CLOEXEC` on all descriptors, fails closed if `ECHO` cannot be disabled via `tcsetattr`, and closes stray file descriptors above `STDERR_FILENO` before `execv`. Passphrases never appear in `argv` or process environments.

5. **Atomic `0600` File Publication & No-Overwrite Guarantees**
   - **Key Generation**: New keys are generated to a sibling temporary file with `0600` permissions and validated before replacing any existing key (moving replaced keys to Trash when supported). A failed generation never deletes an existing key.
   - **Decrypt to File**: Output is staged in a sibling `0600` temporary file (`open(..., O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600)`), unlinked on any chunk authentication error or failure, and published atomically without overwrite via `renamex_np(..., RENAME_EXCL)` on macOS or `renameat2(..., RENAME_NOREPLACE)` on Linux unless the user explicitly approved replacing that exact path.

6. **Zero-Disk Plaintext Modes & Memory Scrubbing Scope**
   - **Direct Text Encryption**: Streams UTF-8 plaintext from memory over a `stdin` pipe without creating temporary plaintext files on disk. All automatic macOS text substitutions (smart quotes, smart dashes, spellcheck, text completion, inline predictions) are disabled so typed secrets are never silently altered.
   - **RAM Preview Decryption**: Streams decrypted text from `age`'s `stdout` pipe into a read-only view (`allowsUndo = false`, `window.isRestorable = false`). The **60-second timer**, **Clear Preview**, tab switching, **Wipe RAM Buffers** (`Shift + Cmd + K`), and app quit clear the UI preview and invalidate any pending decrypt result.
   - **Memory Scrubbing Limits**: `memset_s` explicitly scrubs temporary mutable byte buffers (`[UInt8]` passphrase lines, raw `Data` stdout/stdin buffers, and 32-byte BIP-39 entropy arrays). However, immutable Swift `String` values and AppKit `NSTextField`/`NSTextView` backing allocations cannot be guaranteed zeroed in place until reclaimed by the OS allocator.

## Host Recommendations & Scope Limitations

- **Enable Full-Disk Encryption**: Enable macOS FileVault or Linux LUKS full-disk encryption (with encrypted swap) so virtual memory swap pages are encrypted at rest.
- **Same-User Binary Search Paths**: By default SalvAge searches `/opt/homebrew/bin`, `/usr/local/bin`, and `/usr/bin` on macOS, and `/usr/bin`, `/usr/local/bin`, and `~/.local/bin` on Linux. Hover the sidebar version indicator to inspect the resolved binary path. Like any user-space app, SalvAge assumes the host OS and your user account are not already compromised by same-user malware.
- **Screen Capture Protection**: On macOS, the SalvAge window sets `window.sharingType = .none` so macOS excludes its contents from screenshots, screen recordings, and screen sharing. On Linux / Hyprland (Omarchy), add `o.window("^salvage$", { no_screen_share = true })` in `~/.config/hypr/hyprland.lua` (or `windowrulev2 = no_screen_share on, class:^salvage$` in `hyprland.conf`) so the compositor blacks out SalvAge windows during capture and screen sharing.
- **System Clipboard & Universal Clipboard**: Clicking **Copy to Clipboard** on a generated 24-word BIP-39 passphrase writes it with `NSPasteboard.ContentsOptions.currentHostOnly` (preventing Universal Clipboard Handoff sync to other Apple devices), tags it with `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType` so compliant clipboard managers ignore it, and automatically clears the pasteboard after **60 seconds** (or on app quit) if unchanged. Even with these markers, other local processes on the same Mac can still read the pasteboard during that window.
- **Stale Staging File Cleanup**: Active `.*.age-tmp-*` staging paths are tracked during atomic operations and automatically unlinked on the next launch if a prior session crashed or was force-quit.
- **On-Demand Homebrew Checks**: SalvAge never invokes `brew` at startup; Homebrew update checks only run when explicitly triggered via **Check Updates** or **SalvAge → Check for age Updates…** (`Cmd + U`).

## Reporting Vulnerabilities

Please report security issues privately via GitHub Security Advisories ("Report a vulnerability" in the repository's **Security** tab) rather than opening a public issue with exploit details.
