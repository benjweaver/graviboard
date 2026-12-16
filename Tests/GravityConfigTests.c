#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../Core/GravityConfig.h"

static void test_defaults_and_clamping(void) {
    GBConfig d = gb_config_default();
    assert(d.enabled == true);
    assert(d.shake_to_toggle == false);
    assert(d.shake_sensitivity == GBShakeSensitivityMedium);
    assert(d.wallpaper_tap_trigger == GBWallpaperTapOff);
    assert(d.wallpaper_press_trigger == GBWallpaperPressOff);
    assert(d.wallpaper_3d_touch_sensitivity == GB3DTouchSensitivityMedium);
    assert(d.status_bar_trigger == GBStatusBarTriggerLongPress);
    assert(d.auto_reset_seconds == 0);
    assert(d.always_active == false);
    assert(d.gravity_mode == GBGravityModeMotion);
    assert(fabs(d.gravity_strength - 1.0) < 1e-9);
    assert(fabs(d.bounciness - 0.50) < 1e-9);
    assert(fabs(d.friction - 0.30) < 1e-9);
    assert(fabs(d.air_resistance - 0.04) < 1e-9);
    assert(fabs(d.explosion_force - 130.0) < 1e-9);
    assert(d.allow_rotation == true);
    assert(d.include_widgets == true);
    assert(d.include_dock == true);
    assert(d.folder_mini_icons == false);
    assert(d.include_app_library == true);
    assert(d.app_library_all_apps == true);
    assert(d.finger_gravity == true);
    assert(fabs(d.finger_force - 1.0) < 1e-9);
    assert(d.touch_mode == GBTouchModeGrab);
    assert(d.hide_labels == true);
    assert(d.allow_app_launch == false);
    assert(d.show_hud == false);

    assert(fabs(gb_gravity_accel_pts_per_sec2(0.0)) < 1e-9);
    assert(fabs(gb_gravity_accel_pts_per_sec2(1.0) - 2800.0) < 1e-9);

    GBConfig bad = d;
    bad.shake_sensitivity = (GBShakeSensitivity)99;
    bad.wallpaper_tap_trigger = (GBWallpaperTapTrigger)-1;
    bad.wallpaper_press_trigger = (GBWallpaperPressTrigger)99;
    bad.wallpaper_3d_touch_sensitivity = (GB3DTouchSensitivity)-2;
    bad.status_bar_trigger = (GBStatusBarTrigger)99;
    bad.gravity_mode = (GBGravityMode)99;
    bad.touch_mode = (GBTouchMode)42;
    bad.auto_reset_seconds = 17;
    bad.gravity_strength = NAN;
    bad.bounciness = 5.0;
    bad.friction = -2.0;
    bad.air_resistance = 9.0;
    bad.explosion_force = 9999.0;
    bad.finger_force = 0.0;

    GBConfig clamped = gb_config_clamp(bad);
    assert(clamped.shake_sensitivity == GBShakeSensitivityMedium);
    assert(clamped.wallpaper_tap_trigger == GBWallpaperTapOff);
    assert(clamped.wallpaper_press_trigger == GBWallpaperPressOff);
    assert(clamped.wallpaper_3d_touch_sensitivity == GB3DTouchSensitivityMedium);
    assert(clamped.status_bar_trigger == GBStatusBarTriggerLongPress);
    assert(clamped.gravity_mode == GBGravityModeMotion);
    assert(clamped.touch_mode == GBTouchModeGrab);
    assert(clamped.auto_reset_seconds == 0);
    assert(fabs(clamped.gravity_strength - 1.0) < 1e-9);
    assert(fabs(clamped.bounciness - 0.95) < 1e-9);
    assert(fabs(clamped.friction - 0.0) < 1e-9);
    assert(fabs(clamped.air_resistance - 0.50) < 1e-9);
    assert(fabs(clamped.explosion_force - 600.0) < 1e-9);
    assert(fabs(clamped.finger_force - 0.25) < 1e-9);

    GBConfig zero_g = d;
    zero_g.gravity_strength = 0.0;
    zero_g.auto_reset_seconds = 30;
    zero_g.status_bar_trigger = GBStatusBarTrigger3DTouch;
    assert(fabs(gb_config_clamp(zero_g).gravity_strength) < 1e-9);
    assert(gb_config_clamp(zero_g).auto_reset_seconds == 30);
    assert(gb_config_clamp(zero_g).status_bar_trigger == GBStatusBarTrigger3DTouch);
}

static void test_os_version_support(void) {
    assert(!gb_os_version_supported(13));
    assert(!gb_os_version_supported(14));
    assert(gb_os_version_supported(15));
    assert(gb_os_version_supported(18));
    assert(gb_os_version_supported(26));
    assert(gb_os_version_supported(27));
    assert(gb_os_version_supported(99));
}

