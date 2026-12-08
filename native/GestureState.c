#include "GestureState.h"

#include <math.h>
#include <string.h>

static void cp_sort3(int32_t ids[3]) {
    if (ids[0] > ids[1]) { int32_t t = ids[0]; ids[0] = ids[1]; ids[1] = t; }
    if (ids[1] > ids[2]) { int32_t t = ids[1]; ids[1] = ids[2]; ids[2] = t; }
    if (ids[0] > ids[1]) { int32_t t = ids[0]; ids[0] = ids[1]; ids[1] = t; }
}

static CPTrackedFinger *cp_find_or_add_tracked(CPGestureState *st, int32_t id, float x, float y) {
    int32_t free_idx = -1;
    for (int32_t i = 0; i < CP_MAX_FINGERS; i++) {
        if (st->tracked[i].active && st->tracked[i].id == id) {
            return &st->tracked[i];
        }
        if (!st->tracked[i].active && free_idx < 0) {
            free_idx = i;
        }
    }
    if (free_idx >= 0) {
        st->tracked[free_idx].active = true;
        st->tracked[free_idx].id = id;
        st->tracked[free_idx].start_x = x;
        st->tracked[free_idx].start_y = y;
        return &st->tracked[free_idx];
    }
    return NULL;
}

void cp_gesture_init(CPGestureState *st) {
    memset(st, 0, sizeof(*st));
    st->config.undo_tap_enabled = true;
    st->config.redo_tap_enabled = true;
    st->config.three_finger_drag_enabled = true;
    st->config.tap_max_duration_sec = 0.28;
    st->config.tap_cooldown_sec = 0.14;
    st->config.tap_max_move = 0.045f;
    st->config.palm_max_size = 2.6f;
    st->config.three_finger_scale = 900.0f;
    st->last_tap_time = -10.0;
}

void cp_gesture_reset_cluster(CPGestureState *st) {
    st->in_cluster = false;
    st->tap_canceled = false;
    st->max_fingers = 0;
    st->prev_three_valid = false;
    st->three_travel = 0.0f;
    memset(st->tracked, 0, sizeof(st->tracked));
}

void cp_gesture_cancel_tap(CPGestureState *st) {
    st->tap_canceled = true;
}

void cp_gesture_process_frame(
    CPGestureState *st,
    const CPFinger *fingers,
    int32_t count,
    double timestamp_sec,
    bool allow_actions
) {
    CPFinger active[CP_MAX_FINGERS];
    int32_t active_count = 0;

    if (fingers != NULL && count > 0) {
        for (int32_t i = 0; i < count && active_count < CP_MAX_FINGERS; i++) {
            const CPFinger *f = &fingers[i];
            /* Apple MultitouchSupport state 4 is touching; reject huge palm contacts */
            if (f->state == 4 && f->size <= st->config.palm_max_size) {
                active[active_count++] = *f;
            }
        }
    }

    st->current_fingers = active_count;

    if (!allow_actions) {
        if (active_count == 0) {
            cp_gesture_reset_cluster(st);
        } else {
            st->tap_canceled = true;
            st->prev_three_valid = false;
        }
        return;
    }

    if (active_count == 0) {
        if (st->in_cluster) {
            double duration = timestamp_sec - st->cluster_start_time;
            double since_last = timestamp_sec - st->last_tap_time;

            if (!st->tap_canceled &&
                duration >= 0.0 &&
                duration <= st->config.tap_max_duration_sec &&
                since_last >= st->config.tap_cooldown_sec) {
                if (st->max_fingers == 2 && st->config.undo_tap_enabled) {
                    st->pending_undo += 1;
                    st->last_tap_time = timestamp_sec;
                    st->last_gesture = CP_GESTURE_UNDO;
                } else if (st->max_fingers == 3 && st->config.redo_tap_enabled) {
                    st->pending_redo += 1;
                    st->last_tap_time = timestamp_sec;
                    st->last_gesture = CP_GESTURE_REDO;
                }
            }
            cp_gesture_reset_cluster(st);
        }
        return;
    }

    if (!st->in_cluster) {
        cp_gesture_reset_cluster(st);
        st->in_cluster = true;
        st->cluster_start_time = timestamp_sec;
    }

    if (active_count > st->max_fingers) {
        st->max_fingers = active_count;
    }

    /* 4+ fingers are reserved for macOS system gestures */
    if (st->max_fingers >= 4) {
        st->tap_canceled = true;
    }

    if ((timestamp_sec - st->cluster_start_time) > st->config.tap_max_duration_sec) {
        st->tap_canceled = true;
    }

    /* Track each finger's total travel from touchdown */
    for (int32_t i = 0; i < active_count; i++) {
        CPTrackedFinger *tf = cp_find_or_add_tracked(st, active[i].id, active[i].x, active[i].y);
        if (tf != NULL) {
            float dx = active[i].x - tf->start_x;
            float dy = active[i].y - tf->start_y;
            float dist = sqrtf(dx * dx + dy * dy);
            if (dist > st->config.tap_max_move) {
                st->tap_canceled = true;
            }
        }
    }

    /* 3-finger centroid drag tracking */
    if (active_count == 3 && st->config.three_finger_drag_enabled) {
        int32_t ids[3] = { active[0].id, active[1].id, active[2].id };
        cp_sort3(ids);
        float cx = (active[0].x + active[1].x + active[2].x) / 3.0f;
        float cy = (active[0].y + active[1].y + active[2].y) / 3.0f;

        if (st->prev_three_valid &&
            ids[0] == st->prev_three_ids[0] &&
            ids[1] == st->prev_three_ids[1] &&
            ids[2] == st->prev_three_ids[2]) {
            float dcx = cx - st->prev_three_cx;
            float dcy = cy - st->prev_three_cy;
            float step = sqrtf(dcx * dcx + dcy * dcy);

            if (step < 0.25f) {
                st->three_travel += step;
                if (st->three_travel > 0.012f) {
                    st->tap_canceled = true;
                    st->three_finger_dx += dcx * st->config.three_finger_scale;
                    st->three_finger_dy += dcy * st->config.three_finger_scale;
                }
            }
        }

        st->prev_three_ids[0] = ids[0];
        st->prev_three_ids[1] = ids[1];
        st->prev_three_ids[2] = ids[2];
        st->prev_three_cx = cx;
        st->prev_three_cy = cy;
        st->prev_three_valid = true;
    } else {
        st->prev_three_valid = false;
    }
}
