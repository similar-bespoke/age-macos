![SalvAge](docs/screenshot.png)

# SalvAge for Omarchy

A native C++ / Qt Quick desktop frontend for [`FiloSottile/age`](https://github.com/FiloSottile/age) built for Omarchy — defaulting to **Post-Quantum Hybrid (`ML-KEM-768 + X25519`)** encryption with zero-disk RAM decryption, in-place RAM editing, and live Omarchy theme & language integration.

## Features

- **Post-Quantum by Default (`mlkem768x25519`)**: Encrypts to `age1pq1…` recipients or directly to identity files (`-i`), including passphrase-encrypted identity files unlocked in memory without writing a plaintext key to disk.
- **Protected PQ Keypair Setup**: Generates a cleartext `pq-public.txt` alongside a passphrase-encrypted `pq-key-encrypted.age` in one folder, zeroing and unlinking the ephemeral raw key immediately.
- **Zero-Disk RAM Viewer & In-Place Edit**: Streams decrypted UTF-8 text from `age` stdout directly into memory (60s auto-clear countdown). Edit in RAM (180s idle auto-clear) and atomically re-encrypt in place without retaining your passphrase in memory (verified via a per-session random-salted HMAC-SHA-256).
- **Direct Text Compose**: Type or paste sensitive notes in RAM and stream them over stdin straight into an `.age` or ASCII-armored `.age.asc` file.
- **Atomic `0600` Output & Isolated PTY**: Stages decrypted files and keys with `O_CREAT | O_EXCL | O_CLOEXEC` (`0600`), publishes atomically via `renameat2(RENAME_NOREPLACE)`, infers missing file extensions on decrypt, and feeds passphrases through an isolated `openpty` with `ECHO` disabled fail-closed.
- **24-Word BIP-39 & Physical Dice Entropy**: Uses `getrandom(2)` in `mlock`-pinned buffers (`explicit_bzero` scrubbed), supports 99+ physical dice rolls (pure deterministic SHA-256 or OS-mixed), active network interface detection, display-only mode, 90s auto-hide, 60s auto-clear clipboard, and a 100% offline passphrase strength estimator.
- **Header Metadata Inspection**: Automatically inspects encrypted files via `age-inspect --json` and switches between Identity Key File and Passphrase (`scrypt`) mode.
- **Omarchy Native**: Follows your Omarchy theme palette, light/dark mode, Hyprland window rounding, and desktop language live (including RTL mirroring), and uses `xdg-desktop-portal` file dialogs.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl+1` / `1` | Switch to Encrypt view |
| `Ctrl+2` / `2` | Switch to Decrypt view |
| `Ctrl+3` / `3` | Switch to Keychain view |
| `Ctrl+Shift+K` | Wipe all RAM buffers, passphrases, and sensitive clipboard |
| `F1` / `Ctrl+?` / `?` | Show or hide keyboard shortcuts |
| `Escape` | Close active dialog or shortcuts overlay |
| `Ctrl+Q` / `Q` | Quit SalvAge (wipes RAM buffers on exit) |

Single-key shortcuts (`1`, `2`, `3`, `?`, `Q`) are automatically disabled while typing into a text field or dialog.

## Build & Test

Requires `base-devel`, `cmake`, `qt6-base`, `qt6-declarative`, `qt6-svg`, `qt6-wayland`, and `age` (v1.4+ recommended for post-quantum support).

```bash
./bin/build
./bin/test -V
cmake --install build --prefix ~/.local
```

You can also pass a file directly on the command line (`salvage secret.age` opens Decrypt and inspects it; `salvage notes.txt` opens Encrypt).

## Screen-Capture Protection (Hyprland / Omarchy)

To hide SalvAge windows from screenshots, screen recordings, and screen sharing:

- **Omarchy** (`~/.config/hypr/hyprland.lua`):
  ```lua
  o.window("^salvage$", { no_screen_share = true })
  ```
- **Standard Hyprland** (`~/.config/hypr/hyprland.conf`):
  ```ini
  windowrulev2 = no_screen_share on, class:^salvage$
  ```

Apply with `hyprctl reload`.

## License

MIT License — see [LICENSE](LICENSE).