static void test_3d_touch_helpers(void) {
    assert(gb_device_model_has_3d_touch("iPhone11,6"));
    assert(gb_device_model_has_3d_touch("iPhone8,1"));
    assert(gb_device_model_has_3d_touch("iPhone10,6"));
    assert(!gb_device_model_has_3d_touch(NULL));
    assert(!gb_device_model_has_3d_touch(""));
    assert(!gb_device_model_has_3d_touch("iPhone12,1"));
    assert(!gb_device_model_has_3d_touch("iPhone16,2"));
    assert(!gb_device_model_has_3d_touch("iPad13,4"));

    const double max_force = 6.667;
    assert(!gb_3d_touch_should_trigger(4.0, 0.0, GB3DTouchSensitivityLight));
    assert(!gb_3d_touch_should_trigger(NAN, max_force, GB3DTouchSensitivityLight));
    assert(!gb_3d_touch_should_trigger(-1.0, max_force, GB3DTouchSensitivityLight));
    assert(!gb_3d_touch_should_trigger(1.2, max_force, GB3DTouchSensitivityLight));

    assert(gb_3d_touch_should_trigger(max_force * 0.40 + 0.01, max_force, GB3DTouchSensitivityLight));
    assert(!gb_3d_touch_should_trigger(max_force * 0.40 + 0.01, max_force, GB3DTouchSensitivityMedium));

    assert(gb_3d_touch_should_trigger(max_force * 0.55 + 0.01, max_force, GB3DTouchSensitivityMedium));
    assert(!gb_3d_touch_should_trigger(max_force * 0.55 + 0.01, max_force, GB3DTouchSensitivityFirm));

    assert(gb_3d_touch_should_trigger(max_force * 0.72 + 0.01, max_force, GB3DTouchSensitivityFirm));
}

static void test_status_bar_hit_band(void) {
    assert(fabs(gb_status_bar_hit_band_height(20.0, 20.0) - 36.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(24.0, 0.0) - 36.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(44.0, 44.0) - 50.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(47.0, 47.0) - 53.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(54.0, 59.0) - 65.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(0.0, 0.0) - 44.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(NAN, -5.0) - 44.0) < 1e-9);
    assert(fabs(gb_status_bar_hit_band_height(90.0, 90.0) - 68.0) < 1e-9);
}

static void test_physics_top_border_y(void) {
    assert(fabs(gb_physics_top_border_y(44.0, 44.0, 39.0) - 30.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(47.0, 47.0, 47.33) - 33.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(54.0, 59.0, 55.0) - 48.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(24.0, 0.0, 18.0) - 24.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(20.0, 20.0, 0.0) - 20.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(0.0, 0.0, 39.0) - 0.0) < 1e-9);
    assert(fabs(gb_physics_top_border_y(NAN, -4.0, NAN) - 0.0) < 1e-9);
}

static void fill_rgba_rect(uint8_t *buf, int stride, int x0, int y0, int w, int h, uint8_t alpha) {
    for (int y = y0; y < y0 + h; y++) {
        uint8_t *row = buf + (size_t)y * (size_t)stride;
        for (int x = x0; x < x0 + w; x++) {
            row[x * 4 + 0] = 200;
            row[x * 4 + 1] = 120;
            row[x * 4 + 2] = 240;
            row[x * 4 + 3] = alpha;
        }
    }
}

static void test_mini_icon_rect_extraction(void) {
    const int w = 180;
    const int h = 180;
    const int stride = w * 4;
    uint8_t *buf = calloc((size_t)h * (size_t)stride, 1);
    assert(buf != NULL);

    GBPixelRect rects[4];

    // 1. Completely transparent buffer -> 0
    assert(gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, rects) == 0);

    // 2. Populated 2x2 cluster with transparent gutters -> 4 tight rects (+1px AA margin)
    fill_rgba_rect(buf, stride, 10, 12, 72, 72, 255);
    fill_rgba_rect(buf, stride, 98, 12, 72, 72, 255);
    fill_rgba_rect(buf, stride, 10, 98, 72, 72, 255);
    fill_rgba_rect(buf, stride, 98, 98, 72, 72, 255);
    size_t n = gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, rects);
    assert(n == 4);
    assert(rects[0].valid && rects[0].x == 9 && rects[0].y == 11 &&
           rects[0].width == 74 && rects[0].height == 74);
    assert(rects[1].valid && rects[1].x == 97 && rects[1].y == 11 &&
           rects[1].width == 74 && rects[1].height == 74);
    assert(rects[2].valid && rects[2].x == 9 && rects[2].y == 97 &&
           rects[2].width == 74 && rects[2].height == 74);
    assert(rects[3].valid && rects[3].x == 97 && rects[3].y == 97 &&
           rects[3].width == 74 && rects[3].height == 74);

    // 3. Only top 2 mini-icons populated -> 2 rects
    memset(buf, 0, (size_t)h * (size_t)stride);
    fill_rgba_rect(buf, stride, 10, 12, 72, 72, 255);
    fill_rgba_rect(buf, stride, 98, 12, 72, 72, 255);
    n = gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, rects);
    assert(n == 2);
    assert(rects[0].valid && rects[1].valid && !rects[2].valid && !rects[3].valid);

    // 4. Only 1 mini-icon populated -> 1 rect
    memset(buf, 0, (size_t)h * (size_t)stride);
    fill_rgba_rect(buf, stride, 98, 98, 72, 72, 255);
    n = gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, rects);
    assert(n == 1);
    assert(rects[0].valid && rects[0].x == 97 && rects[0].y == 97);

    // 5. Fully opaque solid buffer (no transparent gutters) -> 0
    fill_rgba_rect(buf, stride, 0, 0, w, h, 255);
    assert(gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, rects) == 0);

    // 6. Invalid inputs -> 0
    assert(gb_extract_mini_icon_rects_rgba(NULL, w, h, stride, 24, rects) == 0);
    assert(gb_extract_mini_icon_rects_rgba(buf, 12, h, 12 * 4, 24, rects) == 0);
    assert(gb_extract_mini_icon_rects_rgba(buf, w, 12, stride, 24, rects) == 0);
    assert(gb_extract_mini_icon_rects_rgba(buf, w, h, stride - 4, 24, rects) == 0);
    assert(gb_extract_mini_icon_rects_rgba(buf, w, h, stride, 24, NULL) == 0);

    free(buf);
}

