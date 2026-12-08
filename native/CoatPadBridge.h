#ifndef COATPAD_BRIDGE_H
#define COATPAD_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    CP_ACTION_NONE  = 0,
    CP_ACTION_PAN   = 1,
    CP_ACTION_ORBIT = 2,
    CP_ACTION_ZOOM  = 3,
    CP_ACTION_ROLL  = 4
} CPAction;

typedef enum {
    CP_MOD_NONE    = 0,
    CP_MOD_OPTION  = 1,
    CP_MOD_CONTROL = 2,
    CP_MOD_COMMAND = 3
} CPModifier;

typedef enum {
    CP_PRESET_PROCREATE = 0,
    CP_PRESET_BLENDER   = 1,
    CP_PRESET_CUSTOM    = 2
} CPPreset;

typedef struct {
    int32_t enabled;
    int32_t language;             /* 0 = en, 1 = fr */
    int32_t preset;               /* 0 = procreate, 1 = blender, 2 = custom */
    int32_t two_finger_action;    /* CPAction */
    int32_t shift_two_action;     /* CPAction */
    int32_t three_finger_action;  /* CPAction */
    int32_t one_finger_modifier;  /* CPModifier */
    int32_t pinch_action;         /* CPAction (NONE or ZOOM) */
    int32_t twist_action;         /* CPAction (NONE or ROLL) */
    int32_t force_click_action;   /* CPAction (NONE, PAN, ORBIT, ZOOM) */
    int32_t force_click_haptic;   /* 1 = haptic tick when entering Stage 2 */
    int32_t two_finger_tap_undo;
    int32_t three_finger_tap_redo;
    int32_t tap_hud;
    int32_t tap_window_ms;
    float   orbit_sensitivity;
    float   pan_sensitivity;
    float   zoom_sensitivity;
    int32_t turntable;
    int32_t momentum;
    int32_t invert_orbit_x;
    int32_t invert_orbit_y;
    int32_t invert_pan;
    int32_t invert_pinch;
} CPBridgeConfig;

typedef struct {
    float   orbit_dx;
    float   orbit_dy;
    float   pan_dx;
    float   pan_dy;
    float   zoom_delta;
    float   roll_delta;
    int32_t undo_count;
    int32_t redo_count;
    int32_t config_dirty;
    int32_t reset_requested;
    int32_t active_fingers;
    int32_t last_gesture;
    int32_t multitouch_available;
    int32_t enabled_toggled;
} CPFrameEvents;

typedef void (*CPTickCallback)(void);

int32_t cp_start(const CPBridgeConfig *initial_config, const char *strings_json);
void    cp_stop(void);
void    cp_set_tick_callback(CPTickCallback callback);
void    cp_set_config(const CPBridgeConfig *config);
void    cp_get_config(CPBridgeConfig *out_config);
void    cp_set_strings_json(const char *strings_json);
void    cp_set_pointer_in_viewport(int32_t in_viewport);
void    cp_drain_events(CPFrameEvents *out_events);
void    cp_show_settings(void);
void    cp_hide_settings(void);
int32_t cp_is_multitouch_available(void);

/* Standalone preview helper used for visual verification and screenshot capture */
int32_t cp_run_preview_window(
    const CPBridgeConfig *initial_config,
    const char *strings_json,
    const char *screenshot_output_path
);

#ifdef __cplusplus
}
#endif

#endif /* COATPAD_BRIDGE_H */
