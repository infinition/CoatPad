"""Auto-startup hook executed by 3DCoat when CoatPad is listed in startup.txt."""

from __future__ import annotations

try:
    from .CoatPad import get_extension

    ext = get_extension()
    ext.onStartup()
except Exception:
    import traceback

    traceback.print_exc()
