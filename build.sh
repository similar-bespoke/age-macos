#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

SDK_PATH="$(xcrun --show-sdk-path)"
MIN_MACOS="13.0"
UNIVERSAL=false

if [[ "${1:-}" == "--universal" ]]; then
    UNIVERSAL=true
fi

SWIFT_SOURCES=(
    Sources/AgeUI/AgeRunner.swift
    Sources/AgeUI/BIP39Generator.swift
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
        -o "$out_dir/AgeUI"
}

APP_DIR="AgeUI.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

if [[ "$UNIVERSAL" == true ]]; then
    echo "Building Universal (arm64 + x86_64) binary..."
    build_slice "arm64"
    build_slice "x86_64"
    lipo -create \
        .build/direct/arm64/AgeUI \
        .build/direct/x86_64/AgeUI \
        -output "$APP_DIR/Contents/MacOS/AgeUI"
else
    HOST_ARCH="$(uname -m)"
    echo "Building native ($HOST_ARCH) binary..."
    build_slice "$HOST_ARCH"
    cp ".build/direct/${HOST_ARCH}/AgeUI" "$APP_DIR/Contents/MacOS/AgeUI"
fi

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AgeUI</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.age-macos</string>
    <key>CFBundleName</key>
    <string>age vault</string>
    <key>CFBundleDisplayName</key>
    <string>age vault</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign binary and bundle with Hardened Runtime; fail the build if signing or verification fails.
codesign --force --options runtime --sign - "$APP_DIR/Contents/MacOS/AgeUI"
codesign --force --options runtime --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"

echo "Built $APP_DIR"
