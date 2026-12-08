#import "CoatPadBridge.h"
#import "GestureState.h"

#import <Cocoa/Cocoa.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <math.h>
#import <pthread.h>

/* -------------------------------------------------------------------------- */
/* MultitouchSupport.framework dynamic symbols                                */
/* -------------------------------------------------------------------------- */

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint pos;
    MTPoint vel;
} MTVector;

typedef struct {
    int32_t  frame;
    double   timestamp;
    int32_t  identifier;
    int32_t  state;
    int32_t  fingerId;
    int32_t  handId;
    MTVector normalized;
    float    size;
    int32_t  zero1;
    float    angle;
    float    majorAxis;
    float    minorAxis;
    MTVector mm;
    int32_t  zero2[2];
    float    density;
} MTContact;

typedef void *MTDeviceRef;
typedef int (*MTContactCallbackFunction)(int device, MTContact *data, int nFingers, double timestamp, int frame);

typedef CFArrayRef (*MTDeviceCreateListFn)(void);
typedef void (*MTRegisterContactFrameCallbackFn)(MTDeviceRef, MTContactCallbackFunction);
typedef void (*MTUnregisterContactFrameCallbackFn)(MTDeviceRef, MTContactCallbackFunction);
typedef void (*MTDeviceStartFn)(MTDeviceRef, int);
typedef void (*MTDeviceStopFn)(MTDeviceRef);

/* -------------------------------------------------------------------------- */
/* Global Bridge State                                                        */
/* -------------------------------------------------------------------------- */

@class CoatPadSettingsController;
@class CoatPadMenuTarget;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static BOOL g_started = NO;
static BOOL g_pointer_in_viewport = YES;
static BOOL g_multitouch_available = NO;

static CPBridgeConfig g_config;
static CPGestureState g_gesture;

static float   g_orbit_dx = 0.0f;
static float   g_orbit_dy = 0.0f;
static float   g_pan_dx = 0.0f;
static float   g_pan_dy = 0.0f;
static float   g_zoom_delta = 0.0f;
static float   g_roll_delta = 0.0f;
static int32_t g_config_dirty = 0;
static int32_t g_reset_requested = 0;
static int32_t g_enabled_toggled = 0;
static int32_t g_last_gesture = CP_GESTURE_NONE;

static id g_event_monitor = nil;
static NSMutableDictionary<NSString *, NSString *> *g_strings = nil;
static CoatPadSettingsController *g_settings_ctrl = nil;
static CoatPadMenuTarget *g_menu_target = nil;
static NSMenuItem *g_menubar_item = nil;
static NSStatusItem *g_status_item = nil;
static CPTickCallback g_tick_cb = NULL;
static NSTimer *g_tick_timer = nil;
static BOOL g_in_tick = NO;
static int32_t g_idle_ticks = 0;
static BOOL g_force_dragging = NO;

static void *g_mt_handle = NULL;
static CFArrayRef g_mt_devices = NULL;
static MTRegisterContactFrameCallbackFn g_mt_register = NULL;
static MTUnregisterContactFrameCallbackFn g_mt_unregister = NULL;
static MTDeviceStartFn g_mt_start = NULL;
static MTDeviceStopFn g_mt_stop = NULL;

/* -------------------------------------------------------------------------- */
/* Helpers                                                                    */
/* -------------------------------------------------------------------------- */

static NSString *cp_str(NSString *key) {
    NSString *val = g_strings[key];
    return val != nil ? val : key;
}

static void cp_load_strings_locked(const char *strings_json) {
    if (strings_json == NULL || strings_json[0] == '\0') {
        return;
    }
    NSData *data = [NSData dataWithBytes:strings_json length:strlen(strings_json)];
    if (!data) {
        return;
    }
    NSError *err = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if ([parsed isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary<NSString *, NSString *> *dict = [NSMutableDictionary dictionary];
        [(NSDictionary *)parsed enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
            (void)stop;
            if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]]) {
                dict[(NSString *)k] = (NSString *)v;
            }
        }];
        g_strings = dict;
    }
}

static void cp_sync_gesture_config_locked(void) {
    g_gesture.config.undo_tap_enabled = (g_config.two_finger_tap_undo != 0);
    g_gesture.config.redo_tap_enabled = (g_config.three_finger_tap_redo != 0);
    g_gesture.config.three_finger_drag_enabled = (g_config.three_finger_action != CP_ACTION_NONE);
    double window_sec = (double)g_config.tap_window_ms / 1000.0;
    if (window_sec < 0.12) window_sec = 0.12;
    if (window_sec > 0.50) window_sec = 0.50;
    g_gesture.config.tap_max_duration_sec = window_sec;
}

static void cp_apply_preset_locked(int32_t preset) {
    g_config.preset = preset;
    if (preset == CP_PRESET_PROCREATE) {
        g_config.two_finger_action = CP_ACTION_PAN;
        g_config.shift_two_action = CP_ACTION_ORBIT;
        g_config.three_finger_action = CP_ACTION_ORBIT;
        g_config.one_finger_modifier = CP_MOD_OPTION;
        g_config.pinch_action = CP_ACTION_ZOOM;
        g_config.twist_action = CP_ACTION_NONE;
        g_config.force_click_action = CP_ACTION_PAN;
        g_config.force_click_haptic = 1;
        g_config.two_finger_tap_undo = 1;
        g_config.three_finger_tap_redo = 1;
    } else if (preset == CP_PRESET_BLENDER) {
        g_config.two_finger_action = CP_ACTION_ORBIT;
        g_config.shift_two_action = CP_ACTION_PAN;
        g_config.three_finger_action = CP_ACTION_PAN;
        g_config.one_finger_modifier = CP_MOD_NONE;
        g_config.pinch_action = CP_ACTION_ZOOM;
        g_config.twist_action = CP_ACTION_NONE;
        g_config.force_click_action = CP_ACTION_PAN;
        g_config.force_click_haptic = 1;
        g_config.two_finger_tap_undo = 1;
        g_config.three_finger_tap_redo = 1;
    }
    cp_sync_gesture_config_locked();
}

static void cp_route_2d_delta_locked(int32_t action, float dx, float dy) {
    if (action == CP_ACTION_PAN) {
        g_pan_dx += dx;
        g_pan_dy += dy;
        g_last_gesture = CP_GESTURE_PAN;
    } else if (action == CP_ACTION_ORBIT) {
        g_orbit_dx += dx;
        g_orbit_dy += dy;
        g_last_gesture = CP_GESTURE_ORBIT;
    } else if (action == CP_ACTION_ZOOM) {
        g_zoom_delta += dy * 0.005f;
        g_last_gesture = CP_GESTURE_ZOOM;
    }
}

static BOOL cp_is_modifier_active(NSEventModifierFlags flags, int32_t mod) {
    switch (mod) {
        case CP_MOD_OPTION:
            return (flags & NSEventModifierFlagOption) != 0;
        case CP_MOD_CONTROL:
            return (flags & NSEventModifierFlagControl) != 0;
        case CP_MOD_COMMAND:
            return (flags & NSEventModifierFlagCommand) != 0;
        default:
            return NO;
    }
}

/* -------------------------------------------------------------------------- */
/* MultitouchSupport Callback (High-Frequency Hardware Thread)                */
/* -------------------------------------------------------------------------- */

