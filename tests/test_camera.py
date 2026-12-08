"""Unit tests for CoatPad 3D camera math."""

import math
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "extension"))

from CoatPad.camera import (
    CameraState,
    WORLD_UP,
    apply_camera_deltas,
    build_camera_state,
    estimate_fov_y_deg,
    estimate_fov_y_from_wvp,
    v_dot,
    v_len,
    v_norm,
    v_sub,
)


class TestCameraMath(unittest.TestCase):
    def _default_state(self) -> CameraState:
        return build_camera_state(
            position=(0.0, 0.0, 10.0),
            pivot=(0.0, 0.0, 0.0),
            forward=(0.0, 0.0, -1.0),
            up=(0.0, 1.0, 0.0),
            fov_y_deg=50.0,
            is_ortho=False,
        )

    def test_pan_moves_camera_and_target_equally(self) -> None:
        st = self._default_state()
        out = apply_camera_deltas(st, viewport_height=800.0, pan_dx=100.0, pan_dy=50.0)
        # Distance preserved
        self.assertAlmostEqual(v_len(v_sub(out.position, out.target)), 10.0, places=5)
        # Dragging right moves camera left (-X), dragging down moves camera up (+Y)
        self.assertLess(out.position[0], 0.0)
        self.assertGreater(out.position[1], 0.0)
        self.assertAlmostEqual(out.position[0], out.target[0], places=6)
        self.assertAlmostEqual(out.position[1], out.target[1], places=6)
        self.assertAlmostEqual(out.pivot[0], out.target[0], places=6)

    def test_pan_invert(self) -> None:
        st = self._default_state()
        normal = apply_camera_deltas(st, viewport_height=800.0, pan_dx=80.0, pan_dy=40.0)
        inverted = apply_camera_deltas(st, viewport_height=800.0, pan_dx=80.0, pan_dy=40.0, invert_pan=True)
        self.assertAlmostEqual(normal.position[0], -inverted.position[0], places=6)
        self.assertAlmostEqual(normal.position[1], -inverted.position[1], places=6)

    def test_orbit_preserves_distance_and_horizon_in_turntable(self) -> None:
        st = self._default_state()
        out = apply_camera_deltas(st, viewport_height=800.0, orbit_dx=120.0, orbit_dy=60.0, turntable=True)
        self.assertAlmostEqual(v_len(v_sub(out.position, out.target)), 10.0, places=5)
        # Camera up should still have positive Y (horizon stays level)
        self.assertGreater(out.up[1], 0.5)
        # Up is orthogonal to view ray
        fwd = v_norm(v_sub(out.target, out.position))
        self.assertAlmostEqual(v_dot(fwd, out.up), 0.0, places=5)

    def test_turntable_clamps_near_poles(self) -> None:
        st = self._default_state()
        # Huge vertical drag should not flip camera past the north/south pole
        out = apply_camera_deltas(st, viewport_height=800.0, orbit_dy=5000.0, turntable=True)
        offset_dir = v_norm(v_sub(out.position, out.target))
        self.assertLess(abs(v_dot(offset_dir, WORLD_UP)), 0.997)

    def test_trackball_free_orbit_preserves_orthonormality(self) -> None:
        st = self._default_state()
        out = apply_camera_deltas(st, viewport_height=800.0, orbit_dx=200.0, orbit_dy=250.0, turntable=False)
        self.assertAlmostEqual(v_len(v_sub(out.position, out.target)), 10.0, places=5)
        fwd = v_norm(v_sub(out.target, out.position))
        self.assertAlmostEqual(v_dot(fwd, out.up), 0.0, places=5)
        self.assertAlmostEqual(v_len(out.up), 1.0, places=5)

    def test_pinch_zoom_in_and_out(self) -> None:
        st = self._default_state()
        zoomed_in = apply_camera_deltas(st, viewport_height=800.0, zoom_delta=0.25)
        zoomed_out = apply_camera_deltas(st, viewport_height=800.0, zoom_delta=-0.25)
        self.assertLess(v_len(v_sub(zoomed_in.position, zoomed_in.target)), 10.0)
        self.assertGreater(v_len(v_sub(zoomed_out.position, zoomed_out.target)), 10.0)

    def test_pinch_zoom_invert(self) -> None:
        st = self._default_state()
        inv = apply_camera_deltas(st, viewport_height=800.0, zoom_delta=0.25, invert_pinch=True)
        self.assertGreater(v_len(v_sub(inv.position, inv.target)), 10.0)

    def test_roll_rotates_up_vector(self) -> None:
        st = self._default_state()
        rolled = apply_camera_deltas(st, viewport_height=800.0, roll_deg=90.0)
        self.assertAlmostEqual(abs(rolled.up[0]), 1.0, places=5)
        self.assertAlmostEqual(rolled.up[1], 0.0, places=5)

    def test_estimate_fov_recovery(self) -> None:
        true_fov = 50.0
        vp_h = 1000.0
        ratio = 0.05
        # Expected pixel offset for a point at ratio * dist above target
        dy = (ratio * vp_h) / (2.0 * math.tan(math.radians(true_fov) * 0.5))
        recovered = estimate_fov_y_deg(500.0, 500.0 - dy, vp_h, world_offset_ratio=ratio)
        self.assertAlmostEqual(recovered, true_fov, places=4)

    def test_estimate_fov_from_wvp_col_and_row_major(self) -> None:
        true_fov = 32.0
        aspect = 16.0 / 10.0
        near, far = 0.1, 1000.0
        f = 1.0 / math.tan(math.radians(true_fov) * 0.5)
        # Standard OpenGL column-vector P * V for camera at (0,0,10) looking at (0,0,0)
        # View translates z by -10, so clip = P * [x, y, z - 10, 1]^T
        a = (far + near) / (near - far)
        b = (2.0 * far * near) / (near - far)
        col_mat = (
            f / aspect, 0.0, 0.0, 0.0,
            0.0, f, 0.0, 0.0,
            0.0, 0.0, a, b - 10.0 * a,
            0.0, 0.0, -1.0, 10.0,
        )
        # Row-vector transpose
        row_mat = tuple(col_mat[c * 4 + r] for r in range(4) for c in range(4))

        for mat in (col_mat, row_mat):
            got = estimate_fov_y_from_wvp(mat, (0.0, 0.0, 10.0), (0.0, 0.0, 0.0), (0.0, 1.0, 0.0))
            self.assertAlmostEqual(got, true_fov, places=3)


if __name__ == "__main__":
    unittest.main()
