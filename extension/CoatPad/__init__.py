"""CoatPad macOS trackpad navigation extension for 3DCoat."""

__version__ = "1.0.1"

try:
    import cPy.cCore  # noqa: F401
except ImportError:
    coatPadExtension = None
else:
    from .CoatPad import coatPadExtension, get_extension  # noqa: F401