static int cp_mt_callback(int device, MTContact *data, int nFingers, double timestamp, int frame) {
    (void)device;
    (void)frame;

    CPFinger fingers[CP_MAX_FINGERS];
    int32_t count = nFingers < CP_MAX_FINGERS ? nFingers : CP_MAX_FINGERS;
    for (int32_t i = 0; i < count; i++) {
        fingers[i].id = data[i].identifier;
        fingers[i].x = data[i].normalized.pos.x;
        fingers[i].y = data[i].normalized.pos.y;
        fingers[i].size = data[i].size;
        fingers[i].state = data[i].state;
    }

    pthread_mutex_lock(&g_lock);
    BOOL allow = g_started && (g_config.enabled != 0) && g_pointer_in_viewport;
    float prev_dx = g_gesture.three_finger_dx;
    float prev_dy = g_gesture.three_finger_dy;
    int32_t prev_undo = g_gesture.pending_undo;
    int32_t prev_redo = g_gesture.pending_redo;

    cp_gesture_process_frame(&g_gesture, fingers, count, timestamp, allow);

    float d3x = g_gesture.three_finger_dx - prev_dx;
    float d3y = g_gesture.three_finger_dy - prev_dy;
    g_gesture.three_finger_dx = 0.0f;
    g_gesture.three_finger_dy = 0.0f;

    if ((d3x != 0.0f || d3y != 0.0f) && g_config.three_finger_action != CP_ACTION_NONE) {
        /* Trackpad Y is bottom-up; invert to match top-down screen delta convention */
        cp_route_2d_delta_locked(g_config.three_finger_action, d3x, -d3y);
    }

    if (g_gesture.pending_undo > prev_undo) {
        g_last_gesture = CP_GESTURE_UNDO;
    } else if (g_gesture.pending_redo > prev_redo) {
        g_last_gesture = CP_GESTURE_REDO;
    }
    pthread_mutex_unlock(&g_lock);

    return 0;
}

static void cp_start_multitouch(void) {
    g_multitouch_available = NO;
    g_mt_handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (!g_mt_handle) {
        return;
    }

    MTDeviceCreateListFn createList = (MTDeviceCreateListFn)dlsym(g_mt_handle, "MTDeviceCreateList");
    g_mt_register = (MTRegisterContactFrameCallbackFn)dlsym(g_mt_handle, "MTRegisterContactFrameCallback");
    g_mt_unregister = (MTUnregisterContactFrameCallbackFn)dlsym(g_mt_handle, "MTUnregisterContactFrameCallback");
    g_mt_start = (MTDeviceStartFn)dlsym(g_mt_handle, "MTDeviceStart");
    g_mt_stop = (MTDeviceStopFn)dlsym(g_mt_handle, "MTDeviceStop");

    if (!createList || !g_mt_register || !g_mt_start) {
        dlclose(g_mt_handle);
        g_mt_handle = NULL;
        return;
    }

    g_mt_devices = createList();
    if (!g_mt_devices) {
        return;
    }

    CFIndex count = CFArrayGetCount(g_mt_devices);
    for (CFIndex i = 0; i < count; i++) {
        MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_mt_devices, i);
        if (dev) {
            g_mt_register(dev, cp_mt_callback);
            g_mt_start(dev, 0);
            g_multitouch_available = YES;
        }
    }
}

static void cp_stop_multitouch(void) {
    if (g_mt_devices) {
        CFIndex count = CFArrayGetCount(g_mt_devices);
        for (CFIndex i = 0; i < count; i++) {
            MTDeviceRef dev = (MTDeviceRef)CFArrayGetValueAtIndex(g_mt_devices, i);
            if (dev) {
                if (g_mt_unregister) g_mt_unregister(dev, cp_mt_callback);
                if (g_mt_stop) g_mt_stop(dev);
            }
        }
        CFRelease(g_mt_devices);
        g_mt_devices = NULL;
    }
    if (g_mt_handle) {
        dlclose(g_mt_handle);
        g_mt_handle = NULL;
    }
    g_multitouch_available = NO;
}

/* -------------------------------------------------------------------------- */
/* Native macOS Settings Panel (Responsive AppKit Window)                     */
/* -------------------------------------------------------------------------- */

static NSString *cp_gesture_name(int32_t kind) {
    switch (kind) {
        case CP_GESTURE_PAN:   return cp_str(@"gesture.pan");
        case CP_GESTURE_ORBIT: return cp_str(@"gesture.orbit");
        case CP_GESTURE_ZOOM:  return cp_str(@"gesture.zoom");
        case CP_GESTURE_ROLL:  return cp_str(@"gesture.roll");
        case CP_GESTURE_UNDO:  return cp_str(@"gesture.undo");
        case CP_GESTURE_REDO:  return cp_str(@"gesture.redo");
        default:               return cp_str(@"gesture.none");
    }
}

@interface CoatPadSettingsController : NSObject <NSWindowDelegate>
@property (strong) NSWindow *window;
@property (strong) NSTimer *statusTimer;

@property (strong) NSTextField *titleLabel;
@property (strong) NSTextField *subtitleLabel;

@property (strong) NSBox *generalBox;
@property (strong) NSBox *navigationBox;
@property (strong) NSBox *tapsBox;
@property (strong) NSBox *tuningBox;

@property (strong) NSButton *enabledCheck;
@property (strong) NSTextField *languageLabel;
@property (strong) NSPopUpButton *languagePopup;
@property (strong) NSTextField *presetLabel;
@property (strong) NSPopUpButton *presetPopup;

@property (strong) NSTextField *twoFingerLabel;
@property (strong) NSPopUpButton *twoFingerPopup;
@property (strong) NSTextField *shiftTwoLabel;
@property (strong) NSPopUpButton *shiftTwoPopup;
@property (strong) NSTextField *threeFingerLabel;
@property (strong) NSPopUpButton *threeFingerPopup;
@property (strong) NSTextField *oneFingerLabel;
@property (strong) NSPopUpButton *oneFingerPopup;
@property (strong) NSTextField *pinchLabel;
@property (strong) NSPopUpButton *pinchPopup;
@property (strong) NSTextField *twistLabel;
@property (strong) NSPopUpButton *twistPopup;
@property (strong) NSTextField *forceClickLabel;
@property (strong) NSPopUpButton *forceClickPopup;
@property (strong) NSButton *forceHapticCheck;

@property (strong) NSButton *undoTapCheck;
@property (strong) NSButton *redoTapCheck;
@property (strong) NSButton *tapHudCheck;
@property (strong) NSTextField *tapWindowLabel;
@property (strong) NSSlider *tapWindowSlider;
@property (strong) NSTextField *tapWindowValue;

@property (strong) NSTextField *orbitSensLabel;
@property (strong) NSSlider *orbitSensSlider;
@property (strong) NSTextField *orbitSensValue;
@property (strong) NSTextField *panSensLabel;
@property (strong) NSSlider *panSensSlider;
@property (strong) NSTextField *panSensValue;
@property (strong) NSTextField *zoomSensLabel;
@property (strong) NSSlider *zoomSensSlider;
@property (strong) NSTextField *zoomSensValue;

@property (strong) NSButton *turntableCheck;
@property (strong) NSButton *momentumCheck;
@property (strong) NSButton *invertOrbitXCheck;
@property (strong) NSButton *invertOrbitYCheck;
@property (strong) NSButton *invertPanCheck;
@property (strong) NSButton *invertPinchCheck;

@property (strong) NSTextField *statusField;
@property (strong) NSButton *resetButton;
@property (strong) NSButton *closeButton;

- (void)showWindow;
- (void)hideWindow;
- (void)refreshLocalization;
- (void)syncFromConfig;
@end

@interface CoatPadFlippedView : NSView
@end
@implementation CoatPadFlippedView
- (BOOL)isFlipped { return YES; }
@end

static NSBox *cp_make_card(NSString *title, NSArray<NSView *> *rows) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.boxType = NSBoxPrimary;
    box.titlePosition = NSAtTop;
    box.title = title;
    box.titleFont = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    box.contentViewMargins = NSMakeSize(0, 0);

    NSStackView *inner = [NSStackView stackViewWithViews:rows];
    inner.orientation = NSUserInterfaceLayoutOrientationVertical;
    inner.alignment = NSLayoutAttributeLeading;
    inner.spacing = 8;
    inner.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *cv = box.contentView;
    [cv addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:cv.topAnchor constant:10],
        [inner.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-10],
        [inner.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:12],
        [inner.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-12],
    ]];

    for (NSView *row in rows) {
        if ([row isKindOfClass:[NSStackView class]]) {
            [row.leadingAnchor constraintEqualToAnchor:inner.leadingAnchor].active = YES;
            [row.trailingAnchor constraintEqualToAnchor:inner.trailingAnchor].active = YES;
        }
    }
    return box;
}

static NSTextField *cp_make_label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *tf = [NSTextField labelWithString:text];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.font = [NSFont systemFontOfSize:size weight:weight];
    tf.textColor = color ? color : [NSColor labelColor];
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

