"""ctypes wrapper around the native macOS libCoatPadBridge.dylib."""

from __future__ import annotations

import ctypes
from pathlib import Path
from typing import Callable, Optional

from .config import CoatPadConfig
from .i18n import Translator

CPTickCallback = ctypes.CFUNCTYPE(None)


class CPBridgeConfig(ctypes.Structure):
    _fields_ = [
        ("enabled", ctypes.c_int32),
        ("language", ctypes.c_int32),
        ("preset", ctypes.c_int32),
        ("two_finger_action", ctypes.c_int32),
        ("shift_two_action", ctypes.c_int32),
        ("three_finger_action", ctypes.c_int32),
        ("one_finger_modifier", ctypes.c_int32),
        ("pinch_action", ctypes.c_int32),
        ("twist_action", ctypes.c_int32),
        ("force_click_action", ctypes.c_int32),
        ("force_click_haptic", ctypes.c_int32),
        ("two_finger_tap_undo", ctypes.c_int32),
        ("three_finger_tap_redo", ctypes.c_int32),
        ("tap_hud", ctypes.c_int32),
        ("tap_window_ms", ctypes.c_int32),
        ("orbit_sensitivity", ctypes.c_float),
        ("pan_sensitivity", ctypes.c_float),
        ("zoom_sensitivity", ctypes.c_float),
        ("turntable", ctypes.c_int32),
        ("momentum", ctypes.c_int32),
        ("invert_orbit_x", ctypes.c_int32),
        ("invert_orbit_y", ctypes.c_int32),
        ("invert_pan", ctypes.c_int32),
        ("invert_pinch", ctypes.c_int32),
    ]


class CPFrameEvents(ctypes.Structure):
    _fields_ = [
        ("orbit_dx", ctypes.c_float),
        ("orbit_dy", ctypes.c_float),
        ("pan_dx", ctypes.c_float),
        ("pan_dy", ctypes.c_float),
        ("zoom_delta", ctypes.c_float),
        ("roll_delta", ctypes.c_float),
        ("undo_count", ctypes.c_int32),
        ("redo_count", ctypes.c_int32),
        ("config_dirty", ctypes.c_int32),
        ("reset_requested", ctypes.c_int32),
        ("active_fingers", ctypes.c_int32),
        ("last_gesture", ctypes.c_int32),
        ("multitouch_available", ctypes.c_int32),
        ("enabled_toggled", ctypes.c_int32),
    ]


def config_to_struct(cfg: CoatPadConfig) -> CPBridgeConfig:
    return CPBridgeConfig(
        enabled=1 if cfg.enabled else 0,
        language=1 if cfg.language == "fr" else 0,
        preset=int(cfg.preset),
        two_finger_action=int(cfg.two_finger_action),
        shift_two_action=int(cfg.shift_two_action),
        three_finger_action=int(cfg.three_finger_action),
        one_finger_modifier=int(cfg.one_finger_modifier),
        pinch_action=int(cfg.pinch_action),
        twist_action=int(cfg.twist_action),
        force_click_action=int(cfg.force_click_action),
        force_click_haptic=1 if cfg.force_click_haptic else 0,
        two_finger_tap_undo=1 if cfg.two_finger_tap_undo else 0,
        three_finger_tap_redo=1 if cfg.three_finger_tap_redo else 0,
        tap_hud=1 if cfg.tap_hud else 0,
        tap_window_ms=int(cfg.tap_window_ms),
        orbit_sensitivity=float(cfg.orbit_sensitivity),
        pan_sensitivity=float(cfg.pan_sensitivity),
        zoom_sensitivity=float(cfg.zoom_sensitivity),
        turntable=1 if cfg.turntable else 0,
        momentum=1 if cfg.momentum else 0,
        invert_orbit_x=1 if cfg.invert_orbit_x else 0,
        invert_orbit_y=1 if cfg.invert_orbit_y else 0,
        invert_pan=1 if cfg.invert_pan else 0,
        invert_pinch=1 if cfg.invert_pinch else 0,
    )


def struct_to_config(st: CPBridgeConfig) -> CoatPadConfig:
    cfg = CoatPadConfig(
        enabled=bool(st.enabled),
        language=Translator.language_from_index(st.language),
        preset=int(st.preset),
        two_finger_action=int(st.two_finger_action),
        shift_two_action=int(st.shift_two_action),
        three_finger_action=int(st.three_finger_action),
        one_finger_modifier=int(st.one_finger_modifier),
        pinch_action=int(st.pinch_action),
        twist_action=int(st.twist_action),
        force_click_action=int(st.force_click_action),
        force_click_haptic=bool(st.force_click_haptic),
        two_finger_tap_undo=bool(st.two_finger_tap_undo),
        three_finger_tap_redo=bool(st.three_finger_tap_redo),
        tap_hud=bool(st.tap_hud),
        tap_window_ms=int(st.tap_window_ms),
        orbit_sensitivity=round(float(st.orbit_sensitivity), 3),
        pan_sensitivity=round(float(st.pan_sensitivity), 3),
        zoom_sensitivity=round(float(st.zoom_sensitivity), 3),
        turntable=bool(st.turntable),
        momentum=bool(st.momentum),
        invert_orbit_x=bool(st.invert_orbit_x),
        invert_orbit_y=bool(st.invert_orbit_y),
        invert_pan=bool(st.invert_pan),
        invert_pinch=bool(st.invert_pinch),
    )
    cfg.clamp()
    return cfg


