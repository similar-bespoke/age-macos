#!/usr/bin/env bash
# create_recovery_kit.sh — Build a self-contained, offline long-term recovery kit
# for decrypting standard age-encryption.org/v1 files on any platform or in the future.
#
# Bundles:
#   1. Official C2SP age v1 format specification (spec/age.md & spec/age-plugin.md)
#   2. Official FiloSottile/age Go source tarball + release proof + BSD-3-Clause license
#   3. Official pre-built static binaries for macOS, Linux, and Windows (arm64 + amd64) + proofs
#   4. Plain-text RECOVERY_README.txt with offline decryption & from-source build instructions
#   5. Verified SHA256SUMS.txt manifest for every file in the kit
#
# Usage:
#   ./scripts/create_recovery_kit.sh [--version v1.4.0] [--output /path/to/dir] [--archive]

set -euo pipefail

VERSION=""
OUTPUT_DIR=""
MAKE_ARCHIVE=false

usage() {
    cat <<'EOF'
Usage: create_recovery_kit.sh [OPTIONS]

Build a self-contained offline recovery kit for decrypting .age files decades from now.

Options:
  --version TAG     Pin a specific FiloSottile/age release tag (default: latest)
  --output DIR      Destination directory (default: ./age-recovery-kit-<version>)
  --archive         Also create a single .tar.gz archive alongside the directory
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="${2:-}"
            [[ -n "$VERSION" ]] || { echo "Error: --version requires a tag (e.g. v1.4.0)" >&2; exit 1; }
            shift 2
            ;;
        --output)
            OUTPUT_DIR="${2:-}"
            [[ -n "$OUTPUT_DIR" ]] || { echo "Error: --output requires a directory path" >&2; exit 1; }
            shift 2
            ;;
        --archive)
            MAKE_ARCHIVE=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

for cmd in curl python3 tar; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: required tool '$cmd' not found in PATH." >&2
        exit 1
    fi
done

if command -v shasum >/dev/null 2>&1; then
    SHA256_CMD=(shasum -a 256)
elif command -v sha256sum >/dev/null 2>&1; then
    SHA256_CMD=(sha256sum)
else
    echo "Error: neither 'shasum' nor 'sha256sum' found in PATH." >&2
    exit 1
fi

curl_fetch() {
    local url="$1"
    local dest="$2"
    curl --proto '=https' --tlsv1.2 -fsSL \
        -H "User-Agent: SalvAge-RecoveryKit/1.3" \
        "$url" -o "$dest"
    if [[ ! -s "$dest" ]]; then
        echo "Error: downloaded file is empty: $dest ($url)" >&2
        exit 1
    fi
}

TMP_JSON="$(mktemp)"
trap 'rm -f "$TMP_JSON"' EXIT

if [[ -n "$VERSION" ]]; then
    API_URL="https://api.github.com/repos/FiloSottile/age/releases/tags/${VERSION}"
else
    API_URL="https://api.github.com/repos/FiloSottile/age/releases/latest"
fi

echo "Fetching release metadata from ${API_URL}..."
curl_fetch "$API_URL" "$TMP_JSON"

RELEASE_TAG="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d["tag_name"])
' "$TMP_JSON")"

if [[ -z "$OUTPUT_DIR" ]]; then
    OUTPUT_DIR="./age-recovery-kit-${RELEASE_TAG}"
fi

if [[ -e "$OUTPUT_DIR" ]]; then
    echo "Error: destination already exists: $OUTPUT_DIR" >&2
    echo "Choose a different path with --output or remove the existing directory." >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR/spec" "$OUTPUT_DIR/source" "$OUTPUT_DIR/binaries"

echo "Building age ${RELEASE_TAG} recovery kit in: ${OUTPUT_DIR}"

# 1. Download official C2SP specifications
echo "  [1/4] Downloading C2SP age v1 specifications..."
curl_fetch "https://raw.githubusercontent.com/C2SP/C2SP/main/age.md" "$OUTPUT_DIR/spec/age.md"
curl_fetch "https://raw.githubusercontent.com/C2SP/C2SP/main/age-plugin.md" "$OUTPUT_DIR/spec/age-plugin.md"

# 2. Download BSD-3-Clause license from the exact release tag
echo "  [2/4] Downloading FiloSottile/age source & license (${RELEASE_TAG})..."
curl_fetch "https://raw.githubusercontent.com/FiloSottile/age/${RELEASE_TAG}/LICENSE" "$OUTPUT_DIR/source/LICENSE.txt"

# Extract matching asset URLs from GitHub release JSON
ASSET_LIST="$(python3 -c '
import json, sys

d = json.load(open(sys.argv[1]))
tag = d["tag_name"]

wanted_source = {
    f"age-{tag}-source.tar.gz",
    f"age-{tag}-source.tar.gz.proof",
}
wanted_binaries = {
    f"age-{tag}-darwin-arm64.tar.gz",
    f"age-{tag}-darwin-arm64.tar.gz.proof",
    f"age-{tag}-darwin-amd64.tar.gz",
    f"age-{tag}-darwin-amd64.tar.gz.proof",
    f"age-{tag}-linux-amd64.tar.gz",
    f"age-{tag}-linux-amd64.tar.gz.proof",
    f"age-{tag}-linux-arm64.tar.gz",
    f"age-{tag}-linux-arm64.tar.gz.proof",
    f"age-{tag}-windows-amd64.zip",
    f"age-{tag}-windows-amd64.zip.proof",
    f"age-{tag}-windows-arm64.zip",
    f"age-{tag}-windows-arm64.zip.proof",
}

