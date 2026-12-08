"""CoatPad 3DCoat cExtension entry point.

Install folder:
    ~/Documents/3DCoat*/UserPrefs/Scripts/cExtensions/CoatPad/CoatPad.py
"""

from __future__ import annotations

import sys
import time
import traceback
from datetime import datetime
from pathlib import Path
from typing import Optional

_THIS_DIR = Path(__file__).resolve().parent
if str(_THIS_DIR.parent) not in sys.path:
    sys.path.insert(0, str(_THIS_DIR.parent))

import coat
import cPy.cCore
import cPy.cRender
import cPy.Legacy

try:
    from .bridge import NativeBridge
    from .camera import (
        apply_camera_deltas,
        build_camera_state,
        estimate_fov_y_deg,
        estimate_fov_y_from_wvp,
        v_add,
        v_len,
        v_norm,
        v_scale,
        v_sub,
    )
    from .config import CoatPadConfig
    from .i18n import Translator
except ImportError:
    from CoatPad.bridge import NativeBridge
    from CoatPad.camera import (
        apply_camera_deltas,
        build_camera_state,
        estimate_fov_y_deg,
        estimate_fov_y_from_wvp,
        v_add,
        v_len,
        v_norm,
        v_scale,
        v_sub,
    )
    from CoatPad.config import CoatPadConfig
    from CoatPad.i18n import Translator


_SINGLETON_KEY = "_coatpad_extension_singleton"


def _to_tuple(v) -> tuple[float, float, float]:
    return (float(v.x), float(v.y), float(v.z))


def _to_vec3(t: tuple[float, float, float]):
    return coat.vec3(float(t[0]), float(t[1]), float(t[2]))


