"""Configuration schema, presets, and JSON persistence for CoatPad."""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Dict

# Integer enum values matching native/CoatPadBridge.h
ACTION_NONE = 0
ACTION_PAN = 1
ACTION_ORBIT = 2
ACTION_ZOOM = 3
ACTION_ROLL = 4

MOD_NONE = 0
MOD_OPTION = 1
MOD_CONTROL = 2
MOD_COMMAND = 3

PRESET_PROCREATE = 0
PRESET_BLENDER = 1
PRESET_CUSTOM = 2


@dataclass
class CoatPadConfig:
    enabled: bool = True
    language: str = "en"
    preset: int = PRESET_PROCREATE
    two_finger_action: int = ACTION_PAN
    shift_two_action: int = ACTION_ORBIT
    three_finger_action: int = ACTION_ORBIT
    one_finger_modifier: int = MOD_OPTION
    pinch_action: int = ACTION_ZOOM
    twist_action: int = ACTION_NONE
    force_click_action: int = ACTION_PAN
    force_click_haptic: bool = True
    two_finger_tap_undo: bool = True
    three_finger_tap_redo: bool = True
    tap_hud: bool = True
    tap_window_ms: int = 280
    orbit_sensitivity: float = 1.0
    pan_sensitivity: float = 1.0
    zoom_sensitivity: float = 1.0
    turntable: bool = True
    momentum: bool = True
    invert_orbit_x: bool = False
    invert_orbit_y: bool = False
    invert_pan: bool = False
    invert_pinch: bool = False

    def apply_preset(self, preset: int) -> None:
        self.preset = preset
        if preset == PRESET_PROCREATE:
            self.two_finger_action = ACTION_PAN
            self.shift_two_action = ACTION_ORBIT
            self.three_finger_action = ACTION_ORBIT
            self.one_finger_modifier = MOD_OPTION
            self.pinch_action = ACTION_ZOOM
            self.twist_action = ACTION_NONE
            self.force_click_action = ACTION_PAN
            self.force_click_haptic = True
            self.two_finger_tap_undo = True
            self.three_finger_tap_redo = True
        elif preset == PRESET_BLENDER:
            self.two_finger_action = ACTION_ORBIT
            self.shift_two_action = ACTION_PAN
            self.three_finger_action = ACTION_PAN
            self.one_finger_modifier = MOD_NONE
            self.pinch_action = ACTION_ZOOM
            self.twist_action = ACTION_NONE
            self.force_click_action = ACTION_PAN
            self.force_click_haptic = True
            self.two_finger_tap_undo = True
            self.three_finger_tap_redo = True

    def clamp(self) -> None:
        self.language = "fr" if str(self.language).lower().startswith("fr") else "en"
        self.preset = max(0, min(2, int(self.preset)))
        self.two_finger_action = _clamp_int(self.two_finger_action, 0, 2)
        self.shift_two_action = _clamp_int(self.shift_two_action, 0, 3)
        self.three_finger_action = _clamp_int(self.three_finger_action, 0, 2)
        self.one_finger_modifier = _clamp_int(self.one_finger_modifier, 0, 3)
        self.pinch_action = ACTION_ZOOM if int(self.pinch_action) == ACTION_ZOOM else ACTION_NONE
        self.twist_action = ACTION_ROLL if int(self.twist_action) == ACTION_ROLL else ACTION_NONE
        self.force_click_action = _clamp_int(self.force_click_action, 0, 3)
        self.force_click_haptic = bool(self.force_click_haptic)
        self.tap_window_ms = _clamp_int(self.tap_window_ms, 150, 420)
        self.orbit_sensitivity = _clamp_float(self.orbit_sensitivity, 0.2, 3.0)
        self.pan_sensitivity = _clamp_float(self.pan_sensitivity, 0.2, 3.0)
        self.zoom_sensitivity = _clamp_float(self.zoom_sensitivity, 0.2, 3.0)

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: Dict[str, Any], default_language: str = "en") -> "CoatPadConfig":
        cfg = cls(language=default_language)
        valid_fields = set(cls.__dataclass_fields__.keys())
        for key, value in data.items():
            if key in valid_fields:
                setattr(cfg, key, value)
        cfg.clamp()
        return cfg

    def save(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = path.with_suffix(".tmp")
        with tmp_path.open("w", encoding="utf-8") as fh:
            json.dump(self.to_dict(), fh, indent=2, sort_keys=True)
        tmp_path.replace(path)

    @classmethod
    def load(cls, path: Path, default_language: str = "en") -> "CoatPadConfig":
        if not path.is_file():
            cfg = cls(language=default_language)
            cfg.clamp()
            return cfg
        try:
            with path.open("r", encoding="utf-8") as fh:
                raw = json.load(fh)
            if isinstance(raw, dict):
                return cls.from_dict(raw, default_language=default_language)
        except Exception:
            pass
        cfg = cls(language=default_language)
        cfg.clamp()
        return cfg


def _clamp_int(val: Any, lo: int, hi: int) -> int:
    try:
        iv = int(val)
    except Exception:
        iv = lo
    return max(lo, min(hi, iv))


def _clamp_float(val: Any, lo: float, hi: float) -> float:
    try:
        fv = float(val)
    except Exception:
        fv = 1.0
    return max(lo, min(hi, fv))