found_source = False
for asset in d.get("assets", []):
    name = asset["name"]
    url = asset["browser_download_url"]
    if not url.startswith("https://github.com/FiloSottile/age/releases/download/"):
        continue
    if name in wanted_source:
        if name.endswith(".tar.gz"):
            found_source = True
        print(f"source\t{name}\t{url}")
    elif name in wanted_binaries:
        print(f"binaries\t{name}\t{url}")

if not found_source:
    # Fallback to GitHub tag source tarball for older releases without a dedicated source asset
    print(f"source\tage-{tag}-source.tar.gz\thttps://github.com/FiloSottile/age/archive/refs/tags/{tag}.tar.gz")
' "$TMP_JSON")"

echo "  [3/4] Downloading official source & cross-platform static binaries..."
while IFS=$'\t' read -r subdir filename url; do
    [[ -n "$subdir" ]] || continue
    echo "        -> ${subdir}/${filename}"
    curl_fetch "$url" "${OUTPUT_DIR}/${subdir}/${filename}"
done <<< "$ASSET_LIST"

# 3. Write plain-text RECOVERY_README.txt
echo "  [4/4] Writing RECOVERY_README.txt and SHA256SUMS.txt..."
CREATED_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

cat > "$OUTPUT_DIR/RECOVERY_README.txt" <<EOF
===============================================================================
AGE LONG-TERM RECOVERY KIT (${RELEASE_TAG})
Generated: ${CREATED_UTC}
===============================================================================

Store this folder UNENCRYPTED alongside your encrypted .age backups (e.g., on
external drives, USB sticks, or cloud storage). It contains everything needed
to decrypt standard age-encryption.org/v1 files on any major OS—or to rebuild
a decryptor from source or from the specification decades from now.

-------------------------------------------------------------------------------
1. CONTENTS
-------------------------------------------------------------------------------
  binaries/   Pre-built static binaries for macOS (Apple Silicon & Intel),
              Linux (x86_64 & ARM64), and Windows (x86_64 & ARM64), plus
              official release .proof provenance files.
  source/     Complete Go source code for FiloSottile/age ${RELEASE_TAG}
              (BSD-3-Clause license) + release .proof file.
  spec/       Official C2SP age v1 specification (age.md & age-plugin.md).
  SHA256SUMS.txt
              SHA-256 checksums for every file in this recovery kit.

-------------------------------------------------------------------------------
2. DECRYPTING FILES USING THE BUNDLED BINARIES
-------------------------------------------------------------------------------
Extract the archive for your platform from binaries/, then run:

  Passphrase-encrypted file (scrypt):
    ./age/age -d -o output.txt secret.txt.age

  Key-encrypted file (Post-Quantum ML-KEM-768+X25519 or Classic X25519):
    ./age/age -d -i path/to/your-key.txt -o output.txt secret.txt.age

  Inspect a file's encryption header without decrypting:
    ./age/age-inspect secret.txt.age

On Windows (PowerShell):
    .\age\age.exe -d -o output.txt secret.txt.age
    .\age\age.exe -d -i your-key.txt -o output.txt secret.txt.age

-------------------------------------------------------------------------------
3. REBUILDING 'age' FROM THE BUNDLED SOURCE CODE
-------------------------------------------------------------------------------
If none of the bundled binaries run on your future OS/CPU, install Go and build
from source/age-${RELEASE_TAG}-source.tar.gz:

    tar -xzf source/age-${RELEASE_TAG}-source.tar.gz
    cd age-*
    go build -o age ./cmd/age
    go build -o age-keygen ./cmd/age-keygen
    go build -o age-inspect ./cmd/age-inspect

-------------------------------------------------------------------------------
4. WRITING A DECRYPTOR FROM SCRATCH (NO GO / FAR FUTURE)
-------------------------------------------------------------------------------
If Go and the bundled binaries are no longer available, spec/age.md contains
the complete, self-contained age-encryption.org/v1 specification. It relies
only on standard cryptographic primitives available in virtually every
programming language:
  - Payload encryption: STREAM with ChaCha20-Poly1305 (64 KiB chunks) + HKDF-SHA-256
  - Passphrase wrap:    scrypt -> ChaCha20-Poly1305
  - Post-Quantum wrap:  ML-KEM-768 (NIST FIPS 203) + X25519 hybrid KEM
  - Classic wrap:       X25519 (RFC 7748)

-------------------------------------------------------------------------------
5. VERIFYING THIS RECOVERY KIT
-------------------------------------------------------------------------------
From inside this directory, verify file integrity:
  macOS:  shasum -a 256 -c SHA256SUMS.txt
  Linux:  sha256sum -c SHA256SUMS.txt
EOF

# 4. Generate and self-verify SHA256SUMS.txt
(
    cd "$OUTPUT_DIR"
    find RECOVERY_README.txt spec source binaries -type f | LC_ALL=C sort | while IFS= read -r relpath; do
        "${SHA256_CMD[@]}" "$relpath"
    done > SHA256SUMS.txt
    "${SHA256_CMD[@]}" -c SHA256SUMS.txt >/dev/null
)

KIT_SIZE="$(du -sh "$OUTPUT_DIR" | awk '{print $1}')"
echo ""
echo "Recovery kit ready: ${OUTPUT_DIR} (${KIT_SIZE}, checksums verified)"

if [[ "$MAKE_ARCHIVE" == "true" ]]; then
    PARENT_DIR="$(dirname "$OUTPUT_DIR")"
    BASE_NAME="$(basename "$OUTPUT_DIR")"
    ARCHIVE_PATH="${OUTPUT_DIR}.tar.gz"
    tar -C "$PARENT_DIR" -czf "$ARCHIVE_PATH" "$BASE_NAME"
    ARCHIVE_SIZE="$(du -sh "$ARCHIVE_PATH" | awk '{print $1}')"
    echo "Archive created:    ${ARCHIVE_PATH} (${ARCHIVE_SIZE})"
fi