class CoatPadExtension(cPy.cCore.cExtension):
    """3DCoat extension driving viewport camera and tap shortcuts from macOS trackpad."""

    def __init__(self) -> None:
        cPy.cCore.cExtension.__init__(self)
        self._started = False
        self._menu_registered = False
        self._in_tick = False
        self._logged_first_viewport = False
        self._logged_first_motion = False
        self._last_fov_deg = 35.0
        self._last_motion_time = 0.0
        self._translator = Translator(locales_dir=_THIS_DIR / "locales")
        self._config_path = self._resolve_config_path()
        self._log_path = self._config_path.parent / "CoatPad.log"
        self._config = CoatPadConfig.load(
            self._config_path,
            default_language=self._detect_initial_language(),
        )
        self._translator.set_language(self._config.language)
        self._bridge = NativeBridge(_THIS_DIR / "bin" / "libCoatPadBridge.dylib")
        self._start_bridge()

    def _log(self, msg: str) -> None:
        try:
            self._log_path.parent.mkdir(parents=True, exist_ok=True)
            ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            with self._log_path.open("a", encoding="utf-8") as fh:
                fh.write(f"[{ts}] {msg}\n")
        except Exception:
            pass
        print(msg)

    def _detect_initial_language(self) -> str:
        try:
            coat_lang = str(coat.ui.getCurrentLanguage() or "").lower()
            if coat_lang.startswith("fr"):
                return "fr"
        except Exception:
            pass
        return Translator.detect_system_language()

    def _resolve_config_path(self) -> Path:
        try:
            doc_path = coat.io.documents("UserPrefs/Preferences/CoatPad.json")
            if doc_path:
                return Path(doc_path)
        except Exception:
            pass
        return _THIS_DIR / "CoatPad.json"

    def _register_coat_menu(self) -> None:
        if self._menu_registered:
            return
        try:
            coat.ui.addTranslation("CoatPad_Settings", self._translator.t("menu.settings"))
            if not coat.ui.checkIfMenuItemInserted("CoatPad_Settings"):
                coat.ui.insertInMenu("Scripts", "CoatPad_Settings", str(_THIS_DIR / "open_settings.py"))
            self._menu_registered = True
        except Exception:
            pass

    def _start_bridge(self) -> None:
        if self._started:
            return
        if sys.platform != "darwin":
            self._log(self._translator.t("log.unsupported_os"))
            return
        try:
            ok = self._bridge.start(self._config, self._translator.catalog_json())
            if not ok:
                self._log(self._translator.t("log.bridge_missing", path=str(self._bridge.dylib_path)))
                return
            self._started = True
            self._bridge.set_tick_callback(self._tick)
            self._register_coat_menu()
            mt = "on" if self._bridge.is_multitouch_available() else "fallback"
            self._log(self._translator.t("log.started", mt=mt))
        except Exception:
            self._log(traceback.format_exc())

    def _stop_bridge(self) -> None:
        if not self._started:
            return
        try:
            self._bridge.stop()
        except Exception:
            pass
        self._started = False
        self._log(self._translator.t("log.stopped"))

    # ------------------------------------------------------------------
    # cExtension Lifecycle Hooks
    # ------------------------------------------------------------------

    def onStartup(self) -> None:
        self._start_bridge()

    def afterInit(self) -> None:
        self._start_bridge()
        self._register_coat_menu()

    def onStart(self) -> None:
        self._start_bridge()

    def onStop(self) -> None:
        self._stop_bridge()

    def onExit(self) -> None:
        self._stop_bridge()

    def onExtendMenu(self) -> None:
        self._register_coat_menu()
        try:
            self.menu_item(self._translator.t("menu.settings"), self.open_settings)
        except Exception:
            pass

    def onMessage(self, message: str) -> None:
        if message == "open_settings":
            self.open_settings()

    def open_settings(self) -> None:
        if not self._started:
            self._start_bridge()
        self._bridge.show_settings()

    # ------------------------------------------------------------------
    # Per-Frame Event Pump
    # ------------------------------------------------------------------

    def _pointer_in_viewport(self) -> tuple[bool, float]:
        viewport_h = 800.0
        vp_rect = None
        try:
            vp = cPy.cRender.RenderUtils.GetViewPort()
            if vp is not None:
                x = float(getattr(vp, "x", 0.0) or 0.0)
                y = float(getattr(vp, "y", 0.0) or 0.0)
                w = float(getattr(vp, "w", 0.0) or 0.0)
                h = float(getattr(vp, "h", 0.0) or 0.0)
                if w > 50.0 and h > 50.0:
                    viewport_h = h
                    vp_rect = (x, y, w, h)
        except Exception:
            pass

        try:
            mx = float(cPy.Legacy.GetMouseX())
            my = float(cPy.Legacy.GetMouseY())
            inside = True
            if vp_rect is not None:
                x, y, w, h = vp_rect
                inside = (x <= mx <= x + w) and (y <= my <= y + h)
            if not self._logged_first_viewport:
                self._logged_first_viewport = True
                self._log(
                    f"Viewport check: vp={vp_rect} mouse=({mx:.1f},{my:.1f}) inside={inside}"
                )
            return (inside, viewport_h)
        except Exception:
            pass

        return (True, viewport_h)

    def _read_wvp_matrix(self) -> Optional[tuple[float, ...]]:
        try:
            m = cPy.cRender.RenderUtils.GetWorldViewProjTM()
            if m is None:
                return None
            vals = []
            for r in range(4):
                for c in range(4):
                    vals.append(float(m.GetElem(r, c)))
            return tuple(vals)
        except Exception:
            return None

    def _estimate_current_fov(self, pos, target, up, viewport_height: float) -> float:
        now = time.monotonic()
        # Lock FOV during a continuous gesture so it can never drift via feedback
        if (now - self._last_motion_time) < 0.35:
            return self._last_fov_deg

        # 1. Exact resolution-independent recovery from 4x4 WorldViewProj matrix
        mat16 = self._read_wvp_matrix()
        if mat16 is not None:
            fov_wvp = estimate_fov_y_from_wvp(mat16, pos, target, up, fallback_deg=-1.0)
            if fov_wvp > 0.0:
                self._last_fov_deg = fov_wvp
                return fov_wvp

        # 2. Fallback via screen-space projection
        try:
            dist = max(v_len(v_sub(target, pos)), 1e-3)
            ratio = 0.05
            p_up = v_add(target, v_scale(v_norm(up), ratio * dist))
            s0 = coat.Camera.getWorldToScreenSpace(_to_vec3(target))
            s1 = coat.Camera.getWorldToScreenSpace(_to_vec3(p_up))
            fov = estimate_fov_y_deg(
                float(s0.y),
                float(s1.y),
                viewport_height,
                world_offset_ratio=ratio,
                fallback_deg=self._last_fov_deg,
            )
            self._last_fov_deg = fov
            return fov
        except Exception:
            return self._last_fov_deg

    def _apply_camera(self, ev, viewport_height: float) -> None:
        has_motion = (
            abs(ev.orbit_dx) > 1e-5
            or abs(ev.orbit_dy) > 1e-5
            or abs(ev.pan_dx) > 1e-5
            or abs(ev.pan_dy) > 1e-5
            or abs(ev.zoom_delta) > 1e-5
            or abs(ev.roll_delta) > 1e-5
        )
        if not has_motion:
            return

        pos = _to_tuple(coat.Camera.getPosition())
        pivot = _to_tuple(coat.Camera.getPivot())
        fwd = _to_tuple(coat.Camera.getForward())
        up = _to_tuple(coat.Camera.getUp())
        is_ortho = bool(coat.Camera.isOrtho())

        state = build_camera_state(pos, pivot, fwd, up, fov_y_deg=self._last_fov_deg, is_ortho=is_ortho)
        state.fov_y_deg = self._estimate_current_fov(state.position, state.target, state.up, viewport_height)

        updated = apply_camera_deltas(
            state,
            viewport_height=viewport_height,
            orbit_dx=float(ev.orbit_dx),
            orbit_dy=float(ev.orbit_dy),
            pan_dx=float(ev.pan_dx),
            pan_dy=float(ev.pan_dy),
            zoom_delta=float(ev.zoom_delta),
            roll_deg=float(ev.roll_delta),
            orbit_sensitivity=self._config.orbit_sensitivity,
            pan_sensitivity=self._config.pan_sensitivity,
            zoom_sensitivity=self._config.zoom_sensitivity,
            turntable=self._config.turntable,
            invert_orbit_x=self._config.invert_orbit_x,
            invert_orbit_y=self._config.invert_orbit_y,
            invert_pan=self._config.invert_pan,
            invert_pinch=self._config.invert_pinch,
        )

        coat.Camera.setCamera(
            _to_vec3(updated.position),
            _to_vec3(updated.target),
            float(updated.fov_y_deg),
            _to_vec3(updated.up),
        )
        coat.Camera.setPivot(_to_vec3(updated.pivot))
        if is_ortho and not coat.Camera.isOrtho():
            coat.Camera.setOrtho(True)
        self._last_motion_time = time.monotonic()
        if not self._logged_first_motion:
            self._logged_first_motion = True
            mat_after = self._read_wvp_matrix()
            fov_after = (
                estimate_fov_y_from_wvp(mat_after, updated.position, updated.target, updated.up, fallback_deg=-1.0)
                if mat_after is not None
                else -1.0
            )
            self._log(
                f"First camera gesture applied: pan=({ev.pan_dx:.1f},{ev.pan_dy:.1f}) "
                f"orbit=({ev.orbit_dx:.1f},{ev.orbit_dy:.1f}) zoom={ev.zoom_delta:.3f} "
                f"fov_in={updated.fov_y_deg:.2f} fov_after={fov_after:.2f} ortho={is_ortho}"
            )

    def _trigger_undo(self, count: int) -> None:
        for _ in range(min(count, 4)):
            if not coat.ui.cmd("UNDO"):
                coat.ui.cmd("$UNDO")
        if self._config.tap_hud:
            try:
                coat.ui.showInfoMessage(self._translator.t("hud.undo"), 650)
            except Exception:
                pass

    def _trigger_redo(self, count: int) -> None:
        for _ in range(min(count, 4)):
            if not coat.ui.cmd("REDO"):
                coat.ui.cmd("$REDO")
        if self._config.tap_hud:
            try:
                coat.ui.showInfoMessage(self._translator.t("hud.redo"), 650)
            except Exception:
                pass

    def _sync_config_from_ui(self, reset_requested: bool) -> None:
        if reset_requested:
            lang = self._config.language
            self._config = CoatPadConfig(language=lang)
            self._config.clamp()
            self._config.save(self._config_path)
            self._bridge.set_config(self._config)
            return

        new_cfg = self._bridge.get_config()
        if new_cfg is None:
            return
        lang_changed = (new_cfg.language != self._config.language)
        self._config = new_cfg
        self._config.save(self._config_path)
        if lang_changed:
            self._translator.set_language(self._config.language)
            self._bridge.set_strings_json(self._translator.catalog_json())
            try:
                coat.ui.addTranslation("CoatPad_Settings", self._translator.t("menu.settings"))
            except Exception:
                pass

    def _tick(self) -> None:
        if self._in_tick or not self._started:
            return
        self._in_tick = True
        try:
            inside, viewport_h = self._pointer_in_viewport()
            self._bridge.set_pointer_in_viewport(inside)

            ev = self._bridge.drain_events()

            if ev.config_dirty:
                self._sync_config_from_ui(bool(ev.reset_requested))

            if ev.enabled_toggled != 0 and self._config.tap_hud:
                key = "hud.enabled" if ev.enabled_toggled > 0 else "hud.disabled"
                try:
                    coat.ui.showInfoMessage(self._translator.t(key), 900)
                except Exception:
                    pass

            if not self._config.enabled:
                return

            self._apply_camera(ev, viewport_h)

            if ev.undo_count > 0:
                self._trigger_undo(int(ev.undo_count))
            if ev.redo_count > 0:
                self._trigger_redo(int(ev.redo_count))
        except Exception:
            self._log(traceback.format_exc())
        finally:
            self._in_tick = False

    def preprocess(self) -> None:
        if not self._started:
            self._start_bridge()
        self._tick()


def get_extension() -> CoatPadExtension:
    inst: Optional[CoatPadExtension] = getattr(sys, _SINGLETON_KEY, None)
    if inst is None:
        inst = CoatPadExtension()
        setattr(sys, _SINGLETON_KEY, inst)
    return inst


def _reload_or_start() -> CoatPadExtension:
    old: Optional[CoatPadExtension] = getattr(sys, _SINGLETON_KEY, None)
    if old is not None:
        try:
            old.onStop()
        except Exception:
            pass
        setattr(sys, _SINGLETON_KEY, None)
    return get_extension()


coatPadExtension = _reload_or_start()
