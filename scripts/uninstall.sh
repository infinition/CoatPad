#!/usr/bin/env bash
set -euo pipefail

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
    echo "No 3DCoat Documents folders found."
    exit 0
fi

for doc_dir in "${TARGET_DIRS[@]}"; do
    ext_root="$doc_dir/UserPrefs/Scripts/cExtensions"
    dest="$ext_root/CoatPad"
    startup_file="$ext_root/startup.txt"
    rooms_init="$doc_dir/UserPrefs/Rooms/CustomRooms/__init__.py"
    extra_menu="$doc_dir/UserPrefs/Scripts/ExtraMenuItems/CoatPad_Settings.xml"

    if [ -d "$dest" ]; then
        rm -rf "$dest"
        echo "Removed: $dest"
    fi

    if [ -f "$startup_file" ]; then
        tmp_file="${startup_file}.tmp"
        grep -vx "CoatPad" "$startup_file" > "$tmp_file" || true
        mv "$tmp_file" "$startup_file"
    fi

    if [ -f "$extra_menu" ]; then
        rm -f "$extra_menu"
    fi

    if [ -f "$rooms_init" ] && grep -q ">>> CoatPad AutoStart >>>" "$rooms_init"; then
        python3 - "$rooms_init" << 'PY'
import re, sys
from pathlib import Path
p = Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
cleaned = re.sub(r"\n?# >>> CoatPad AutoStart >>>.*?# <<< CoatPad AutoStart <<<\n?", "\n", txt, flags=re.S)
p.write_text(cleaned.strip() + "\n" if cleaned.strip() else " ", encoding="utf-8")
PY
        rm -f "$(dirname "$rooms_init")/__pycache__/__init__.cpython-"*.pyc 2>/dev/null || true
        echo "Cleaned auto-start hook in: $rooms_init"
    fi
done

echo "CoatPad uninstalled."
