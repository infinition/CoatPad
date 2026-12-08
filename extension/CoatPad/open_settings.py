"""Menu launcher script to open CoatPad Settings from 3DCoat's Scripts menu."""

from __future__ import annotations

import sys
from pathlib import Path

_THIS_DIR = Path(__file__).resolve().parent
if str(_THIS_DIR.parent) not in sys.path:
    sys.path.insert(0, str(_THIS_DIR.parent))

try:
    from cExtensions.CoatPad.CoatPad import get_extension
except ImportError:
    from CoatPad.CoatPad import get_extension

get_extension().open_settings()