static void test_library_extra_icon_size(void) {
    // Normal extra count fits at base_mini_size (~26pt)
    double s1 = gb_library_extra_icon_size(414.0, 850.0, 60000.0, 60, 26.0);
    assert(fabs(s1 - 26.0) < 1e-9);

    // Large extra count shrinks smoothly into [16.0, 26.0)
    double s2 = gb_library_extra_icon_size(414.0, 850.0, 60000.0, 240, 26.0);
    assert(s2 >= 16.0 && s2 < 26.0);

    // Extreme count floors at 16.0
    double s3 = gb_library_extra_icon_size(414.0, 850.0, 60000.0, 2000, 26.0);
    assert(fabs(s3 - 16.0) < 1e-9);

    // Occupied area >= target area floors at 16.0
    double s4 = gb_library_extra_icon_size(414.0, 850.0, 300000.0, 20, 26.0);
    assert(fabs(s4 - 16.0) < 1e-9);

    // Zero/invalid inputs return safe defaults
    assert(fabs(gb_library_extra_icon_size(414.0, 850.0, 0.0, 0, 26.0) - 26.0) < 1e-9);
    assert(fabs(gb_library_extra_icon_size(0.0, 850.0, 0.0, 50, 26.0) - 26.0) < 1e-9);
    assert(fabs(gb_library_extra_icon_size(NAN, 850.0, NAN, 50, 0.0) - 26.0) < 1e-9);
}

static void test_touch_force_and_blast_scaling(void) {
    // 3D Touch pressure scales monotonically from 1.15 to 3.30.
    double f_low = gb_touch_force_scale(0.5, 6.667, 0.0, 20.0);
    double f_mid = gb_touch_force_scale(3.3335, 6.667, 0.0, 20.0);
    double f_high = gb_touch_force_scale(6.667, 6.667, 0.0, 20.0);
    assert(f_low > 1.15 && f_mid > f_low && f_high > f_mid);
    assert(fabs(f_high - 3.30) < 1e-6);

    // Non-3D-Touch starts responsive (> 1.25x), ramps smoothly over 0.85s hold, and gains pad radius boost.
    double n0 = gb_touch_force_scale(0.0, 0.0, 0.0, 18.0);
    double n_half = gb_touch_force_scale(0.0, 0.0, 0.425, 18.0);
    double n_full = gb_touch_force_scale(0.0, 0.0, 1.0, 18.0);
    double n_wide = gb_touch_force_scale(0.0, 0.0, 1.0, 54.0);
    assert(n0 >= 1.25 && n_half > n0 && n_full > n_half && n_wide > n_full);
    assert(fabs(n_wide - 3.00) < 1e-6);

    // Blast scaling for 3D Touch and non-3D-Touch.
    double b_3d_light = gb_touch_blast_scale(1.0, 6.667, 20.0);
    double b_3d_firm = gb_touch_blast_scale(6.667, 6.667, 20.0);
    assert(b_3d_light > 1.15 && fabs(b_3d_firm - 2.60) < 1e-6);

    double b_flat = gb_touch_blast_scale(0.0, 0.0, 18.0);
    double b_pad = gb_touch_blast_scale(0.0, 0.0, 54.0);
    assert(fabs(b_flat - 1.35) < 1e-6 && fabs(b_pad - 1.80) < 1e-6);
}

int main(void) {
    test_defaults_and_clamping();
    test_os_version_support();
    test_3d_touch_helpers();
    test_status_bar_hit_band();
    test_physics_top_border_y();
    test_mini_icon_rect_extraction();
    test_library_extra_icon_size();
    test_touch_force_and_blast_scaling();
    printf("GravityConfigTests passed\n");
    return 0;
}
