#include <assert.h>
#include <math.h>
#include <stdio.h>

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

int main(void) {
    test_defaults_and_clamping();
    test_os_version_support();
    test_3d_touch_helpers();
    test_status_bar_hit_band();
    test_physics_top_border_y();
    printf("GravityConfigTests passed\n");
    return 0;
}
