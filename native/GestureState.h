#ifndef COATPAD_GESTURE_STATE_H
#define COATPAD_GESTURE_STATE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CP_MAX_FINGERS 16

typedef enum {
    CP_GESTURE_NONE  = 0,
    CP_GESTURE_PAN   = 1,
    CP_GESTURE_ORBIT = 2,
    CP_GESTURE_ZOOM  = 3,
    CP_GESTURE_ROLL  = 4,
    CP_GESTURE_UNDO  = 5,
    CP_GESTURE_REDO  = 6
} CPGestureKind;

typedef struct {
    int32_t id;
    float x;       /* Normalized [0..1], left to right */
    float y;       /* Normalized [0..1], bottom to top */
    float size;    /* Contact size; large values indicate palm rest */
    int32_t state; /* 4 = touching in Apple MultitouchSupport */
} CPFinger;

typedef struct {
    bool undo_tap_enabled;
    bool redo_tap_enabled;
    bool three_finger_drag_enabled;
    double tap_max_duration_sec;
    double tap_cooldown_sec;
    float tap_max_move;
    float palm_max_size;
    float three_finger_scale;
} CPGestureConfig;

typedef struct {
    int32_t id;
    float start_x;
    float start_y;
    bool active;
} CPTrackedFinger;

typedef struct {
    CPGestureConfig config;

    bool in_cluster;
    bool tap_canceled;
    double cluster_start_time;
    double last_tap_time;
    int32_t max_fingers;
    int32_t current_fingers;
    CPTrackedFinger tracked[CP_MAX_FINGERS];

    bool prev_three_valid;
    int32_t prev_three_ids[3];
    float prev_three_cx;
    float prev_three_cy;
    float three_travel;

    /* Pending outputs drained by caller */
    float three_finger_dx;
    float three_finger_dy;
    int32_t pending_undo;
    int32_t pending_redo;
    int32_t last_gesture;
} CPGestureState;

void cp_gesture_init(CPGestureState *st);
void cp_gesture_reset_cluster(CPGestureState *st);
void cp_gesture_cancel_tap(CPGestureState *st);
void cp_gesture_process_frame(
    CPGestureState *st,
    const CPFinger *fingers,
    int32_t count,
    double timestamp_sec,
    bool allow_actions
);

#ifdef __cplusplus
}
#endif

#endif /* COATPAD_GESTURE_STATE_H */
