# Security Policy & Threat Model

`SalvAge` (`age-macos`) is an independent, minimal native macOS AppKit frontend for [`FiloSottile/age`](https://github.com/FiloSottile/age). It is not affiliated with or endorsed by Filippo Valsorda.

## Design Principles

1. **Zero Custom Cryptography**
   All encryption, decryption, keypair generation, and header inspection are delegated directly to the official `age`, `age-keygen`, and `age-inspect` CLI binaries installed on your system. The built-in 24-word BIP-39 generator uses macOS `SecRandomCopyBytes` (256-bit OS CSPRNG) and Apple `CryptoKit.SHA256` against the canonical 2,048-word English wordlist.

2. **Zero Third-Party Dependencies & Hardened Runtime**
   The app compiles directly from 5 Swift files and 1 small C PTY helper using Apple Command Line Tools (`clang` + `swiftc`). It links solely against Apple system frameworks (`AppKit`, `Foundation`, `CoreFoundation`, `CryptoKit`, `Security`, `libSystem`) and is signed with the macOS Hardened Runtime (`--options runtime`).

3. **No Shell Invocation & Argument Isolation**
   Child processes are spawned directly via `execv` / `Foundation.Process` with explicit argument arrays (`shell=false`), require absolute paths, and insert `"--"` end-of-options markers before positional paths to prevent flag/argument injection.

4. **Isolated Pseudo-Terminal (PTY) for Passphrases**
   `age` intentionally reads passphrases from `/dev/tty` rather than CLI arguments or `stdin`. `age-macos` allocates an isolated PTY (`openpty` + `setsid` + `TIOCSCTTY`) with `FD_CLOEXEC` on all descriptors, fails closed if `ECHO` cannot be disabled via `tcsetattr`, and closes stray file descriptors above `STDERR_FILENO` before `execv`. Passphrases never appear in `argv` or process environments.

5. **Atomic `0600` File Publication & No-Overwrite Guarantees**
   - **Key Generation**: New keys are generated to a sibling temporary file with `0600` permissions and validated before replacing any existing key (moving replaced keys to the macOS Trash when supported). A failed generation never deletes an existing key.
   - **Decrypt to File**: Output is staged in a sibling `0600` temporary file (`open(..., O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600)`), unlinked on any chunk authentication error or failure, and published atomically via `renamex_np(..., RENAME_EXCL)` unless the user explicitly approved replacing that exact path.

6. **Zero-Disk Plaintext Modes & Memory Scrubbing Scope**
   - **Direct Text Encryption**: Streams UTF-8 plaintext from memory over a `stdin` pipe without creating temporary plaintext files on disk. All automatic macOS text substitutions (smart quotes, smart dashes, spellcheck, text completion, inline predictions) are disabled so typed secrets are never silently altered.
   - **RAM Preview Decryption**: Streams decrypted text from `age`'s `stdout` pipe into a read-only view (`allowsUndo = false`, `window.isRestorable = false`). The **60-second timer**, **Clear Preview**, tab switching, **Wipe RAM Buffers** (`Shift + Cmd + K`), and app quit clear the UI preview and invalidate any pending decrypt result.
   - **Memory Scrubbing Limits**: `memset_s` explicitly scrubs temporary mutable byte buffers (`[UInt8]` passphrase lines, raw `Data` stdout/stdin buffers, and 32-byte BIP-39 entropy arrays). However, immutable Swift `String` values and AppKit `NSTextField`/`NSTextView` backing allocations cannot be guaranteed zeroed in place until reclaimed by the OS allocator.

## Host Recommendations & Scope Limitations

- **Enable macOS FileVault**: Enable full-disk encryption (FileVault) so macOS virtual memory swap pages are encrypted at rest.
- **Same-User Binary Search Paths**: By default `age-macos` searches `/opt/homebrew/bin`, `/usr/local/bin`, and `/usr/bin` (`BinaryPaths.searchDirs`). In standard Homebrew installs, `/opt/homebrew/bin` and `/usr/local/bin` are writable by your user account; hover the sidebar version indicator to inspect the resolved binary path. Like any user-space macOS app, `age-macos` assumes the host OS and your user account are not already compromised by same-user malware.
- **Screen Capture Protection**: The SalvAge window sets `window.sharingType = .none` so macOS excludes its contents from screenshots, screen recordings, and screen sharing.
- **System Clipboard & Universal Clipboard**: Clicking **Copy to Clipboard** on a generated 24-word BIP-39 passphrase writes it with `NSPasteboard.ContentsOptions.currentHostOnly` (preventing Universal Clipboard Handoff sync to other Apple devices), tags it with `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType` so compliant clipboard managers ignore it, and automatically clears the pasteboard after **60 seconds** (or on app quit) if unchanged. Even with these markers, other local processes on the same Mac can still read the pasteboard during that window.
- **Stale Staging File Cleanup**: Active `.*.age-tmp-*` staging paths are tracked during atomic operations and automatically unlinked on the next launch if a prior session crashed or was force-quit.
- **On-Demand Homebrew Checks**: SalvAge never invokes `brew` at startup; Homebrew update checks only run when explicitly triggered via **Check Updates** or **SalvAge → Check for age Updates…** (`Cmd + U`).

## Reporting Vulnerabilities

Please report security issues privately via GitHub Security Advisories ("Report a vulnerability" in the repository's **Security** tab) rather than opening a public issue with exploit details.