static NSStackView *cp_make_row(NSView *left, NSView *right) {
    NSStackView *row = [NSStackView stackViewWithViews:@[left, right]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 12;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [left setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [right setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [right setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return row;
}

static NSStackView *cp_make_slider_row(NSTextField *label, NSSlider *slider, NSTextField *valLabel) {
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    [slider setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *row = [NSStackView stackViewWithViews:@[label, slider, valLabel]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 10;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [label.widthAnchor constraintEqualToConstant:170].active = YES;
    [valLabel.widthAnchor constraintEqualToConstant:58].active = YES;
    valLabel.alignment = NSTextAlignmentRight;
    return row;
}

@implementation CoatPadSettingsController

- (instancetype)init {
    self = [super init];
    if (self) {
        [self buildWindow];
    }
    return self;
}

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 560, 690);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable;
    self.window = [[NSWindow alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
    self.window.title = cp_str(@"app.title");
    self.window.minSize = NSMakeSize(460, 520);
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    self.window.level = NSFloatingWindowLevel;
    self.window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace;
    [self.window center];

    NSView *root = self.window.contentView;

    /* Header */
    self.titleLabel = cp_make_label(cp_str(@"app.title"), 20, NSFontWeightBold, [NSColor labelColor]);
    self.subtitleLabel = cp_make_label(cp_str(@"app.subtitle"), 12, NSFontWeightRegular, [NSColor secondaryLabelColor]);

    NSStackView *header = [NSStackView stackViewWithViews:@[self.titleLabel, self.subtitleLabel]];
    header.orientation = NSUserInterfaceLayoutOrientationVertical;
    header.alignment = NSLayoutAttributeLeading;
    header.spacing = 2;
    header.translatesAutoresizingMaskIntoConstraints = NO;

    /* Scrollable content stack */
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;

    NSStackView *mainStack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    mainStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    mainStack.alignment = NSLayoutAttributeLeading;
    mainStack.spacing = 12;
    mainStack.translatesAutoresizingMaskIntoConstraints = NO;
    mainStack.edgeInsets = NSEdgeInsetsMake(4, 16, 12, 16);

    /* Card 1: General */
    self.enabledCheck = [NSButton checkboxWithTitle:cp_str(@"label.enabled") target:self action:@selector(onControlChanged:)];
    self.languageLabel = cp_make_label(cp_str(@"label.language"), 13, NSFontWeightRegular, nil);
    self.languagePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.languagePopup.target = self;
    self.languagePopup.action = @selector(onLanguageChanged:);

    self.presetLabel = cp_make_label(cp_str(@"label.preset"), 13, NSFontWeightRegular, nil);
    self.presetPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.presetPopup.target = self;
    self.presetPopup.action = @selector(onPresetChanged:);

    [self.languageLabel.widthAnchor constraintEqualToConstant:195].active = YES;
    [self.presetLabel.widthAnchor constraintEqualToConstant:195].active = YES;

    self.generalBox = cp_make_card(cp_str(@"section.general"), @[
        self.enabledCheck,
        cp_make_row(self.languageLabel, self.languagePopup),
        cp_make_row(self.presetLabel, self.presetPopup)
    ]);

    /* Card 2: Navigation Gestures */
    self.twoFingerLabel = cp_make_label(cp_str(@"label.two_finger_drag"), 13, NSFontWeightRegular, nil);
    self.twoFingerPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.twoFingerPopup.target = self;
    self.twoFingerPopup.action = @selector(onGestureMappingChanged:);

    self.shiftTwoLabel = cp_make_label(cp_str(@"label.shift_two_finger_drag"), 13, NSFontWeightRegular, nil);
    self.shiftTwoPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.shiftTwoPopup.target = self;
    self.shiftTwoPopup.action = @selector(onGestureMappingChanged:);

    self.threeFingerLabel = cp_make_label(cp_str(@"label.three_finger_drag"), 13, NSFontWeightRegular, nil);
    self.threeFingerPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.threeFingerPopup.target = self;
    self.threeFingerPopup.action = @selector(onGestureMappingChanged:);

    self.oneFingerLabel = cp_make_label(cp_str(@"label.one_finger_modifier"), 13, NSFontWeightRegular, nil);
    self.oneFingerPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.oneFingerPopup.target = self;
    self.oneFingerPopup.action = @selector(onGestureMappingChanged:);

    self.pinchLabel = cp_make_label(cp_str(@"label.pinch"), 13, NSFontWeightRegular, nil);
    self.pinchPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.pinchPopup.target = self;
    self.pinchPopup.action = @selector(onGestureMappingChanged:);

    self.twistLabel = cp_make_label(cp_str(@"label.twist"), 13, NSFontWeightRegular, nil);
    self.twistPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.twistPopup.target = self;
    self.twistPopup.action = @selector(onGestureMappingChanged:);

    self.forceClickLabel = cp_make_label(cp_str(@"label.force_click"), 13, NSFontWeightRegular, nil);
    self.forceClickPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.forceClickPopup.target = self;
    self.forceClickPopup.action = @selector(onGestureMappingChanged:);

    self.forceHapticCheck = [NSButton checkboxWithTitle:cp_str(@"label.force_haptic") target:self action:@selector(onControlChanged:)];

    for (NSTextField *lbl in @[self.twoFingerLabel, self.shiftTwoLabel, self.threeFingerLabel, self.oneFingerLabel, self.pinchLabel, self.twistLabel, self.forceClickLabel]) {
        [lbl.widthAnchor constraintEqualToConstant:195].active = YES;
    }

    self.navigationBox = cp_make_card(cp_str(@"section.navigation"), @[
        cp_make_row(self.twoFingerLabel, self.twoFingerPopup),
        cp_make_row(self.shiftTwoLabel, self.shiftTwoPopup),
        cp_make_row(self.threeFingerLabel, self.threeFingerPopup),
        cp_make_row(self.oneFingerLabel, self.oneFingerPopup),
        cp_make_row(self.pinchLabel, self.pinchPopup),
        cp_make_row(self.twistLabel, self.twistPopup),
        cp_make_row(self.forceClickLabel, self.forceClickPopup),
        self.forceHapticCheck
    ]);

    /* Card 3: Procreate Tap Shortcuts */
    self.undoTapCheck = [NSButton checkboxWithTitle:cp_str(@"label.two_finger_tap_undo") target:self action:@selector(onControlChanged:)];
    self.redoTapCheck = [NSButton checkboxWithTitle:cp_str(@"label.three_finger_tap_redo") target:self action:@selector(onControlChanged:)];
    self.tapHudCheck = [NSButton checkboxWithTitle:cp_str(@"label.tap_hud") target:self action:@selector(onControlChanged:)];
    self.tapWindowLabel = cp_make_label(cp_str(@"label.tap_window_ms"), 13, NSFontWeightRegular, nil);
    self.tapWindowSlider = [NSSlider sliderWithValue:280 minValue:150 maxValue:420 target:self action:@selector(onControlChanged:)];
    self.tapWindowValue = cp_make_label(@"280 ms", 12, NSFontWeightMedium, [NSColor secondaryLabelColor]);

    self.tapsBox = cp_make_card(cp_str(@"section.taps"), @[
        self.undoTapCheck,
        self.redoTapCheck,
        self.tapHudCheck,
        cp_make_slider_row(self.tapWindowLabel, self.tapWindowSlider, self.tapWindowValue)
    ]);

    /* Card 4: Sensitivity & Camera */
    self.orbitSensLabel = cp_make_label(cp_str(@"label.orbit_sensitivity"), 13, NSFontWeightRegular, nil);
    self.orbitSensSlider = [NSSlider sliderWithValue:1.0 minValue:0.2 maxValue:3.0 target:self action:@selector(onControlChanged:)];
    self.orbitSensValue = cp_make_label(@"1.0x", 12, NSFontWeightMedium, [NSColor secondaryLabelColor]);

    self.panSensLabel = cp_make_label(cp_str(@"label.pan_sensitivity"), 13, NSFontWeightRegular, nil);
    self.panSensSlider = [NSSlider sliderWithValue:1.0 minValue:0.2 maxValue:3.0 target:self action:@selector(onControlChanged:)];
    self.panSensValue = cp_make_label(@"1.0x", 12, NSFontWeightMedium, [NSColor secondaryLabelColor]);

    self.zoomSensLabel = cp_make_label(cp_str(@"label.zoom_sensitivity"), 13, NSFontWeightRegular, nil);
    self.zoomSensSlider = [NSSlider sliderWithValue:1.0 minValue:0.2 maxValue:3.0 target:self action:@selector(onControlChanged:)];
    self.zoomSensValue = cp_make_label(@"1.0x", 12, NSFontWeightMedium, [NSColor secondaryLabelColor]);

    self.turntableCheck = [NSButton checkboxWithTitle:cp_str(@"label.turntable") target:self action:@selector(onControlChanged:)];
    self.momentumCheck = [NSButton checkboxWithTitle:cp_str(@"label.momentum") target:self action:@selector(onControlChanged:)];
    self.invertOrbitXCheck = [NSButton checkboxWithTitle:cp_str(@"label.invert_orbit_x") target:self action:@selector(onControlChanged:)];
    self.invertOrbitYCheck = [NSButton checkboxWithTitle:cp_str(@"label.invert_orbit_y") target:self action:@selector(onControlChanged:)];
    self.invertPanCheck = [NSButton checkboxWithTitle:cp_str(@"label.invert_pan") target:self action:@selector(onControlChanged:)];
    self.invertPinchCheck = [NSButton checkboxWithTitle:cp_str(@"label.invert_pinch") target:self action:@selector(onControlChanged:)];

    NSStackView *invRow1 = [NSStackView stackViewWithViews:@[self.invertOrbitXCheck, self.invertOrbitYCheck]];
    invRow1.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    invRow1.distribution = NSStackViewDistributionFillEqually;
    invRow1.spacing = 12;
    NSStackView *invRow2 = [NSStackView stackViewWithViews:@[self.invertPanCheck, self.invertPinchCheck]];
    invRow2.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    invRow2.distribution = NSStackViewDistributionFillEqually;
    invRow2.spacing = 12;

    self.tuningBox = cp_make_card(cp_str(@"section.tuning"), @[
        cp_make_slider_row(self.orbitSensLabel, self.orbitSensSlider, self.orbitSensValue),
        cp_make_slider_row(self.panSensLabel, self.panSensSlider, self.panSensValue),
        cp_make_slider_row(self.zoomSensLabel, self.zoomSensSlider, self.zoomSensValue),
        self.turntableCheck,
        self.momentumCheck,
        invRow1,
        invRow2
    ]);

    [mainStack addArrangedSubview:self.generalBox];
    [mainStack addArrangedSubview:self.navigationBox];
    [mainStack addArrangedSubview:self.tapsBox];
    [mainStack addArrangedSubview:self.tuningBox];

    for (NSBox *box in @[self.generalBox, self.navigationBox, self.tapsBox, self.tuningBox]) {
        [box.leadingAnchor constraintEqualToAnchor:mainStack.leadingAnchor constant:16].active = YES;
        [box.trailingAnchor constraintEqualToAnchor:mainStack.trailingAnchor constant:-16].active = YES;
    }

    CoatPadFlippedView *docView = [[CoatPadFlippedView alloc] initWithFrame:NSZeroRect];
    docView.translatesAutoresizingMaskIntoConstraints = NO;
    [docView addSubview:mainStack];
    [NSLayoutConstraint activateConstraints:@[
        [mainStack.topAnchor constraintEqualToAnchor:docView.topAnchor],
        [mainStack.leadingAnchor constraintEqualToAnchor:docView.leadingAnchor],
        [mainStack.trailingAnchor constraintEqualToAnchor:docView.trailingAnchor],
        [mainStack.bottomAnchor constraintEqualToAnchor:docView.bottomAnchor],
    ]];
    scroll.documentView = docView;
    [docView.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor].active = YES;

    /* Footer: Live Status + Buttons */
    self.statusField = cp_make_label(cp_str(@"status.idle"), 11, NSFontWeightMedium, [NSColor secondaryLabelColor]);
    self.resetButton = [NSButton buttonWithTitle:cp_str(@"button.reset") target:self action:@selector(onResetClicked:)];
    self.closeButton = [NSButton buttonWithTitle:cp_str(@"button.close") target:self action:@selector(onCloseClicked:)];
    self.closeButton.keyEquivalent = @"\r";

    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *btnRow = [NSStackView stackViewWithViews:@[self.resetButton, spacer, self.closeButton]];
    btnRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    btnRow.alignment = NSLayoutAttributeCenterY;
    btnRow.translatesAutoresizingMaskIntoConstraints = NO;

    NSBox *sep = [[NSBox alloc] initWithFrame:NSZeroRect];
    sep.boxType = NSBoxSeparator;
    sep.translatesAutoresizingMaskIntoConstraints = NO;

    [root addSubview:header];
    [root addSubview:scroll];
    [root addSubview:sep];
    [root addSubview:self.statusField];
    [root addSubview:btnRow];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor constant:14],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:18],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-18],

        [scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:10],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:sep.topAnchor constant:-6],

        [sep.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [sep.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [sep.bottomAnchor constraintEqualToAnchor:self.statusField.topAnchor constant:-8],

        [self.statusField.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:18],
        [self.statusField.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-18],
        [self.statusField.bottomAnchor constraintEqualToAnchor:btnRow.topAnchor constant:-8],

        [btnRow.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [btnRow.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [btnRow.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-14],
    ]];

    [self refreshLocalization];
    [self syncFromConfig];
}

- (void)populatePopup:(NSPopUpButton *)popup items:(NSArray<NSArray *> *)items {
    [popup removeAllItems];
    for (NSArray *pair in items) {
        NSString *title = pair[0];
        NSInteger tag = [pair[1] integerValue];
        [popup addItemWithTitle:title];
        popup.lastItem.tag = tag;
    }
}

- (void)refreshLocalization {
    self.window.title = cp_str(@"app.title");
    self.titleLabel.stringValue = cp_str(@"app.title");
    self.subtitleLabel.stringValue = cp_str(@"app.subtitle");

    self.generalBox.title = cp_str(@"section.general");
    self.navigationBox.title = cp_str(@"section.navigation");
    self.tapsBox.title = cp_str(@"section.taps");
    self.tuningBox.title = cp_str(@"section.tuning");

    self.enabledCheck.title = cp_str(@"label.enabled");
    self.languageLabel.stringValue = cp_str(@"label.language");
    self.presetLabel.stringValue = cp_str(@"label.preset");

    [self populatePopup:self.languagePopup items:@[
        @[cp_str(@"lang.en"), @(0)],
        @[cp_str(@"lang.fr"), @(1)]
    ]];
    [self populatePopup:self.presetPopup items:@[
        @[cp_str(@"preset.procreate"), @(CP_PRESET_PROCREATE)],
        @[cp_str(@"preset.blender"), @(CP_PRESET_BLENDER)],
        @[cp_str(@"preset.custom"), @(CP_PRESET_CUSTOM)]
    ]];

    NSArray *panOrbitItems = @[
        @[cp_str(@"action.none"), @(CP_ACTION_NONE)],
        @[cp_str(@"action.pan"), @(CP_ACTION_PAN)],
        @[cp_str(@"action.orbit"), @(CP_ACTION_ORBIT)]
    ];
    NSArray *shiftTwoItems = @[
        @[cp_str(@"action.none"), @(CP_ACTION_NONE)],
        @[cp_str(@"action.orbit"), @(CP_ACTION_ORBIT)],
        @[cp_str(@"action.pan"), @(CP_ACTION_PAN)],
        @[cp_str(@"action.zoom"), @(CP_ACTION_ZOOM)]
    ];
    NSArray *modItems = @[
        @[cp_str(@"mod.none"), @(CP_MOD_NONE)],
        @[cp_str(@"mod.option"), @(CP_MOD_OPTION)],
        @[cp_str(@"mod.control"), @(CP_MOD_CONTROL)],
        @[cp_str(@"mod.command"), @(CP_MOD_COMMAND)]
    ];
    NSArray *pinchItems = @[
        @[cp_str(@"action.none"), @(CP_ACTION_NONE)],
        @[cp_str(@"action.zoom"), @(CP_ACTION_ZOOM)]
    ];
    NSArray *twistItems = @[
        @[cp_str(@"action.none"), @(CP_ACTION_NONE)],
        @[cp_str(@"action.roll"), @(CP_ACTION_ROLL)]
    ];

    self.twoFingerLabel.stringValue = cp_str(@"label.two_finger_drag");
    [self populatePopup:self.twoFingerPopup items:panOrbitItems];

    self.shiftTwoLabel.stringValue = cp_str(@"label.shift_two_finger_drag");
    [self populatePopup:self.shiftTwoPopup items:shiftTwoItems];

    self.threeFingerLabel.stringValue = cp_str(@"label.three_finger_drag");
    [self populatePopup:self.threeFingerPopup items:panOrbitItems];

    self.oneFingerLabel.stringValue = cp_str(@"label.one_finger_modifier");
    [self populatePopup:self.oneFingerPopup items:modItems];

    self.pinchLabel.stringValue = cp_str(@"label.pinch");
    [self populatePopup:self.pinchPopup items:pinchItems];

    self.twistLabel.stringValue = cp_str(@"label.twist");
    [self populatePopup:self.twistPopup items:twistItems];

    self.forceClickLabel.stringValue = cp_str(@"label.force_click");
    [self populatePopup:self.forceClickPopup items:shiftTwoItems];
    self.forceHapticCheck.title = cp_str(@"label.force_haptic");

    self.undoTapCheck.title = cp_str(@"label.two_finger_tap_undo");
    self.redoTapCheck.title = cp_str(@"label.three_finger_tap_redo");
    self.tapHudCheck.title = cp_str(@"label.tap_hud");
    self.tapWindowLabel.stringValue = cp_str(@"label.tap_window_ms");

    self.orbitSensLabel.stringValue = cp_str(@"label.orbit_sensitivity");
    self.panSensLabel.stringValue = cp_str(@"label.pan_sensitivity");
    self.zoomSensLabel.stringValue = cp_str(@"label.zoom_sensitivity");
    self.turntableCheck.title = cp_str(@"label.turntable");
    self.momentumCheck.title = cp_str(@"label.momentum");
    self.invertOrbitXCheck.title = cp_str(@"label.invert_orbit_x");
    self.invertOrbitYCheck.title = cp_str(@"label.invert_orbit_y");
    self.invertPanCheck.title = cp_str(@"label.invert_pan");
    self.invertPinchCheck.title = cp_str(@"label.invert_pinch");

    self.resetButton.title = cp_str(@"button.reset");
    self.closeButton.title = cp_str(@"button.close");

    [self syncFromConfig];
    [self updateStatusLabel];
}

- (void)syncFromConfig {
    pthread_mutex_lock(&g_lock);
    CPBridgeConfig cfg = g_config;
    pthread_mutex_unlock(&g_lock);

    self.enabledCheck.state = cfg.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    [self.languagePopup selectItemWithTag:cfg.language];
    [self.presetPopup selectItemWithTag:cfg.preset];
    [self.twoFingerPopup selectItemWithTag:cfg.two_finger_action];
    [self.shiftTwoPopup selectItemWithTag:cfg.shift_two_action];
    [self.threeFingerPopup selectItemWithTag:cfg.three_finger_action];
    [self.oneFingerPopup selectItemWithTag:cfg.one_finger_modifier];
    [self.pinchPopup selectItemWithTag:cfg.pinch_action];
    [self.twistPopup selectItemWithTag:cfg.twist_action];
    [self.forceClickPopup selectItemWithTag:cfg.force_click_action];
    self.forceHapticCheck.state = cfg.force_click_haptic ? NSControlStateValueOn : NSControlStateValueOff;

    self.undoTapCheck.state = cfg.two_finger_tap_undo ? NSControlStateValueOn : NSControlStateValueOff;
    self.redoTapCheck.state = cfg.three_finger_tap_redo ? NSControlStateValueOn : NSControlStateValueOff;
    self.tapHudCheck.state = cfg.tap_hud ? NSControlStateValueOn : NSControlStateValueOff;
    self.tapWindowSlider.intValue = cfg.tap_window_ms;

    self.orbitSensSlider.floatValue = cfg.orbit_sensitivity;
    self.panSensSlider.floatValue = cfg.pan_sensitivity;
    self.zoomSensSlider.floatValue = cfg.zoom_sensitivity;

    self.turntableCheck.state = cfg.turntable ? NSControlStateValueOn : NSControlStateValueOff;
    self.momentumCheck.state = cfg.momentum ? NSControlStateValueOn : NSControlStateValueOff;
    self.invertOrbitXCheck.state = cfg.invert_orbit_x ? NSControlStateValueOn : NSControlStateValueOff;
    self.invertOrbitYCheck.state = cfg.invert_orbit_y ? NSControlStateValueOn : NSControlStateValueOff;
    self.invertPanCheck.state = cfg.invert_pan ? NSControlStateValueOn : NSControlStateValueOff;
    self.invertPinchCheck.state = cfg.invert_pinch ? NSControlStateValueOn : NSControlStateValueOff;

    [self refreshValueLabels];
}

- (void)refreshValueLabels {
    NSString *msFmt = cp_str(@"unit.ms");
    self.tapWindowValue.stringValue = [msFmt stringByReplacingOccurrencesOfString:@"{value}" withString:[NSString stringWithFormat:@"%d", self.tapWindowSlider.intValue]];

    NSString *multFmt = cp_str(@"unit.mult");
    self.orbitSensValue.stringValue = [multFmt stringByReplacingOccurrencesOfString:@"{value}" withString:[NSString stringWithFormat:@"%.2f", self.orbitSensSlider.floatValue]];
    self.panSensValue.stringValue = [multFmt stringByReplacingOccurrencesOfString:@"{value}" withString:[NSString stringWithFormat:@"%.2f", self.panSensSlider.floatValue]];
    self.zoomSensValue.stringValue = [multFmt stringByReplacingOccurrencesOfString:@"{value}" withString:[NSString stringWithFormat:@"%.2f", self.zoomSensSlider.floatValue]];
}

- (void)pushControlsToConfigWithCustomPreset:(BOOL)markCustom {
    pthread_mutex_lock(&g_lock);
    int32_t old_enabled = g_config.enabled;
    g_config.enabled = (self.enabledCheck.state == NSControlStateValueOn) ? 1 : 0;
    if (g_config.enabled != old_enabled) {
        g_enabled_toggled = g_config.enabled ? 1 : -1;
    }
    g_config.language = (int32_t)self.languagePopup.selectedTag;
    if (markCustom) {
        g_config.preset = CP_PRESET_CUSTOM;
    } else {
        g_config.preset = (int32_t)self.presetPopup.selectedTag;
    }
    g_config.two_finger_action = (int32_t)self.twoFingerPopup.selectedTag;
    g_config.shift_two_action = (int32_t)self.shiftTwoPopup.selectedTag;
    g_config.three_finger_action = (int32_t)self.threeFingerPopup.selectedTag;
    g_config.one_finger_modifier = (int32_t)self.oneFingerPopup.selectedTag;
    g_config.pinch_action = (int32_t)self.pinchPopup.selectedTag;
    g_config.twist_action = (int32_t)self.twistPopup.selectedTag;
    g_config.force_click_action = (int32_t)self.forceClickPopup.selectedTag;
    g_config.force_click_haptic = (self.forceHapticCheck.state == NSControlStateValueOn) ? 1 : 0;

    g_config.two_finger_tap_undo = (self.undoTapCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.three_finger_tap_redo = (self.redoTapCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.tap_hud = (self.tapHudCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.tap_window_ms = self.tapWindowSlider.intValue;

    g_config.orbit_sensitivity = self.orbitSensSlider.floatValue;
    g_config.pan_sensitivity = self.panSensSlider.floatValue;
    g_config.zoom_sensitivity = self.zoomSensSlider.floatValue;

    g_config.turntable = (self.turntableCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.momentum = (self.momentumCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.invert_orbit_x = (self.invertOrbitXCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.invert_orbit_y = (self.invertOrbitYCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.invert_pan = (self.invertPanCheck.state == NSControlStateValueOn) ? 1 : 0;
    g_config.invert_pinch = (self.invertPinchCheck.state == NSControlStateValueOn) ? 1 : 0;

    cp_sync_gesture_config_locked();
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);

    if (markCustom) {
        [self.presetPopup selectItemWithTag:CP_PRESET_CUSTOM];
    }
    [self refreshValueLabels];
}

- (void)onControlChanged:(id)sender {
    (void)sender;
    [self pushControlsToConfigWithCustomPreset:NO];
}

- (void)onGestureMappingChanged:(id)sender {
    (void)sender;
    [self pushControlsToConfigWithCustomPreset:YES];
}

- (void)onLanguageChanged:(id)sender {
    (void)sender;
    [self pushControlsToConfigWithCustomPreset:NO];
}

- (void)onPresetChanged:(id)sender {
    (void)sender;
    int32_t preset = (int32_t)self.presetPopup.selectedTag;
    pthread_mutex_lock(&g_lock);
    cp_apply_preset_locked(preset);
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);
    [self syncFromConfig];
}

- (void)onResetClicked:(id)sender {
    (void)sender;
    pthread_mutex_lock(&g_lock);
    g_reset_requested = 1;
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);
}

- (void)onCloseClicked:(id)sender {
    (void)sender;
    [self hideWindow];
}

- (void)updateStatusLabel {
    pthread_mutex_lock(&g_lock);
    int32_t fingers = g_gesture.current_fingers;
    int32_t last = g_last_gesture;
    BOOL mt = g_multitouch_available;
    pthread_mutex_unlock(&g_lock);

    NSString *gName = cp_gesture_name(last);
    NSString *tmpl = mt ? cp_str(@"status.multitouch_active") : cp_str(@"status.multitouch_fallback");
    NSString *txt = [[tmpl stringByReplacingOccurrencesOfString:@"{fingers}" withString:[NSString stringWithFormat:@"%d", fingers]]
                     stringByReplacingOccurrencesOfString:@"{gesture}" withString:gName];
    self.statusField.stringValue = txt;
}

- (void)showWindow {
    [self syncFromConfig];
    [self updateStatusLabel];
    [self.window makeKeyAndOrderFront:nil];
    if (!self.statusTimer) {
        self.statusTimer = [NSTimer scheduledTimerWithTimeInterval:0.12 target:self selector:@selector(updateStatusLabel) userInfo:nil repeats:YES];
    }
}

- (void)hideWindow {
    [self.statusTimer invalidate];
    self.statusTimer = nil;
    [self.window orderOut:nil];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [self.statusTimer invalidate];
    self.statusTimer = nil;
}

@end

/* -------------------------------------------------------------------------- */
/* macOS Menu Bar Integration                                                 */
/* -------------------------------------------------------------------------- */

@interface CoatPadMenuTarget : NSObject
- (void)openSettings:(id)sender;
- (void)toggleEnabled:(id)sender;
- (void)selectProcreate:(id)sender;
- (void)selectBlender:(id)sender;
- (void)onTickTimer:(NSTimer *)timer;
- (void)rebuildMenu;
@end

@implementation CoatPadMenuTarget

- (void)openSettings:(id)sender {
    (void)sender;
    cp_show_settings();
}

- (void)toggleEnabled:(id)sender {
    (void)sender;
    pthread_mutex_lock(&g_lock);
    g_config.enabled = g_config.enabled ? 0 : 1;
    g_enabled_toggled = g_config.enabled ? 1 : -1;
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);
    [self rebuildMenu];
    if (g_settings_ctrl) {
        [g_settings_ctrl syncFromConfig];
    }
}

- (void)selectProcreate:(id)sender {
    (void)sender;
    pthread_mutex_lock(&g_lock);
    cp_apply_preset_locked(CP_PRESET_PROCREATE);
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);
    [self rebuildMenu];
    if (g_settings_ctrl) {
        [g_settings_ctrl syncFromConfig];
    }
}

- (void)selectBlender:(id)sender {
    (void)sender;
    pthread_mutex_lock(&g_lock);
    cp_apply_preset_locked(CP_PRESET_BLENDER);
    g_config_dirty = 1;
    pthread_mutex_unlock(&g_lock);
    [self rebuildMenu];
    if (g_settings_ctrl) {
        [g_settings_ctrl syncFromConfig];
    }
}

- (void)onTickTimer:(NSTimer *)timer {
    (void)timer;
    if (g_in_tick || g_tick_cb == NULL || [NSApp modalWindow] != nil) {
        return;
    }

    pthread_mutex_lock(&g_lock);
    BOOL hasWork = g_started && (
        fabsf(g_orbit_dx) > 1e-5f ||
        fabsf(g_orbit_dy) > 1e-5f ||
        fabsf(g_pan_dx) > 1e-5f ||
        fabsf(g_pan_dy) > 1e-5f ||
        fabsf(g_zoom_delta) > 1e-5f ||
        fabsf(g_roll_delta) > 1e-5f ||
        g_gesture.pending_undo > 0 ||
        g_gesture.pending_redo > 0 ||
        g_config_dirty != 0 ||
        g_enabled_toggled != 0
    );
    pthread_mutex_unlock(&g_lock);

    /* Always pump immediately on gestures, plus a light ~10Hz heartbeat for viewport bounds */
    g_idle_ticks += 1;
    if (!hasWork && g_idle_ticks < 6) {
        return;
    }
    g_idle_ticks = 0;

    CPTickCallback cb = g_tick_cb;
    if (cb != NULL) {
        g_in_tick = YES;
        cb();
        g_in_tick = NO;
    }
}

- (NSMenu *)buildDropdownMenu {
    pthread_mutex_lock(&g_lock);
    BOOL enabled = (g_config.enabled != 0);
    int32_t preset = g_config.preset;
    pthread_mutex_unlock(&g_lock);

    NSMenu *sub = [[NSMenu alloc] initWithTitle:cp_str(@"menu.root")];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:cp_str(@"menu.settings") action:@selector(openSettings:) keyEquivalent:@""];
    settingsItem.target = self;
    [sub addItem:settingsItem];

    [sub addItem:[NSMenuItem separatorItem]];

    NSMenuItem *enableItem = [[NSMenuItem alloc] initWithTitle:cp_str(@"menu.enabled") action:@selector(toggleEnabled:) keyEquivalent:@""];
    enableItem.target = self;
    enableItem.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    [sub addItem:enableItem];

    [sub addItem:[NSMenuItem separatorItem]];

    NSMenuItem *p1 = [[NSMenuItem alloc] initWithTitle:cp_str(@"menu.preset_procreate") action:@selector(selectProcreate:) keyEquivalent:@""];
    p1.target = self;
    p1.state = (preset == CP_PRESET_PROCREATE) ? NSControlStateValueOn : NSControlStateValueOff;
    [sub addItem:p1];

    NSMenuItem *p2 = [[NSMenuItem alloc] initWithTitle:cp_str(@"menu.preset_blender") action:@selector(selectBlender:) keyEquivalent:@""];
    p2.target = self;
    p2.state = (preset == CP_PRESET_BLENDER) ? NSControlStateValueOn : NSControlStateValueOff;
    [sub addItem:p2];

    return sub;
}

- (void)rebuildMenu {
    /* 1. macOS system status bar item (always visible top-right while 3DCoat runs) */
    if (!g_status_item) {
        g_status_item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
        if (g_status_item.button) {
            NSImage *icon = nil;
            if (@available(macOS 11.0, *)) {
                icon = [NSImage imageWithSystemSymbolName:@"hand.draw" accessibilityDescription:@"CoatPad"];
                if (!icon) {
                    icon = [NSImage imageWithSystemSymbolName:@"cursorarrow.motionlines" accessibilityDescription:@"CoatPad"];
                }
            }
            if (icon) {
                icon.template = YES;
                g_status_item.button.image = icon;
                g_status_item.button.imagePosition = NSImageLeft;
                g_status_item.button.title = @" CoatPad";
            } else {
                g_status_item.button.title = @"CoatPad";
            }
            g_status_item.button.toolTip = cp_str(@"app.subtitle");
        }
    }
    if (g_status_item) {
        g_status_item.menu = [self buildDropdownMenu];
    }

    /* 2. Also attach to NSApp.mainMenu when available */
    NSMenu *mainMenu = [NSApp mainMenu];
    if (mainMenu) {
        if (!g_menubar_item) {
            g_menubar_item = [[NSMenuItem alloc] initWithTitle:cp_str(@"menu.root") action:nil keyEquivalent:@""];
            [mainMenu addItem:g_menubar_item];
        }
        g_menubar_item.title = cp_str(@"menu.root");
        g_menubar_item.submenu = [self buildDropdownMenu];
    }
}

@end

/* -------------------------------------------------------------------------- */
/* Cocoa Local Event Monitor                                                  */
/* -------------------------------------------------------------------------- */

static void cp_install_event_monitor(void) {
    if (g_event_monitor) {
        return;
    }

    NSEventMask mask = NSEventMaskMagnify
                     | NSEventMaskRotate
                     | NSEventMaskScrollWheel
                     | NSEventMaskMouseMoved
                     | NSEventMaskPressure
                     | NSEventMaskLeftMouseDragged
                     | NSEventMaskLeftMouseUp
                     | NSEventMaskLeftMouseDown
                     | NSEventMaskRightMouseDown
                     | NSEventMaskOtherMouseDown;

    g_event_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
        if (!event) {
            return nil;
        }

        /* Never intercept events aimed at CoatPad's own settings window or modal dialogs */
        if (g_settings_ctrl && event.window == g_settings_ctrl.window) {
            return event;
        }
        if ([NSApp modalWindow] != nil) {
            return event;
        }

        NSEventType type = event.type;

        if (type == NSEventTypeLeftMouseUp) {
            pthread_mutex_lock(&g_lock);
            g_force_dragging = NO;
            pthread_mutex_unlock(&g_lock);
            return event;
        }

        if (type == NSEventTypeLeftMouseDown ||
            type == NSEventTypeRightMouseDown ||
            type == NSEventTypeOtherMouseDown) {
            pthread_mutex_lock(&g_lock);
            g_force_dragging = NO;
            cp_gesture_cancel_tap(&g_gesture);
            pthread_mutex_unlock(&g_lock);
            return event;
        }

        pthread_mutex_lock(&g_lock);
        BOOL active = g_started && (g_config.enabled != 0) && g_pointer_in_viewport;
        CPBridgeConfig cfg = g_config;
        BOOL forceDragging = g_force_dragging;
        pthread_mutex_unlock(&g_lock);

        if (!active) {
            if (forceDragging) {
                pthread_mutex_lock(&g_lock);
                g_force_dragging = NO;
                pthread_mutex_unlock(&g_lock);
            }
            return event;
        }

        /* Force Touch virtual haptic deep press (Stage 2) */
        if (type == NSEventTypePressure) {
            if (cfg.force_click_action == CP_ACTION_NONE) {
                return event;
            }
            if (event.stage >= 2) {
                BOOL entered = NO;
                pthread_mutex_lock(&g_lock);
                if (!g_force_dragging) {
                    g_force_dragging = YES;
                    entered = YES;
                }
                cp_gesture_cancel_tap(&g_gesture);
                pthread_mutex_unlock(&g_lock);
                if (entered && cfg.force_click_haptic != 0) {
                    [[NSHapticFeedbackManager defaultPerformer]
                        performFeedbackPattern:NSHapticFeedbackPatternAlignment
                               performanceTime:NSHapticFeedbackPerformanceTimeNow];
                }
                return nil;
            } else if (forceDragging) {
                pthread_mutex_lock(&g_lock);
                g_force_dragging = NO;
                pthread_mutex_unlock(&g_lock);
            }
            return event;
        }

        /* While Force Click Stage 2 is active, route left-drag deltas to Force Click action */
        if (type == NSEventTypeLeftMouseDragged) {
            if (forceDragging && cfg.force_click_action != CP_ACTION_NONE) {
                float dx = (float)event.deltaX;
                float dy = (float)event.deltaY;
                if (fabsf(dx) > 0.01f || fabsf(dy) > 0.01f) {
                    pthread_mutex_lock(&g_lock);
                    if (cfg.force_click_action == CP_ACTION_ZOOM) {
                        g_zoom_delta += -dy * 0.006f;
                        g_last_gesture = CP_GESTURE_ZOOM;
                    } else {
                        cp_route_2d_delta_locked(cfg.force_click_action, dx, dy);
                    }
                    cp_gesture_cancel_tap(&g_gesture);
                    pthread_mutex_unlock(&g_lock);
                }
                return nil;
            }
            return event;
        }

        /* Pinch-to-Zoom */
        if (type == NSEventTypeMagnify) {
            if (cfg.pinch_action == CP_ACTION_ZOOM) {
                float mag = (float)event.magnification;
                pthread_mutex_lock(&g_lock);
                g_zoom_delta += mag;
                g_last_gesture = CP_GESTURE_ZOOM;
                cp_gesture_cancel_tap(&g_gesture);
                pthread_mutex_unlock(&g_lock);
                return nil;
            }
            return event;
        }

        /* 2-Finger Twist -> Camera Roll */
        if (type == NSEventTypeRotate) {
            if (cfg.twist_action == CP_ACTION_ROLL) {
                float rot = (float)event.rotation;
                pthread_mutex_lock(&g_lock);
                g_roll_delta += rot;
                g_last_gesture = CP_GESTURE_ROLL;
                cp_gesture_cancel_tap(&g_gesture);
                pthread_mutex_unlock(&g_lock);
                return nil;
            }
            return event;
        }

        /* 2-Finger Trackpad Slide (ignore notched mouse wheels!) */
        if (type == NSEventTypeScrollWheel) {
            if (!event.hasPreciseScrollingDeltas) {
                return event;
            }
            if (event.momentumPhase != NSEventPhaseNone && cfg.momentum == 0) {
                return nil;
            }

            BOOL shiftDown = (event.modifierFlags & NSEventModifierFlagShift) != 0;
            int32_t action = shiftDown ? cfg.shift_two_action : cfg.two_finger_action;
            if (action == CP_ACTION_NONE) {
                return event;
            }

            float dx = (float)event.scrollingDeltaX;
            float dy = (float)event.scrollingDeltaY;

            pthread_mutex_lock(&g_lock);
            cp_route_2d_delta_locked(action, dx, dy);
            cp_gesture_cancel_tap(&g_gesture);
            pthread_mutex_unlock(&g_lock);
            return nil;
        }

        /* 1-Finger Hover-Orbit when configured modifier is held (no click needed) */
        if (type == NSEventTypeMouseMoved) {
            if (cfg.one_finger_modifier != CP_MOD_NONE &&
                cp_is_modifier_active(event.modifierFlags, cfg.one_finger_modifier)) {
                float dx = (float)event.deltaX;
                float dy = (float)event.deltaY;
                if (fabsf(dx) > 0.01f || fabsf(dy) > 0.01f) {
                    pthread_mutex_lock(&g_lock);
                    g_orbit_dx += dx;
                    g_orbit_dy += dy;
                    g_last_gesture = CP_GESTURE_ORBIT;
                    cp_gesture_cancel_tap(&g_gesture);
                    pthread_mutex_unlock(&g_lock);
                }
            }
            return event;
        }

        return event;
    }];
}

static void cp_remove_event_monitor(void) {
    if (g_event_monitor) {
        [NSEvent removeMonitor:g_event_monitor];
        g_event_monitor = nil;
    }
}

/* -------------------------------------------------------------------------- */
/* Public C API                                                               */
/* -------------------------------------------------------------------------- */

int32_t cp_start(const CPBridgeConfig *initial_config, const char *strings_json) {
    pthread_mutex_lock(&g_lock);
    if (g_started) {
        if (initial_config) {
            g_config = *initial_config;
            cp_sync_gesture_config_locked();
        }
        cp_load_strings_locked(strings_json);
        pthread_mutex_unlock(&g_lock);
        return 1;
    }

    cp_gesture_init(&g_gesture);
    if (initial_config) {
        g_config = *initial_config;
    } else {
        memset(&g_config, 0, sizeof(g_config));
        g_config.enabled = 1;
        g_config.tap_hud = 1;
        g_config.tap_window_ms = 280;
        g_config.orbit_sensitivity = 1.0f;
        g_config.pan_sensitivity = 1.0f;
        g_config.zoom_sensitivity = 1.0f;
        g_config.turntable = 1;
        g_config.momentum = 1;
        cp_apply_preset_locked(CP_PRESET_PROCREATE);
    }
    cp_sync_gesture_config_locked();
    cp_load_strings_locked(strings_json);

    g_orbit_dx = 0.0f;
    g_orbit_dy = 0.0f;
    g_pan_dx = 0.0f;
    g_pan_dy = 0.0f;
    g_zoom_delta = 0.0f;
    g_roll_delta = 0.0f;
    g_config_dirty = 0;
    g_reset_requested = 0;
    g_enabled_toggled = 0;
    g_last_gesture = CP_GESTURE_NONE;
    g_started = YES;
    pthread_mutex_unlock(&g_lock);

    dispatch_block_t setupUI = ^{
        cp_install_event_monitor();
        if (!g_menu_target) {
            g_menu_target = [[CoatPadMenuTarget alloc] init];
        }
        [g_menu_target rebuildMenu];
    };

    if ([NSThread isMainThread]) {
        setupUI();
    } else {
        dispatch_sync(dispatch_get_main_queue(), setupUI);
    }

    cp_start_multitouch();
    return 1;
}

void cp_stop(void) {
    pthread_mutex_lock(&g_lock);
    if (!g_started) {
        pthread_mutex_unlock(&g_lock);
        return;
    }
    g_started = NO;
    pthread_mutex_unlock(&g_lock);

    cp_stop_multitouch();

    dispatch_block_t teardownUI = ^{
        g_tick_cb = NULL;
        if (g_tick_timer) {
            [g_tick_timer invalidate];
            g_tick_timer = nil;
        }
        cp_remove_event_monitor();
        if (g_settings_ctrl) {
            [g_settings_ctrl hideWindow];
            g_settings_ctrl = nil;
        }
        if (g_status_item) {
            [[NSStatusBar systemStatusBar] removeStatusItem:g_status_item];
            g_status_item = nil;
        }
        if (g_menubar_item) {
            NSMenu *mainMenu = [NSApp mainMenu];
            if (mainMenu && [mainMenu indexOfItem:g_menubar_item] != -1) {
                [mainMenu removeItem:g_menubar_item];
            }
            g_menubar_item = nil;
        }
        g_menu_target = nil;
    };

    if ([NSThread isMainThread]) {
        teardownUI();
    } else {
        dispatch_sync(dispatch_get_main_queue(), teardownUI);
    }
}

void cp_set_tick_callback(CPTickCallback callback) {
    dispatch_block_t setup = ^{
        g_tick_cb = callback;
        if (g_tick_timer) {
            [g_tick_timer invalidate];
            g_tick_timer = nil;
        }
        if (callback != NULL && g_started && g_menu_target != nil) {
            g_tick_timer = [NSTimer timerWithTimeInterval:(1.0 / 60.0)
                                                   target:g_menu_target
                                                 selector:@selector(onTickTimer:)
                                                 userInfo:nil
                                                  repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:g_tick_timer forMode:NSRunLoopCommonModes];
        }
    };
    if ([NSThread isMainThread]) {
        setup();
    } else {
        dispatch_async(dispatch_get_main_queue(), setup);
    }
}

void cp_set_config(const CPBridgeConfig *config) {
    if (!config) return;
    pthread_mutex_lock(&g_lock);
    g_config = *config;
    cp_sync_gesture_config_locked();
    pthread_mutex_unlock(&g_lock);

    dispatch_block_t refresh = ^{
        if (g_menu_target) [g_menu_target rebuildMenu];
        if (g_settings_ctrl) [g_settings_ctrl syncFromConfig];
    };
    if ([NSThread isMainThread]) {
        refresh();
    } else {
        dispatch_async(dispatch_get_main_queue(), refresh);
    }
}

void cp_get_config(CPBridgeConfig *out_config) {
    if (!out_config) return;
    pthread_mutex_lock(&g_lock);
    *out_config = g_config;
    pthread_mutex_unlock(&g_lock);
}

void cp_set_strings_json(const char *strings_json) {
    pthread_mutex_lock(&g_lock);
    cp_load_strings_locked(strings_json);
    pthread_mutex_unlock(&g_lock);

    dispatch_block_t refresh = ^{
        if (g_menu_target) [g_menu_target rebuildMenu];
        if (g_settings_ctrl) [g_settings_ctrl refreshLocalization];
    };
    if ([NSThread isMainThread]) {
        refresh();
    } else {
        dispatch_async(dispatch_get_main_queue(), refresh);
    }
}

void cp_set_pointer_in_viewport(int32_t in_viewport) {
    pthread_mutex_lock(&g_lock);
    g_pointer_in_viewport = (in_viewport != 0);
    pthread_mutex_unlock(&g_lock);
}

void cp_drain_events(CPFrameEvents *out_events) {
    if (!out_events) return;
    pthread_mutex_lock(&g_lock);
    out_events->orbit_dx = g_orbit_dx;
    out_events->orbit_dy = g_orbit_dy;
    out_events->pan_dx = g_pan_dx;
    out_events->pan_dy = g_pan_dy;
    out_events->zoom_delta = g_zoom_delta;
    out_events->roll_delta = g_roll_delta;
    out_events->undo_count = g_gesture.pending_undo;
    out_events->redo_count = g_gesture.pending_redo;
    out_events->config_dirty = g_config_dirty;
    out_events->reset_requested = g_reset_requested;
    out_events->active_fingers = g_gesture.current_fingers;
    out_events->last_gesture = g_last_gesture;
    out_events->multitouch_available = g_multitouch_available ? 1 : 0;
    out_events->enabled_toggled = g_enabled_toggled;

    g_orbit_dx = 0.0f;
    g_orbit_dy = 0.0f;
    g_pan_dx = 0.0f;
    g_pan_dy = 0.0f;
    g_zoom_delta = 0.0f;
    g_roll_delta = 0.0f;
    g_gesture.pending_undo = 0;
    g_gesture.pending_redo = 0;
    g_config_dirty = 0;
    g_reset_requested = 0;
    g_enabled_toggled = 0;
    pthread_mutex_unlock(&g_lock);
}

void cp_show_settings(void) {
    dispatch_block_t show = ^{
        if (!g_settings_ctrl) {
            g_settings_ctrl = [[CoatPadSettingsController alloc] init];
        }
        [g_settings_ctrl showWindow];
    };
    if ([NSThread isMainThread]) {
        show();
    } else {
        dispatch_async(dispatch_get_main_queue(), show);
    }
}

void cp_hide_settings(void) {
    dispatch_block_t hide = ^{
        if (g_settings_ctrl) {
            [g_settings_ctrl hideWindow];
        }
    };
    if ([NSThread isMainThread]) {
        hide();
    } else {
        dispatch_async(dispatch_get_main_queue(), hide);
    }
}

int32_t cp_is_multitouch_available(void) {
    return g_multitouch_available ? 1 : 0;
}

/* -------------------------------------------------------------------------- */
/* Standalone Preview / Screenshot Capture Helper                             */
/* -------------------------------------------------------------------------- */

int32_t cp_run_preview_window(
    const CPBridgeConfig *initial_config,
    const char *strings_json,
    const char *screenshot_output_path
) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        if (dark) {
            [NSApp setAppearance:dark];
        }

        cp_start(initial_config, strings_json);
        cp_show_settings();

        if (g_settings_ctrl && g_settings_ctrl.window) {
            g_settings_ctrl.window.level = NSNormalWindowLevel;
            [g_settings_ctrl.window setFrame:NSMakeRect(0, 0, 600, 920) display:YES];
            [g_settings_ctrl.window center];
            [g_settings_ctrl.window layoutIfNeeded];
        }

        [NSApp activateIgnoringOtherApps:YES];

        if (screenshot_output_path != NULL && screenshot_output_path[0] != '\0') {
            NSString *outPath = [NSString stringWithUTF8String:screenshot_output_path];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (g_settings_ctrl && g_settings_ctrl.window) {
                    NSView *frameView = g_settings_ctrl.window.contentView.superview;
                    NSRect bounds = frameView.bounds;
                    NSBitmapImageRep *rep = [frameView bitmapImageRepForCachingDisplayInRect:bounds];
                    if (rep) {
                        [frameView cacheDisplayInRect:bounds toBitmapImageRep:rep];
                        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                        [png writeToFile:outPath atomically:YES];
                    }
                }
                cp_stop();
                [NSApp terminate:nil];
            });
        }

        [NSApp run];
    }
    return 0;
}
