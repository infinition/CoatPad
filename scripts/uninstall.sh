#!/usr/bin/env bash
set -euo pipefail

TARGET_DIRS=()
if [ "$#" -gt 0 ]; then
    TARGET_DIRS=("$@")
else
    for candidate in "$HOME"/Documents/3DCoat*; do
        if [ -d "$candidate/UserPrefs/Scripts/cExtensions" ]; then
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

    if [ -d "$dest" ]; then
        rm -rf "$dest"
        echo "Removed: $dest"
    fi

    if [ -f "$startup_file" ]; then
        tmp_file="${startup_file}.tmp"
        grep -vx "CoatPad" "$startup_file" > "$tmp_file" || true
        mv "$tmp_file" "$startup_file"
    fi
done

echo "CoatPad uninstalled."
