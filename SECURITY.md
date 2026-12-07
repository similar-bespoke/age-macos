# Security Policy & Threat Model

`age-macos` (**age vault**) is an independent, minimal native macOS AppKit frontend for [`FiloSottile/age`](https://github.com/FiloSottile/age). It is not affiliated with or endorsed by Filippo Valsorda.

## Design Principles

1. **Zero Custom Cryptography**
   All encryption, decryption, keypair generation, and file header inspection are delegated directly to the official `age`, `age-keygen`, and `age-inspect` CLI binaries installed on your system.

2. **Zero Third-Party Dependencies**
   The app compiles directly from 4 Swift files and 1 small C PTY helper using Apple Command Line Tools (`clang` + `swiftc`). It links solely against Apple system frameworks (`AppKit`, `Foundation`, `CoreFoundation`, `libSystem`)—no SwiftPM third-party packages, no Electron/WebView, and no embedded HTTP clients.

3. **No Shell Invocation**
   Child processes are spawned directly via `execv` / `Foundation.Process` with explicit argument arrays (`shell=false`), preventing command injection from untrusted filenames.

4. **Isolated Pseudo-Terminal (PTY) for Passphrases**
   `age` intentionally reads passphrases from `/dev/tty` rather than CLI arguments or `stdin`. `age-macos` allocates an isolated PTY (`openpty` + `setsid` + `TIOCSCTTY`) with `ECHO` disabled to deliver passphrases directly to `age` without exposing them in `ps` process listings or environment variables. Temporary passphrase buffers are scrubbed with `memset_s`.

5. **Zero-Disk Plaintext Modes**
   - **Direct Text Encryption**: Streams UTF-8 plaintext from RAM to `age` over a non-blocking `stdin` pipe so you never need to create an unencrypted temporary file on disk first.
   - **RAM Viewer Decryption**: Streams decrypted text from `age`'s `stdout` pipe directly into a read-only in-memory buffer (`allowsUndo = false`, spellcheck/grammar/text-replacement disabled, `window.isRestorable = false`). The buffer auto-wipes after **60 seconds**, on tab switch, or on application termination.

6. **Key Hygiene**
   Generated private key files are written directly to disk by `age-keygen -o` and enforced to `0600` (`chmod S_IRUSR | S_IWUSR`). Secret keys are never displayed in the UI or copied to the pasteboard.

## Host Recommendations & Scope Limitations

- **Enable macOS FileVault**: Ensure full-disk encryption (FileVault) is enabled on macOS so virtual memory swap pages are always encrypted at rest.
- **Compromised Host OS**: Like any user-space desktop application, `age-macos` cannot defend against a compromised kernel, root-level memory inspection, or hardware/OS keyloggers.
- **Clipboard Caution**: Copying public keys uses `NSPasteboard`. Avoid copying sensitive decrypted secrets into third-party clipboard history managers.

## Reporting Vulnerabilities

Please report security issues privately via GitHub Security Advisories ("Report a vulnerability" in the repository's **Security** tab) rather than opening a public issue with exploit details.
