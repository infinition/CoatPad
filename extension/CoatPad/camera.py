"""Pure-Python 3D camera math for smooth trackpad Orbit, Pan, Zoom, and Roll."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Tuple

Vec3 = Tuple[float, float, float]

WORLD_UP: Vec3 = (0.0, 1.0, 0.0)
MIN_CAMERA_DISTANCE = 1e-3
MAX_CAMERA_DISTANCE = 1e6
ORBIT_RADIANS_PER_PIXEL = 0.0055
PINCH_ZOOM_RATE = 1.45
MAX_PITCH_DOT = 0.996


def v_add(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def v_sub(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_scale(a: Vec3, s: float) -> Vec3:
    return (a[0] * s, a[1] * s, a[2] * s)


def v_dot(a: Vec3, b: Vec3) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def v_cross(a: Vec3, b: Vec3) -> Vec3:
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_len(a: Vec3) -> float:
    return math.sqrt(v_dot(a, a))


def v_norm(a: Vec3, fallback: Vec3 = (0.0, 0.0, 1.0)) -> Vec3:
    length = v_len(a)
    if length < 1e-9:
        return fallback
    inv = 1.0 / length
    return (a[0] * inv, a[1] * inv, a[2] * inv)


def rotate_axis_angle(v: Vec3, axis: Vec3, angle_rad: float) -> Vec3:
    """Rotate vector v around unit axis by angle_rad using Rodrigues' formula."""
    if abs(angle_rad) < 1e-12:
        return v
    k = v_norm(axis)
    cos_a = math.cos(angle_rad)
    sin_a = math.sin(angle_rad)
    k_dot_v = v_dot(k, v)
    k_cross_v = v_cross(k, v)
    return (
        v[0] * cos_a + k_cross_v[0] * sin_a + k[0] * k_dot_v * (1.0 - cos_a),
        v[1] * cos_a + k_cross_v[1] * sin_a + k[1] * k_dot_v * (1.0 - cos_a),
        v[2] * cos_a + k_cross_v[2] * sin_a + k[2] * k_dot_v * (1.0 - cos_a),
    )


@dataclass
class CameraState:
    position: Vec3
    target: Vec3
    pivot: Vec3
    up: Vec3
    fov_y_deg: float = 50.0
    is_ortho: bool = False


def estimate_fov_y_deg(
    screen_center_y: float,
    screen_offset_y: float,
    viewport_height: float,
    world_offset_ratio: float = 0.05,
    fallback_deg: float = 35.0,
) -> float:
    """Recover vertical FOV in degrees from two projected points in the view plane."""
    dy = abs(screen_offset_y - screen_center_y)
    if dy < 1e-4 or viewport_height < 10.0:
        return fallback_deg
    half_tan = (world_offset_ratio * viewport_height) / (2.0 * dy)
    if half_tan <= 1e-5:
        return fallback_deg
    fov_deg = 2.0 * math.degrees(math.atan(half_tan))
    return max(5.0, min(120.0, fov_deg))


def _mul_row_vec(m: tuple[float, ...], p: Vec3) -> tuple[float, float, float, float]:
    """Multiply row vector [x, y, z, 1] by row-major 4x4 matrix m."""
    x, y, z = p
    return (
        x * m[0] + y * m[4] + z * m[8] + m[12],
        x * m[1] + y * m[5] + z * m[9] + m[13],
        x * m[2] + y * m[6] + z * m[10] + m[14],
        x * m[3] + y * m[7] + z * m[11] + m[15],
    )


def _mul_col_vec(m: tuple[float, ...], p: Vec3) -> tuple[float, float, float, float]:
    """Multiply row-major 4x4 matrix m by column vector [x, y, z, 1]^T."""
    x, y, z = p
    return (
        m[0] * x + m[1] * y + m[2] * z + m[3],
        m[4] * x + m[5] * y + m[6] * z + m[7],
        m[8] * x + m[9] * y + m[10] * z + m[11],
        m[12] * x + m[13] * y + m[14] * z + m[15],
    )


def estimate_fov_y_from_wvp(
    matrix_16: tuple[float, ...],
    position: Vec3,
    target: Vec3,
    up: Vec3,
    fallback_deg: float = 35.0,
) -> float:
    """Recover exact vertical FOV in degrees from a 4x4 WorldViewProj matrix.

    Automatically detects row-vector vs column-vector matrix convention and is
    completely independent of viewport pixel dimensions or Retina scaling.
    """
    if len(matrix_16) != 16:
        return fallback_deg

    dist = v_len(v_sub(target, position))
    if dist < MIN_CAMERA_DISTANCE:
        return fallback_deg

    ratio = 0.1
    p_up = v_add(target, v_scale(v_norm(up, WORLD_UP), ratio * dist))

    for mul in (_mul_row_vec, _mul_col_vec):
        c0 = mul(matrix_16, target)
        c1 = mul(matrix_16, p_up)
        if abs(c0[3]) < 1e-6 or abs(c1[3]) < 1e-6:
            continue
        nx0, ny0 = c0[0] / c0[3], c0[1] / c0[3]
        nx1, ny1 = c1[0] / c1[3], c1[1] / c1[3]
        # Target must project near screen center (NDC ~ 0, 0)
        if abs(nx0) < 0.15 and abs(ny0) < 0.15:
            dny = abs(ny1 - ny0)
            if dny > 1e-4:
                half_tan = ratio / dny
                fov_deg = 2.0 * math.degrees(math.atan(half_tan))
                if 5.0 <= fov_deg <= 120.0:
                    return fov_deg

    return fallback_deg


