#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

SDK_PATH="$(xcrun --show-sdk-path)"
MIN_MACOS="13.0"
APP_NAME="SalvAge"
APP_VERSION="1.3.2"
BUILD_NUMBER="1.3.2"
UNIVERSAL=false

if [[ "${1:-}" == "--universal" ]]; then
    UNIVERSAL=true
fi

SWIFT_SOURCES=(
    Sources/AgeUI/AgeRunner.swift
    Sources/AgeUI/BIP39Generator.swift
    Sources/AgeUI/PassphraseStrength.swift
    Sources/AgeUI/NordicComponents.swift
    Sources/AgeUI/MainViewController.swift
    Sources/AgeUI/AgeUIApp.swift
)

build_slice() {
    local arch="$1"
    local target="${arch}-apple-macosx${MIN_MACOS}"
    local out_dir=".build/direct/${arch}"
    mkdir -p "$out_dir"

    clang -c Sources/CAgePTY/pty_helper.c \
        -I Sources/CAgePTY/include \
        -isysroot "$SDK_PATH" \
        -target "$target" \
        -O2 -Wall -Wextra \
        -o "$out_dir/pty_helper.o"

    swiftc \
        "${SWIFT_SOURCES[@]}" \
        "$out_dir/pty_helper.o" \
        -import-objc-header Sources/CAgePTY/include/pty_helper.h \
        -sdk "$SDK_PATH" \
        -target "$target" \
        -O -parse-as-library \
        -framework AppKit \
        -o "$out_dir/${APP_NAME}"
}

build_icns() {
    local src_png="Resources/AppIcon.png"
    local dest_icns="$1"
    if [[ ! -f "$src_png" ]]; then
        swift scripts/generate_icon.swift "$src_png"
    fi

    local iconset=".build/direct/AppIcon.iconset"
    rm -rf "$iconset"
    mkdir -p "$iconset"

    sips -z 16 16     "$src_png" --out "$iconset/icon_16x16.png"      >/dev/null
    sips -z 32 32     "$src_png" --out "$iconset/icon_16x16@2x.png"   >/dev/null
    sips -z 32 32     "$src_png" --out "$iconset/icon_32x32.png"      >/dev/null
    sips -z 64 64     "$src_png" --out "$iconset/icon_32x32@2x.png"   >/dev/null
    sips -z 128 128   "$src_png" --out "$iconset/icon_128x128.png"    >/dev/null
    sips -z 256 256   "$src_png" --out "$iconset/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$src_png" --out "$iconset/icon_256x256.png"    >/dev/null
    sips -z 512 512   "$src_png" --out "$iconset/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$src_png" --out "$iconset/icon_512x512.png"    >/dev/null
    cp "$src_png"                      "$iconset/icon_512x512@2x.png"

    # Assemble standard macOS PNG-chunk .icns container (works reliably across all macOS versions & sandboxes).
    python3 - "$iconset" "$dest_icns" << 'PYEOF'
import pathlib, struct, sys

iconset = pathlib.Path(sys.argv[1])
dest = pathlib.Path(sys.argv[2])
entries = [
    (b"icp4", "icon_16x16.png"),
    (b"ic11", "icon_16x16@2x.png"),
    (b"icp5", "icon_32x32.png"),
    (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"),
    (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"),
    (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"),
    (b"ic10", "icon_512x512@2x.png"),
]
chunks = bytearray()
for ostype, filename in entries:
    data = (iconset / filename).read_bytes()
    chunks += ostype + struct.pack(">I", 8 + len(data)) + data
dest.write_bytes(b"icns" + struct.pack(">I", 8 + len(chunks)) + chunks)
PYEOF
}

APP_DIR="${APP_NAME}.app"
rm -rf "$APP_DIR" AgeUI.app
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

if [[ "$UNIVERSAL" == true ]]; then
    echo "Building Universal (arm64 + x86_64) ${APP_NAME} v${APP_VERSION}..."
    build_slice "arm64"
    build_slice "x86_64"
    lipo -create \
        ".build/direct/arm64/${APP_NAME}" \
        ".build/direct/x86_64/${APP_NAME}" \
        -output "$APP_DIR/Contents/MacOS/${APP_NAME}"
else
    HOST_ARCH="$(uname -m)"
    echo "Building native ($HOST_ARCH) ${APP_NAME} v${APP_VERSION}..."
    build_slice "$HOST_ARCH"
    cp ".build/direct/${HOST_ARCH}/${APP_NAME}" "$APP_DIR/Contents/MacOS/${APP_NAME}"
fi

build_icns "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.age-macos.salvage</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign binary and bundle with Hardened Runtime; fail the build if signing or verification fails.
codesign --force --options runtime --sign - "$APP_DIR/Contents/MacOS/${APP_NAME}"
codesign --force --options runtime --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"

echo "Built $APP_DIR (v${APP_VERSION})"
