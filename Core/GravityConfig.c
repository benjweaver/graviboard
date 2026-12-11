#include "GravityConfig.h"

#include <math.h>
#include <string.h>

static const double kGBEarthGravityPtsPerSec2 = 2800.0;

static double gb_clamp_double(double value, double low, double high, double fallback) {
    if (!isfinite(value)) return fallback;
    if (value < low) return low;
    if (value > high) return high;
    return value;
}

GBConfig gb_config_default(void) {
    GBConfig config = {
        .enabled = true,
        .shake_to_toggle = false,
        .shake_sensitivity = GBShakeSensitivityMedium,
        .wallpaper_tap_trigger = GBWallpaperTapOff,
        .wallpaper_press_trigger = GBWallpaperPressOff,
        .wallpaper_3d_touch_sensitivity = GB3DTouchSensitivityMedium,
        .status_bar_trigger = GBStatusBarTriggerLongPress,
        .auto_reset_seconds = 0,
        .always_active = false,
        .gravity_mode = GBGravityModeMotion,
        .gravity_strength = 1.0,
        .bounciness = 0.50,
        .friction = 0.30,
        .air_resistance = 0.04,
        .explosion_force = 130.0,
        .allow_rotation = true,
        .include_widgets = true,
        .include_dock = true,
        .finger_gravity = true,
        .finger_force = 1.0,
        .touch_mode = GBTouchModeGrab,
        .hide_labels = true,
        .allow_app_launch = false,
        .impact_haptics = true,
        .show_hud = false,
        .diagnostic_logging = false,
    };
    return config;
}

GBConfig gb_config_clamp(GBConfig config) {
    GBConfig defaults = gb_config_default();
    if (config.shake_sensitivity < GBShakeSensitivityLight ||
        config.shake_sensitivity > GBShakeSensitivityFirm) {
        config.shake_sensitivity = defaults.shake_sensitivity;
    }
    if (config.wallpaper_tap_trigger < GBWallpaperTapOff ||
        config.wallpaper_tap_trigger > GBWallpaperTapTriple) {
        config.wallpaper_tap_trigger = defaults.wallpaper_tap_trigger;
    }
    if (config.wallpaper_press_trigger < GBWallpaperPressOff ||
        config.wallpaper_press_trigger > GBWallpaperPressHapticTouch) {
        config.wallpaper_press_trigger = defaults.wallpaper_press_trigger;
    }
    if (config.wallpaper_3d_touch_sensitivity < GB3DTouchSensitivityLight ||
        config.wallpaper_3d_touch_sensitivity > GB3DTouchSensitivityFirm) {
        config.wallpaper_3d_touch_sensitivity = defaults.wallpaper_3d_touch_sensitivity;
    }
    if (config.status_bar_trigger < GBStatusBarTriggerOff ||
        config.status_bar_trigger > GBStatusBarTrigger3DTouch) {
        config.status_bar_trigger = defaults.status_bar_trigger;
    }
    if (config.gravity_mode < GBGravityModeMotion ||
        config.gravity_mode > GBGravityModeZeroG) {
        config.gravity_mode = defaults.gravity_mode;
    }
    if (config.touch_mode < GBTouchModeGrab ||
        config.touch_mode > GBTouchModeOff) {
        config.touch_mode = defaults.touch_mode;
    }
    if (config.auto_reset_seconds != 0 && config.auto_reset_seconds != 15 &&
        config.auto_reset_seconds != 30 && config.auto_reset_seconds != 60) {
        config.auto_reset_seconds = defaults.auto_reset_seconds;
    }
    config.gravity_strength =
        gb_clamp_double(config.gravity_strength, 0.0, 3.0, defaults.gravity_strength);
    config.bounciness = gb_clamp_double(config.bounciness, 0.0, 0.95, defaults.bounciness);
    config.friction = gb_clamp_double(config.friction, 0.0, 1.0, defaults.friction);
    config.air_resistance =
        gb_clamp_double(config.air_resistance, 0.0, 0.50, defaults.air_resistance);
    config.explosion_force =
        gb_clamp_double(config.explosion_force, 0.0, 600.0, defaults.explosion_force);
    config.finger_force =
        gb_clamp_double(config.finger_force, 0.25, 2.50, defaults.finger_force);
    return config;
}

