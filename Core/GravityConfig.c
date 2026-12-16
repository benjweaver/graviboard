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
        .folder_mini_icons = false,
        .include_app_library = true,
        .app_library_all_apps = true,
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

double gb_touch_force_scale(double force,
                            double maximum_possible_force,
                            double hold_seconds,
                            double major_radius) {
    if (isfinite(maximum_possible_force) && maximum_possible_force > 0.0 &&
        isfinite(force) && force > 0.0) {
        double norm = gb_clamp_double(force / maximum_possible_force, 0.0, 1.0, 0.0);
        return 1.15 + norm * 2.15;
    }
    double hold = (isfinite(hold_seconds) && hold_seconds > 0.0) ? hold_seconds : 0.0;
    double t = gb_clamp_double(hold / 0.85, 0.0, 1.0, 0.0);
    double ramp = 1.0 - (1.0 - t) * (1.0 - t);
    double rad = isfinite(major_radius) ? major_radius : 0.0;
    double pad = gb_clamp_double((rad - 18.0) / 36.0, 0.0, 1.0, 0.0);
    return 1.30 + ramp * 1.35 + pad * 0.35;
}

double gb_touch_blast_scale(double force,
                            double maximum_possible_force,
                            double major_radius) {
    if (isfinite(maximum_possible_force) && maximum_possible_force > 0.0 &&
        isfinite(force) && force > 0.0) {
        double norm = gb_clamp_double(force / maximum_possible_force, 0.0, 1.0, 0.0);
        return 1.15 + norm * 1.45;
    }
    double rad = isfinite(major_radius) ? major_radius : 0.0;
    double pad = gb_clamp_double((rad - 18.0) / 36.0, 0.0, 1.0, 0.0);
    return 1.35 + pad * 0.45;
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

size_t gb_extract_mini_icon_rects_rgba(const uint8_t *rgba_pixels,
                                       int width,
                                       int height,
                                       int bytes_per_row,
                                       uint8_t alpha_threshold,
                                       GBPixelRect out_rects[4]) {
    if (!out_rects) return 0;
    for (int i = 0; i < 4; i++) {
        out_rects[i] = (GBPixelRect){0, 0, 0, 0, false};
    }
    if (!rgba_pixels || width < 16 || height < 16 || bytes_per_row < width * 4) {
        return 0;
    }

    int mid_x = width / 2;
    int mid_y = height / 2;

    // Verify transparent gutters separate the 2x2 quadrants so solid icons are not split.
    int cross_samples = 0;
    int cross_transparent = 0;
    for (int y = 0; y < height; y++) {
        const uint8_t *row = rgba_pixels + (size_t)y * (size_t)bytes_per_row;
        for (int x = mid_x - 1; x <= mid_x; x++) {
            cross_samples++;
            if (row[x * 4 + 3] < alpha_threshold) {
                cross_transparent++;
            }
        }
    }
    for (int y = mid_y - 1; y <= mid_y; y++) {
        const uint8_t *row = rgba_pixels + (size_t)y * (size_t)bytes_per_row;
        for (int x = 0; x < width; x++) {
            cross_samples++;
            if (row[x * 4 + 3] < alpha_threshold) {
                cross_transparent++;
            }
        }
    }
    if (cross_samples == 0 || cross_transparent * 5 < cross_samples * 3) {
        return 0;
    }

    const int qx0[4] = {0, mid_x, 0, mid_x};
    const int qy0[4] = {0, 0, mid_y, mid_y};
    const int qx1[4] = {mid_x, width, mid_x, width};
    const int qy1[4] = {mid_y, mid_y, height, height};

    size_t found = 0;
    for (int q = 0; q < 4; q++) {
        int x0 = qx0[q];
        int y0 = qy0[q];
        int x1 = qx1[q];
        int y1 = qy1[q];
        int qw = x1 - x0;
        int qh = y1 - y0;
        if (qw <= 0 || qh <= 0) continue;

        int min_x = x1;
        int min_y = y1;
        int max_x = x0 - 1;
        int max_y = y0 - 1;
        int opaque_count = 0;

        for (int y = y0; y < y1; y++) {
            const uint8_t *row = rgba_pixels + (size_t)y * (size_t)bytes_per_row;
            for (int x = x0; x < x1; x++) {
                if (row[x * 4 + 3] >= alpha_threshold) {
                    opaque_count++;
                    if (x < min_x) min_x = x;
                    if (x > max_x) max_x = x;
                    if (y < min_y) min_y = y;
                    if (y > max_y) max_y = y;
                }
            }
        }

        if (opaque_count < 16 || opaque_count * 20 < qw * qh) {
            continue;
        }

        if (min_x > x0) min_x--;
        if (min_y > y0) min_y--;
        if (max_x + 1 < x1) max_x++;
        if (max_y + 1 < y1) max_y++;

        int bw = max_x - min_x + 1;
        int bh = max_y - min_y + 1;
        if (bw < 6 || bh < 6 || bw * 4 < qw || bh * 4 < qh) {
            continue;
        }

        out_rects[found++] = (GBPixelRect){min_x, min_y, bw, bh, true};
    }

    return found;
}

double gb_library_extra_icon_size(double stage_width,
                                  double stage_height,
                                  double occupied_area,
                                  size_t extra_count,
                                  double base_mini_size) {
    double base = (isfinite(base_mini_size) && base_mini_size > 0.0)
        ? gb_clamp_double(base_mini_size, 18.0, 34.0, 26.0)
        : 26.0;
    if (extra_count == 0 ||
        !isfinite(stage_width) || !isfinite(stage_height) ||
        stage_width <= 0.0 || stage_height <= 0.0) {
        return base;
    }

    double occ = (isfinite(occupied_area) && occupied_area > 0.0) ? occupied_area : 0.0;
    double target_area = stage_width * stage_height * 0.44;
    double available = target_area - occ;
    if (available <= 0.0) {
        return 16.0;
    }
    double size = sqrt(available / (double)extra_count);
    return gb_clamp_double(size, 16.0, base, base);
}
