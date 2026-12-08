#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "$SCRIPT_DIR/extension/CoatPad" ]; then
    SOURCE_DIR="$SCRIPT_DIR/extension/CoatPad"
elif [ -d "$SCRIPT_DIR/../extension/CoatPad" ]; then
    SOURCE_DIR="$(cd "$SCRIPT_DIR/../extension/CoatPad" && pwd)"
else
    echo "Error: CoatPad extension directory not found." >&2
    exit 1
fi

if [ ! -f "$SOURCE_DIR/bin/libCoatPadBridge.dylib" ]; then
    echo "Error: libCoatPadBridge.dylib is missing. Run ./scripts/build.sh first." >&2
    exit 1
fi

TARGET_DIRS=()
if [ "$#" -gt 0 ]; then
    TARGET_DIRS=("$@")
else
    for candidate in "$HOME"/Documents/3DCoat*; do
        if [ -d "$candidate/UserPrefs" ]; then
            TARGET_DIRS+=("$candidate")
        fi
    done
fi

if [ "${#TARGET_DIRS[@]}" -eq 0 ]; then
    echo "No 3DCoat Documents folder found under $HOME/Documents/3DCoat*." >&2
    echo "Pass a custom path explicitly: $0 \"/path/to/3DCoatDocumentsFolder\"" >&2
    exit 1
fi

if pgrep -x "3DCoat" >/dev/null 2>&1; then
    echo "Warning: 3DCoat is currently running." >&2
    echo "3DCoat overwrites startup.txt when it exits. Quit 3DCoat first, then re-run this script so CoatPad stays registered in startup.txt." >&2
fi

for doc_dir in "${TARGET_DIRS[@]}"; do
    ext_root="$doc_dir/UserPrefs/Scripts/cExtensions"
    dest="$ext_root/CoatPad"
    startup_file="$ext_root/startup.txt"

    mkdir -p "$ext_root"
    rm -rf "$dest"
    cp -R "$SOURCE_DIR" "$dest"
    find "$dest" -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
    find "$dest" -name ".DS_Store" -delete 2>/dev/null || true

    xattr -cr "$dest" 2>/dev/null || true

    touch "$startup_file"
    if ! grep -qx "CoatPad" "$startup_file"; then
        if [ -s "$startup_file" ] && [ "$(tail -c 1 "$startup_file" | wc -l)" -eq 0 ]; then
            printf '\n' >> "$startup_file"
        fi
        printf 'CoatPad\n' >> "$startup_file"
    fi

    echo "Installed CoatPad into: $dest"
done

echo "Done. Restart 3DCoat (or 3DCoatTextura) to activate CoatPad."