double gb_gravity_accel_pts_per_sec2(double gravity_strength) {
    double clamped = gb_clamp_double(gravity_strength, 0.0, 3.0, 1.0);
    return kGBEarthGravityPtsPerSec2 * clamped;
}

double gb_shake_threshold_for_sensitivity(GBShakeSensitivity sensitivity) {
    switch (sensitivity) {
        case GBShakeSensitivityLight:
            return 0.13;
        case GBShakeSensitivityFirm:
            return 0.45;
        case GBShakeSensitivityMedium:
        default:
            return 0.2375;
    }
}

double gb_shake_low_threshold_for_sensitivity(GBShakeSensitivity sensitivity) {
    switch (sensitivity) {
        case GBShakeSensitivityLight:
            return 0.045;
        case GBShakeSensitivityFirm:
            return 0.10;
        case GBShakeSensitivityMedium:
        default:
            return 0.07124;
    }
}

bool gb_device_model_has_3d_touch(const char *product_type) {
    if (!product_type) return false;
    static const char *const kModels[] = {
        "iPhone8,1",  "iPhone8,2",
        "iPhone9,1",  "iPhone9,2",  "iPhone9,3",  "iPhone9,4",
        "iPhone10,1", "iPhone10,2", "iPhone10,3",
        "iPhone10,4", "iPhone10,5", "iPhone10,6",
        "iPhone11,2", "iPhone11,4", "iPhone11,6",
    };
    for (size_t i = 0; i < sizeof(kModels) / sizeof(kModels[0]); i++) {
        if (strcmp(product_type, kModels[i]) == 0) return true;
    }
    return false;
}

double gb_3d_touch_threshold_for_sensitivity(GB3DTouchSensitivity sensitivity) {
    switch (sensitivity) {
        case GB3DTouchSensitivityLight:
            return 0.40;
        case GB3DTouchSensitivityFirm:
            return 0.72;
        case GB3DTouchSensitivityMedium:
        default:
            return 0.55;
    }
}

bool gb_3d_touch_should_trigger(double force,
                                double maximum_possible_force,
                                GB3DTouchSensitivity sensitivity) {
    if (!isfinite(force) || !isfinite(maximum_possible_force) ||
        maximum_possible_force <= 0.0 || force <= 0.0) {
        return false;
    }
    return (force / maximum_possible_force) >= gb_3d_touch_threshold_for_sensitivity(sensitivity);
}

double gb_status_bar_hit_band_height(double status_bar_height, double safe_area_top) {
    double sb = (isfinite(status_bar_height) && status_bar_height > 0.0) ? status_bar_height : 0.0;
    double sa = (isfinite(safe_area_top) && safe_area_top > 0.0) ? safe_area_top : 0.0;
    double base = (sb > sa) ? sb : sa;
    if (base <= 0.0) return 44.0;
    double padded = base + 6.0;
    if (padded < 36.0) return 36.0;
    if (padded > 68.0) return 68.0;
    return padded;
}

double gb_physics_top_border_y(double status_bar_height,
                               double safe_area_top,
                               double display_corner_radius) {
    double sb = (isfinite(status_bar_height) && status_bar_height > 0.0) ? status_bar_height : 0.0;
    double sa = (isfinite(safe_area_top) && safe_area_top > 0.0) ? safe_area_top : 0.0;
    double cr = (isfinite(display_corner_radius) && display_corner_radius > 0.0) ? display_corner_radius : 0.0;
    double top = (sa > sb) ? sa : sb;
    if (top <= 0.0) return 0.0;
    if (top >= 54.0) return top - 11.0;
    if (top >= 40.0 && cr >= 25.0) return top - 14.0;
    return top;
}

bool gb_os_version_supported(int major_version) {
    return major_version >= 15;
}
