#!/bin/bash
set -euo pipefail

REQUIRE_UNIVERSAL=false
if [[ "${1:-}" == "--require-universal" ]]; then
    REQUIRE_UNIVERSAL=true
    shift
fi

APP_DIR="${1:-SalvAge.app}"
EXEC_NAME="$(plutil -extract CFBundleExecutable raw "${APP_DIR}/Contents/Info.plist")"
BIN="${APP_DIR}/Contents/MacOS/${EXEC_NAME}"

if [[ ! -x "$BIN" ]]; then
    echo "ERROR: Executable not found at $BIN"
    exit 1
fi

ARCHS="$(lipo -archs "$BIN")"
echo "Architectures: $ARCHS"

if [[ "$REQUIRE_UNIVERSAL" == true ]]; then
    for req in arm64 x86_64; do
        if ! grep -qw "$req" <<< "$ARCHS"; then
            echo "ERROR: Missing required architecture '$req' in $BIN"
            exit 1
        fi
    done
fi

for arch in $ARCHS; do
    echo "Checking linked libraries for slice: $arch"
    DEPS="$(otool -L -arch "$arch" "$BIN" | grep '^[[:space:]]' | awk '{print $1}')"
    if [[ -z "$DEPS" ]]; then
        echo "ERROR: No dynamic library dependencies parsed for $arch"
        exit 1
    fi
    DISALLOWED="$(printf '%s\n' "$DEPS" | grep -Ev '^(/System/Library/|/usr/lib/)' || true)"
    if [[ -n "$DISALLOWED" ]]; then
        echo "ERROR: Disallowed non-system dynamic libraries in $arch slice:"
        printf '%s\n' "$DISALLOWED"
        exit 1
    fi
done

echo "Verifying code signature and Hardened Runtime..."
codesign --verify --strict --verbose=2 "$APP_DIR"
CODESIGN_INFO="$(codesign -dvv "$APP_DIR" 2>&1)"
if ! grep -Eq 'flags=.*runtime' <<< "$CODESIGN_INFO"; then
    echo "ERROR: Hardened Runtime flag not present on $APP_DIR"
    printf '%s\n' "$CODESIGN_INFO"
    exit 1
fi

echo "Bundle verification passed: $APP_DIR ($ARCHS)"