def build_camera_state(
    position: Vec3,
    pivot: Vec3,
    forward: Vec3,
    up: Vec3,
    fov_y_deg: float = 50.0,
    is_ortho: bool = False,
) -> CameraState:
    """Construct a consistent CameraState aligned along the active view ray."""
    fwd = v_norm(forward, (0.0, 0.0, -1.0))
    up_n = v_norm(up, WORLD_UP)

    to_pivot = v_sub(pivot, position)
    proj_dist = v_dot(to_pivot, fwd)
    if proj_dist < MIN_CAMERA_DISTANCE:
        dist = max(v_len(to_pivot), 10.0)
        target = v_add(position, v_scale(fwd, dist))
    else:
        target = v_add(position, v_scale(fwd, proj_dist))

    return CameraState(
        position=position,
        target=target,
        pivot=pivot,
        up=up_n,
        fov_y_deg=max(5.0, min(120.0, fov_y_deg)),
        is_ortho=is_ortho,
    )


def apply_camera_deltas(
    state: CameraState,
    *,
    viewport_height: float,
    orbit_dx: float = 0.0,
    orbit_dy: float = 0.0,
    pan_dx: float = 0.0,
    pan_dy: float = 0.0,
    zoom_delta: float = 0.0,
    roll_deg: float = 0.0,
    orbit_sensitivity: float = 1.0,
    pan_sensitivity: float = 1.0,
    zoom_sensitivity: float = 1.0,
    turntable: bool = True,
    invert_orbit_x: bool = False,
    invert_orbit_y: bool = False,
    invert_pan: bool = False,
    invert_pinch: bool = False,
) -> CameraState:
    """Apply orbit, pan, zoom, and roll deltas to CameraState without mutating input."""
    pos = state.position
    target = state.target
    pivot = state.pivot
    up = v_norm(state.up, WORLD_UP)

    offset = v_sub(pos, target)
    dist = max(v_len(offset), MIN_CAMERA_DISTANCE)
    fwd = v_norm(v_sub(target, pos), (0.0, 0.0, -1.0))
    right = v_norm(v_cross(fwd, up), (1.0, 0.0, 0.0))
    up = v_norm(v_cross(right, fwd), WORLD_UP)

    # 1. Pan (move camera and target/pivot together in screen space)
    if abs(pan_dx) > 1e-6 or abs(pan_dy) > 1e-6:
        pan_sign = -1.0 if invert_pan else 1.0
        half_fov = math.radians(state.fov_y_deg) * 0.5
        visible_h = 2.0 * dist * math.tan(half_fov)
        world_per_px = visible_h / max(viewport_height, 1.0)
        shift_x = -pan_dx * pan_sign * world_per_px * pan_sensitivity
        shift_y = pan_dy * pan_sign * world_per_px * pan_sensitivity
        shift = v_add(v_scale(right, shift_x), v_scale(up, shift_y))
        pos = v_add(pos, shift)
        target = v_add(target, shift)
        pivot = v_add(pivot, shift)

    # 2. Orbit around target
    if abs(orbit_dx) > 1e-6 or abs(orbit_dy) > 1e-6:
        sx = -1.0 if invert_orbit_x else 1.0
        sy = -1.0 if invert_orbit_y else 1.0
        yaw = -orbit_dx * sx * ORBIT_RADIANS_PER_PIXEL * orbit_sensitivity
        pitch = -orbit_dy * sy * ORBIT_RADIANS_PER_PIXEL * orbit_sensitivity

        offset = v_sub(pos, target)
        if turntable:
            # Turntable orbit: yaw around world Y-up, pitch around camera right with pole clamp
            offset = rotate_axis_angle(offset, WORLD_UP, yaw)
            right = v_norm(rotate_axis_angle(right, WORLD_UP, yaw), (1.0, 0.0, 0.0))
            candidate = rotate_axis_angle(offset, right, pitch)
            cand_dir = v_norm(candidate)
            if abs(v_dot(cand_dir, WORLD_UP)) < MAX_PITCH_DOT:
                offset = candidate
            new_fwd = v_norm(v_scale(offset, -1.0))
            right = v_norm(v_cross(new_fwd, WORLD_UP), right)
            up = v_norm(v_cross(right, new_fwd), WORLD_UP)
        else:
            # Free trackball orbit: no gimbal lock
            offset = rotate_axis_angle(offset, up, yaw)
            right = v_norm(rotate_axis_angle(right, up, yaw), right)
            offset = rotate_axis_angle(offset, right, pitch)
            up = v_norm(rotate_axis_angle(up, right, pitch), up)
            new_fwd = v_norm(v_scale(offset, -1.0))
            right = v_norm(v_cross(new_fwd, up), right)
            up = v_norm(v_cross(right, new_fwd), up)

        pos = v_add(target, offset)

    # 3. Pinch Zoom (exponential distance scaling along view axis)
    if abs(zoom_delta) > 1e-6:
        z_sign = -1.0 if invert_pinch else 1.0
        scale = math.exp(-zoom_delta * z_sign * zoom_sensitivity * PINCH_ZOOM_RATE)
        offset = v_sub(pos, target)
        cur_dist = max(v_len(offset), MIN_CAMERA_DISTANCE)
        new_dist = max(MIN_CAMERA_DISTANCE, min(MAX_CAMERA_DISTANCE, cur_dist * scale))
        pos = v_add(target, v_scale(v_norm(offset), new_dist))

    # 4. Camera Roll (2-finger twist)
    if abs(roll_deg) > 1e-6:
        fwd_now = v_norm(v_sub(target, pos))
        up = v_norm(rotate_axis_angle(up, fwd_now, math.radians(roll_deg)), up)

    return CameraState(
        position=pos,
        target=target,
        pivot=pivot,
        up=up,
        fov_y_deg=state.fov_y_deg,
        is_ortho=state.is_ortho,
    )
