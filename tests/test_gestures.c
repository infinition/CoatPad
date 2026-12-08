#include "../native/GestureState.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>

static CPFinger make_finger(int32_t id, float x, float y, float size, int32_t state) {
    CPFinger f;
    f.id = id;
    f.x = x;
    f.y = y;
    f.size = size;
    f.state = state;
    return f;
}

static void test_two_finger_undo_tap(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    /* Staggered touchdown (finger 1 lands 10ms before finger 2) */
    CPFinger f1[1] = { make_finger(1, 0.40f, 0.50f, 1.0f, 4) };
    cp_gesture_process_frame(&st, f1, 1, 1.000, true);

    CPFinger f2[2] = {
        make_finger(1, 0.402f, 0.501f, 1.0f, 4),
        make_finger(2, 0.550f, 0.500f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, f2, 2, 1.010, true);
    cp_gesture_process_frame(&st, f2, 2, 1.090, true);

    /* Lift both fingers */
    cp_gesture_process_frame(&st, NULL, 0, 1.120, true);

    assert(st.pending_undo == 1);
    assert(st.pending_redo == 0);
    assert(st.last_gesture == CP_GESTURE_UNDO);
}

static void test_three_finger_redo_tap(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger f3[3] = {
        make_finger(1, 0.30f, 0.50f, 1.0f, 4),
        make_finger(2, 0.50f, 0.52f, 1.0f, 4),
        make_finger(3, 0.70f, 0.49f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, f3, 3, 2.000, true);
    cp_gesture_process_frame(&st, f3, 3, 2.080, true);
    cp_gesture_process_frame(&st, NULL, 0, 2.130, true);

    assert(st.pending_undo == 0);
    assert(st.pending_redo == 1);
    assert(st.last_gesture == CP_GESTURE_REDO);
}

static void test_drag_cancels_tap(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger start[2] = {
        make_finger(1, 0.40f, 0.50f, 1.0f, 4),
        make_finger(2, 0.55f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, start, 2, 3.000, true);

    /* Slide more than tap_max_move (0.045) */
    CPFinger moved[2] = {
        make_finger(1, 0.48f, 0.50f, 1.0f, 4),
        make_finger(2, 0.63f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, moved, 2, 3.060, true);
    cp_gesture_process_frame(&st, NULL, 0, 3.100, true);

    assert(st.pending_undo == 0);
    assert(st.pending_redo == 0);
}

static void test_long_hold_cancels_tap(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger f2[2] = {
        make_finger(1, 0.40f, 0.50f, 1.0f, 4),
        make_finger(2, 0.55f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, f2, 2, 4.000, true);
    cp_gesture_process_frame(&st, f2, 2, 4.350, true);
    cp_gesture_process_frame(&st, NULL, 0, 4.380, true);

    assert(st.pending_undo == 0);
}

static void test_external_click_cancels_tap(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger f2[2] = {
        make_finger(1, 0.40f, 0.50f, 1.0f, 4),
        make_finger(2, 0.55f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, f2, 2, 5.000, true);
    cp_gesture_cancel_tap(&st);
    cp_gesture_process_frame(&st, NULL, 0, 5.080, true);

    assert(st.pending_undo == 0);
}

static void test_palm_rejected(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    /* One real finger + one giant palm contact */
    CPFinger f[2] = {
        make_finger(1, 0.40f, 0.50f, 1.0f, 4),
        make_finger(2, 0.80f, 0.20f, 4.0f, 4)
    };
    cp_gesture_process_frame(&st, f, 2, 6.000, true);
    cp_gesture_process_frame(&st, NULL, 0, 6.080, true);

    assert(st.pending_undo == 0);
}

static void test_three_finger_drag_and_no_redo(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger a[3] = {
        make_finger(1, 0.30f, 0.50f, 1.0f, 4),
        make_finger(2, 0.50f, 0.50f, 1.0f, 4),
        make_finger(3, 0.70f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, a, 3, 7.000, true);

    CPFinger b[3] = {
        make_finger(1, 0.35f, 0.52f, 1.0f, 4),
        make_finger(2, 0.55f, 0.52f, 1.0f, 4),
        make_finger(3, 0.75f, 0.52f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, b, 3, 7.020, true);
    cp_gesture_process_frame(&st, NULL, 0, 7.060, true);

    assert(st.pending_redo == 0);
    assert(fabsf(st.three_finger_dx - (0.05f * 900.0f)) < 0.01f);
    assert(fabsf(st.three_finger_dy - (0.02f * 900.0f)) < 0.01f);
}

static void test_outside_viewport_ignored(void) {
    CPGestureState st;
    cp_gesture_init(&st);

    CPFinger f2[2] = {
        make_finger(1, 0.40f, 0.50f, 1.0f, 4),
        make_finger(2, 0.55f, 0.50f, 1.0f, 4)
    };
    cp_gesture_process_frame(&st, f2, 2, 8.000, false);
    cp_gesture_process_frame(&st, NULL, 0, 8.050, false);

    assert(st.pending_undo == 0);
}

int main(void) {
    test_two_finger_undo_tap();
    test_three_finger_redo_tap();
    test_drag_cancels_tap();
    test_long_hold_cancels_tap();
    test_external_click_cancels_tap();
    test_palm_rejected();
    test_three_finger_drag_and_no_redo();
    test_outside_viewport_ignored();
    printf("All GestureState C tests passed.\n");
    return 0;
}
