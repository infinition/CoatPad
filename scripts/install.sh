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
    echo "Note: 3DCoat is currently running. Restart 3DCoat after installation to load CoatPad." >&2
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

    # 1. Register in cExtensions/startup.txt
    touch "$startup_file"
    if ! grep -qx "CoatPad" "$startup_file"; then
        if [ -s "$startup_file" ] && [ "$(tail -c 1 "$startup_file" | wc -l)" -eq 0 ]; then
            printf '\n' >> "$startup_file"
        fi
        printf 'CoatPad\n' >> "$startup_file"
    fi

    # 2. Register reliable auto-start hook in CustomRooms/__init__.py (always imported by 3DCoat on boot)
    rooms_init="$doc_dir/UserPrefs/Rooms/CustomRooms/__init__.py"
    if [ -d "$(dirname "$rooms_init")" ]; then
        touch "$rooms_init"
        if ! grep -q ">>> CoatPad AutoStart >>>" "$rooms_init"; then
            cat << 'HOOK' >> "$rooms_init"

# >>> CoatPad AutoStart >>>
try:
    import cExtensions.CoatPad  # noqa: F401
except Exception:
    pass
# <<< CoatPad AutoStart <<<
HOOK
            rm -f "$(dirname "$rooms_init")/__pycache__/__init__.cpython-"*.pyc 2>/dev/null || true
        fi
    fi

    # 3. Register CoatPad Settings entry in 3DCoat's Scripts menu
    extra_dir="$doc_dir/UserPrefs/Scripts/ExtraMenuItems"
    mkdir -p "$extra_dir"
    cat << XML > "$extra_dir/CoatPad_Settings.xml"
<ClassArray.ExtraMenuItem>
	<ExtraMenuItem>
		<MenuPath>Scripts</MenuPath>
		<MenuItem>CoatPad_Settings</MenuItem>
		<inRoom></inRoom>
		<inSection></inSection>
		<Command>script:${dest}/open_settings.py</Command>
	</ExtraMenuItem>
</ClassArray.ExtraMenuItem>
XML

    echo "Installed CoatPad into: $dest"
done

echo "Done. Restart 3DCoat (or 3DCoatTextura) to activate CoatPad automatically."
