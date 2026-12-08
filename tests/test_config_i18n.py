"""Unit tests for CoatPad config persistence, presets, bridge structs, and i18n parity."""

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "extension"))

from CoatPad.bridge import config_to_struct, struct_to_config
from CoatPad.config import (
    ACTION_ORBIT,
    ACTION_PAN,
    MOD_NONE,
    MOD_OPTION,
    PRESET_BLENDER,
    PRESET_PROCREATE,
    CoatPadConfig,
)
from CoatPad.i18n import Translator


class TestConfigAndI18n(unittest.TestCase):
    def test_presets(self) -> None:
        cfg = CoatPadConfig()
        cfg.apply_preset(PRESET_PROCREATE)
        self.assertEqual(cfg.two_finger_action, ACTION_PAN)
        self.assertEqual(cfg.three_finger_action, ACTION_ORBIT)
        self.assertEqual(cfg.one_finger_modifier, MOD_OPTION)
        self.assertTrue(cfg.two_finger_tap_undo)
        self.assertTrue(cfg.three_finger_tap_redo)

        cfg.apply_preset(PRESET_BLENDER)
        self.assertEqual(cfg.two_finger_action, ACTION_ORBIT)
        self.assertEqual(cfg.three_finger_action, ACTION_PAN)
        self.assertEqual(cfg.one_finger_modifier, MOD_NONE)

    def test_json_roundtrip_and_clamping(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "CoatPad.json"
            cfg = CoatPadConfig(
                language="fr",
                orbit_sensitivity=99.0,
                tap_window_ms=10,
                invert_pan=True,
            )
            cfg.clamp()
            self.assertEqual(cfg.orbit_sensitivity, 3.0)
            self.assertEqual(cfg.tap_window_ms, 150)

            cfg.save(path)
            loaded = CoatPadConfig.load(path)
            self.assertEqual(loaded.language, "fr")
            self.assertEqual(loaded.orbit_sensitivity, 3.0)
            self.assertEqual(loaded.tap_window_ms, 150)
            self.assertTrue(loaded.invert_pan)

    def test_ctypes_struct_roundtrip(self) -> None:
        cfg = CoatPadConfig(
            enabled=True,
            language="fr",
            preset=PRESET_BLENDER,
            force_click_action=ACTION_ORBIT,
            force_click_haptic=False,
            orbit_sensitivity=1.75,
            pan_sensitivity=0.85,
            zoom_sensitivity=1.25,
            turntable=False,
            invert_orbit_y=True,
        )
        cfg.apply_preset(PRESET_BLENDER)
        cfg.force_click_action = ACTION_ORBIT
        cfg.force_click_haptic = False
        st = config_to_struct(cfg)
        back = struct_to_config(st)
        self.assertEqual(back.language, "fr")
        self.assertEqual(back.preset, PRESET_BLENDER)
        self.assertEqual(back.force_click_action, ACTION_ORBIT)
        self.assertFalse(back.force_click_haptic)
        self.assertAlmostEqual(back.orbit_sensitivity, 1.75, places=3)
        self.assertAlmostEqual(back.pan_sensitivity, 0.85, places=3)
        self.assertAlmostEqual(back.zoom_sensitivity, 1.25, places=3)
        self.assertFalse(back.turntable)
        self.assertTrue(back.invert_orbit_y)

    def test_locale_key_parity_and_no_em_dash(self) -> None:
        locales_dir = Path(__file__).resolve().parent.parent / "extension" / "CoatPad" / "locales"
        en = json.loads((locales_dir / "en.json").read_text(encoding="utf-8"))
        fr = json.loads((locales_dir / "fr.json").read_text(encoding="utf-8"))
        self.assertEqual(set(en.keys()), set(fr.keys()))
        for lang_name, catalog in (("en", en), ("fr", fr)):
            for k, v in catalog.items():
                self.assertNotIn("\u2014", v, f"Em dash found in {lang_name}.json[{k}]")
                self.assertTrue(len(v.strip()) > 0, f"Empty translation in {lang_name}.json[{k}]")

    def test_translator_formatting(self) -> None:
        tr = Translator(language="fr")
        self.assertEqual(tr.t("unit.ms", value=280), "280 ms")
        self.assertIn("2", tr.t("status.multitouch_active", fingers=2, gesture="Pan"))
        tr.set_language("en")
        self.assertEqual(tr.t("hud.undo"), "CoatPad: Undo")


if __name__ == "__main__":
    unittest.main()