class NativeBridge:
    """Thin ctypes facade for libCoatPadBridge.dylib."""

    def __init__(self, dylib_path: Optional[Path] = None) -> None:
        if dylib_path is None:
            dylib_path = Path(__file__).resolve().parent / "bin" / "libCoatPadBridge.dylib"
        self.dylib_path = Path(dylib_path)
        self._lib: Optional[ctypes.CDLL] = None
        self._tick_cb_ref = None

    def load(self) -> bool:
        if self._lib is not None:
            return True
        if not self.dylib_path.is_file():
            return False

        lib = ctypes.CDLL(str(self.dylib_path))
        lib.cp_start.argtypes = [ctypes.POINTER(CPBridgeConfig), ctypes.c_char_p]
        lib.cp_start.restype = ctypes.c_int32

        lib.cp_stop.argtypes = []
        lib.cp_stop.restype = None

        lib.cp_set_tick_callback.argtypes = [CPTickCallback]
        lib.cp_set_tick_callback.restype = None

        lib.cp_set_config.argtypes = [ctypes.POINTER(CPBridgeConfig)]
        lib.cp_set_config.restype = None

        lib.cp_get_config.argtypes = [ctypes.POINTER(CPBridgeConfig)]
        lib.cp_get_config.restype = None

        lib.cp_set_strings_json.argtypes = [ctypes.c_char_p]
        lib.cp_set_strings_json.restype = None

        lib.cp_set_pointer_in_viewport.argtypes = [ctypes.c_int32]
        lib.cp_set_pointer_in_viewport.restype = None

        lib.cp_drain_events.argtypes = [ctypes.POINTER(CPFrameEvents)]
        lib.cp_drain_events.restype = None

        lib.cp_show_settings.argtypes = []
        lib.cp_show_settings.restype = None

        lib.cp_hide_settings.argtypes = []
        lib.cp_hide_settings.restype = None

        lib.cp_is_multitouch_available.argtypes = []
        lib.cp_is_multitouch_available.restype = ctypes.c_int32

        self._lib = lib
        return True

    def start(self, cfg: CoatPadConfig, strings_json: str) -> bool:
        if not self.load() or self._lib is None:
            return False
        st = config_to_struct(cfg)
        return bool(self._lib.cp_start(ctypes.byref(st), strings_json.encode("utf-8")))

    def stop(self) -> None:
        if self._lib is not None:
            self._lib.cp_set_tick_callback(CPTickCallback(0))
            self._tick_cb_ref = None
            self._lib.cp_stop()

    def set_tick_callback(self, callback: Optional[Callable[[], None]]) -> None:
        if self._lib is None:
            return
        if callback is None:
            self._tick_cb_ref = None
            self._lib.cp_set_tick_callback(CPTickCallback(0))
        else:
            cb = CPTickCallback(callback)
            self._tick_cb_ref = cb
            self._lib.cp_set_tick_callback(cb)

    def set_config(self, cfg: CoatPadConfig) -> None:
        if self._lib is not None:
            st = config_to_struct(cfg)
            self._lib.cp_set_config(ctypes.byref(st))

    def get_config(self) -> Optional[CoatPadConfig]:
        if self._lib is None:
            return None
        st = CPBridgeConfig()
        self._lib.cp_get_config(ctypes.byref(st))
        return struct_to_config(st)

    def set_strings_json(self, strings_json: str) -> None:
        if self._lib is not None:
            self._lib.cp_set_strings_json(strings_json.encode("utf-8"))

    def set_pointer_in_viewport(self, inside: bool) -> None:
        if self._lib is not None:
            self._lib.cp_set_pointer_in_viewport(1 if inside else 0)

    def drain_events(self) -> CPFrameEvents:
        ev = CPFrameEvents()
        if self._lib is not None:
            self._lib.cp_drain_events(ctypes.byref(ev))
        return ev

    def show_settings(self) -> None:
        if self._lib is not None:
            self._lib.cp_show_settings()

    def hide_settings(self) -> None:
        if self._lib is not None:
            self._lib.cp_hide_settings()

    def is_multitouch_available(self) -> bool:
        if self._lib is None:
            return False
        return bool(self._lib.cp_is_multitouch_available())
