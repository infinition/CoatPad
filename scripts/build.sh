#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
DYLIB_OUT="$ROOT_DIR/extension/CoatPad/bin/libCoatPadBridge.dylib"

RUN_TESTS=0
DO_INSTALL=0
DO_RELEASE=0

for arg in "$@"; do
    case "$arg" in
        --test)    RUN_TESTS=1 ;;
        --install) DO_INSTALL=1 ;;
        --release) DO_RELEASE=1 ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--test] [--install] [--release]" >&2
            exit 1
            ;;
    esac
done

echo "Building universal macOS bridge (arm64 + x86_64)..."
mkdir -p "$(dirname "$DYLIB_OUT")"
clang -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
    -arch arm64 -arch x86_64 \
    -mmacosx-version-min=13.0 \
    -framework Cocoa -framework CoreFoundation \
    -install_name "@loader_path/libCoatPadBridge.dylib" \
    "$ROOT_DIR/native/GestureState.c" \
    "$ROOT_DIR/native/CoatPadBridge.m" \
    -o "$DYLIB_OUT"

codesign --force --sign - "$DYLIB_OUT"
lipo -info "$DYLIB_OUT"

if [ "$RUN_TESTS" -eq 1 ]; then
    echo "Running C gesture state tests..."
    mkdir -p "$ROOT_DIR/build"
    clang -Wall -Wextra -Werror -std=c11 -O2 \
        "$ROOT_DIR/native/GestureState.c" \
        "$ROOT_DIR/tests/test_gestures.c" \
        -lm -o "$ROOT_DIR/build/test_gestures"
    "$ROOT_DIR/build/test_gestures"

    echo "Running Python camera, config, and i18n tests..."
    python3 -m unittest discover -s "$ROOT_DIR/tests" -p "test_*.py" -v
fi

if [ "$DO_INSTALL" -eq 1 ]; then
    "$ROOT_DIR/scripts/install.sh"
fi

if [ "$DO_RELEASE" -eq 1 ]; then
    echo "Packaging CoatPad v${VERSION} release archive..."
    DIST_DIR="$ROOT_DIR/dist"
    STAGE_DIR="$DIST_DIR/CoatPad-${VERSION}"
    ZIP_PATH="$DIST_DIR/CoatPad-${VERSION}-macos-universal.zip"

    rm -rf "$STAGE_DIR" "$ZIP_PATH"
    mkdir -p "$STAGE_DIR/extension"

    cp -R "$ROOT_DIR/extension/CoatPad" "$STAGE_DIR/extension/CoatPad"
    find "$STAGE_DIR" -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
    find "$STAGE_DIR" -name "*.pyc" -delete 2>/dev/null || true
    find "$STAGE_DIR" -name ".DS_Store" -delete 2>/dev/null || true

    cp "$ROOT_DIR/scripts/install.sh" "$STAGE_DIR/install.sh"
    cp "$ROOT_DIR/scripts/uninstall.sh" "$STAGE_DIR/uninstall.sh"
    cp "$ROOT_DIR/LICENSE" "$STAGE_DIR/LICENSE"
    cp "$ROOT_DIR/README.md" "$STAGE_DIR/README.md"
    chmod +x "$STAGE_DIR/install.sh" "$STAGE_DIR/uninstall.sh"

    (cd "$DIST_DIR" && zip -r -q "$(basename "$ZIP_PATH")" "CoatPad-${VERSION}")
    (cd "$DIST_DIR" && shasum -a 256 "$(basename "$ZIP_PATH")" > checksums-sha256.txt)
    rm -rf "$STAGE_DIR"

    echo "Created: $ZIP_PATH"
    cat "$DIST_DIR/checksums-sha256.txt"
fi
