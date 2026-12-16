#ifndef GRAVIBOARD_GRAVITY_CONFIG_H
#define GRAVIBOARD_GRAVITY_CONFIG_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    GBShakeSensitivityLight = 0,
    GBShakeSensitivityMedium = 1,
    GBShakeSensitivityFirm = 2,
} GBShakeSensitivity;

typedef enum {
    GBWallpaperTapOff = 0,
    GBWallpaperTapDouble = 1,
    GBWallpaperTapTriple = 2,
} GBWallpaperTapTrigger;

typedef enum {
    GBWallpaperPressOff = 0,
    GBWallpaperPress3DTouch = 1,
    GBWallpaperPressHapticTouch = 2,
} GBWallpaperPressTrigger;

typedef enum {
    GB3DTouchSensitivityLight = 0,
    GB3DTouchSensitivityMedium = 1,
    GB3DTouchSensitivityFirm = 2,
} GB3DTouchSensitivity;

typedef enum {
    GBStatusBarTriggerOff = 0,
    GBStatusBarTriggerDoubleTap = 1,
    GBStatusBarTriggerLongPress = 2,
    GBStatusBarTrigger3DTouch = 3,
} GBStatusBarTrigger;

typedef enum {
    GBGravityModeMotion = 0,
    GBGravityModeTiltOnly = 1,
    GBGravityModeFixedDown = 2,
    GBGravityModeFixedUp = 3,
    GBGravityModeZeroG = 4,
} GBGravityMode;

typedef enum {
    GBTouchModeGrab = 0,
    GBTouchModeAttract = 1,
    GBTouchModeRepel = 2,
    GBTouchModeTapBlast = 3,
    GBTouchModeOff = 4,
} GBTouchMode;

typedef struct {
    bool enabled;
    bool shake_to_toggle;
    GBShakeSensitivity shake_sensitivity;
    GBWallpaperTapTrigger wallpaper_tap_trigger;
    GBWallpaperPressTrigger wallpaper_press_trigger;
    GB3DTouchSensitivity wallpaper_3d_touch_sensitivity;
    GBStatusBarTrigger status_bar_trigger;
    int auto_reset_seconds; // 0 = Off, 15, 30, 60
    bool always_active;
    GBGravityMode gravity_mode;
    double gravity_strength; // [0.0, 3.0], default 1.0
    double bounciness;       // [0.0, 0.95], default 0.50
    double friction;         // [0.0, 1.0], default 0.30
    double air_resistance;   // [0.0, 0.50], default 0.04
    double explosion_force;  // [0.0, 600.0], default 130.0
    bool allow_rotation;
    bool include_widgets;
    bool include_dock;
    bool folder_mini_icons;
    bool include_app_library;
    bool app_library_all_apps;
    bool finger_gravity;
    double finger_force;     // [0.25, 2.50], default 1.0
    GBTouchMode touch_mode;
    bool hide_labels;
    bool allow_app_launch;
    bool impact_haptics;
    bool show_hud;
    bool diagnostic_logging;
} GBConfig;

// Returns the default Graviboard configuration.
GBConfig gb_config_default(void);

// Clamps numeric fields and normalizes enum fields into valid ranges.
GBConfig gb_config_clamp(GBConfig config);

// Converts normalized gravity_strength (1.0 = Earth) to points/sec^2.
double gb_gravity_accel_pts_per_sec2(double gravity_strength);

// Returns high and low energy thresholds for the UIMotionEvent-style shake detector.
double gb_shake_threshold_for_sensitivity(GBShakeSensitivity sensitivity);
double gb_shake_low_threshold_for_sensitivity(GBShakeSensitivity sensitivity);

// Returns true for iPhone hardware models equipped with physical 3D Touch displays.
bool gb_device_model_has_3d_touch(const char *product_type);

// Normalized [0, 1] force threshold (force / maximumPossibleForce) and trigger check.
double gb_3d_touch_threshold_for_sensitivity(GB3DTouchSensitivity sensitivity);
bool gb_3d_touch_should_trigger(double force, double maximum_possible_force, GB3DTouchSensitivity sensitivity);

// Adaptive top hit-band height across Classic (20pt), iPad (24pt), Notched (44-47pt),
// Dynamic Island (54-59pt), and landscape fallback status bars.
double gb_status_bar_hit_band_height(double status_bar_height, double safe_area_top);

// Computes the top physics ceiling (Y in points) right along the bottom edge of the
// notch, Dynamic Island, or status bar so icons touch it cleanly without entering it.
double gb_physics_top_border_y(double status_bar_height,
                               double safe_area_top,
                               double display_corner_radius);

// Computes touch force field multiplier: uses hardware 3D Touch pressure when available,
// or a smooth hold-duration charge + touch-radius boost on non-3D-Touch displays.
double gb_touch_force_scale(double force,
                            double maximum_possible_force,
                            double hold_seconds,
                            double major_radius);

// Computes tap/shockwave blast multiplier for 3D Touch and non-3D-Touch hardware.
double gb_touch_blast_scale(double force,
                            double maximum_possible_force,
                            double major_radius);

// Returns true for iOS 15 and all later major releases (18, 26, 27+, ...).
bool gb_os_version_supported(int major_version);

typedef struct {
    int x;
    int y;
    int width;
    int height;
    bool valid;
} GBPixelRect;

// Splits an RGBA8888 2x2 mini-app cluster image (such as an App Library pod's
// "Additional Items" indicator) into up to 4 tight pixel bounding rectangles.
// Returns the number of populated mini-icon rects written to out_rects (0..4).
size_t gb_extract_mini_icon_rects_rgba(const uint8_t *rgba_pixels,
                                       int width,
                                       int height,
                                       int bytes_per_row,
                                       uint8_t alpha_threshold,
                                       GBPixelRect out_rects[4]);

// Computes an adaptive side length (in points) for extra App Library mini-app bodies
// so all installed apps fit comfortably within the screen with room to tumble.
double gb_library_extra_icon_size(double stage_width,
                                  double stage_height,
                                  double occupied_area,
                                  size_t extra_count,
                                  double base_mini_size);

#ifdef __cplusplus
}
#endif

#endif
