#include <assert.h>
#include <math.h>
#include <stdio.h>

#include "../Core/ShakeDetector.h"

static void test_stationary_gravity_never_triggers(void) {
    GBShakeDetector det;
    gb_shake_detector_init(&det);

    for (int i = 0; i < 150; i++) {
        assert(!gb_shake_detector_push_sample(&det, 0.0, -1.0, 0.0, i * 0.02,
                                              GBShakeSensitivityLight));
    }
}

static void test_smooth_rotation_and_z_desk_tap_never_trigger(void) {
    GBShakeDetector det;
    gb_shake_detector_init(&det);

    double t = 0.0;
    // Warm up in rest state
    for (int i = 0; i < 20; i++, t += 0.02) {
        assert(!gb_shake_detector_push_sample(&det, 0.0, -1.0, 0.0, t, GBShakeSensitivityLight));
    }

    // Smooth 90-degree phone rotation over 0.5s
    for (int i = 0; i <= 25; i++, t += 0.02) {
        double theta = (M_PI * 0.5) * ((double)i / 25.0);
        assert(!gb_shake_detector_push_sample(&det, sin(theta), -cos(theta), 0.0, t,
                                              GBShakeSensitivityLight));
    }

    // Vertical Z-axis desk tap on iPhone (include_z = false)
    for (int i = 0; i < 20; i++, t += 0.02) {
        double az = (i == 5 || i == 6) ? 3.5 : 0.0;
        assert(!gb_shake_detector_push_sample(&det, 0.0, -1.0, az, t, GBShakeSensitivityLight));
    }
}

static bool simulate_wrist_shake(GBShakeDetector *det,
                                 double *t_io,
                                 double amp_g,
                                 GBShakeSensitivity sensitivity) {
    double t = *t_io;
    bool triggered = false;
    // Idle warm-up so state machine reaches state 1
    for (int i = 0; i < 15; i++, t += 0.02) {
        if (gb_shake_detector_push_sample(det, 0.0, -1.0, 0.0, t, sensitivity)) {
            triggered = true;
        }
    }
    // 0.44s side-to-side shake at 5 Hz
    for (int i = 0; i < 22; i++, t += 0.02) {
        double ax = amp_g * sin(2.0 * M_PI * 5.0 * (i * 0.02));
        if (gb_shake_detector_push_sample(det, ax, -1.0, 0.0, t, sensitivity)) {
            triggered = true;
        }
    }
    // Settle back to rest for 0.36s
    for (int i = 0; i < 18; i++, t += 0.02) {
        if (gb_shake_detector_push_sample(det, 0.0, -1.0, 0.0, t, sensitivity)) {
            triggered = true;
        }
    }
    *t_io = t;
    return triggered;
}

static void test_wrist_shake_triggers_reliably_and_cooldown_holds(void) {
    GBShakeDetector det;
    gb_shake_detector_init(&det);

    double t = 0.0;
    assert(simulate_wrist_shake(&det, &t, 2.0, GBShakeSensitivityMedium));

    // Immediate shake inside 0.85s cooldown must NOT trigger
    for (int i = 0; i < 10; i++, t += 0.02) {
        double ax = 2.4 * sin(2.0 * M_PI * 5.0 * (i * 0.02));
        assert(!gb_shake_detector_push_sample(&det, ax, -1.0, 0.0, t, GBShakeSensitivityMedium));
    }

    // After cooldown expires (> 0.85s), shaking again triggers reliably
    t += 1.0;
    assert(simulate_wrist_shake(&det, &t, 2.0, GBShakeSensitivityMedium));
}

static void test_sensitivity_presets_behave_distinctly(void) {
    GBShakeDetector det_light, det_firm;
    gb_shake_detector_init(&det_light);
    gb_shake_detector_init(&det_firm);

    double t1 = 0.0, t2 = 0.0;
    // Gentle flick (1.45g) triggers Light but not Firm
    assert(simulate_wrist_shake(&det_light, &t1, 1.45, GBShakeSensitivityLight));
    assert(!simulate_wrist_shake(&det_firm, &t2, 1.45, GBShakeSensitivityFirm));

    // Hard shake (2.8g) triggers Firm
    t2 += 1.0;
    assert(simulate_wrist_shake(&det_firm, &t2, 2.8, GBShakeSensitivityFirm));

    assert(gb_shake_threshold_for_sensitivity(GBShakeSensitivityLight) <
           gb_shake_threshold_for_sensitivity(GBShakeSensitivityMedium));
    assert(gb_shake_threshold_for_sensitivity(GBShakeSensitivityMedium) <
           gb_shake_threshold_for_sensitivity(GBShakeSensitivityFirm));
    assert(gb_shake_low_threshold_for_sensitivity(GBShakeSensitivityLight) <
           gb_shake_low_threshold_for_sensitivity(GBShakeSensitivityMedium));
    assert(gb_shake_low_threshold_for_sensitivity(GBShakeSensitivityMedium) <
           gb_shake_low_threshold_for_sensitivity(GBShakeSensitivityFirm));
}

int main(void) {
    test_stationary_gravity_never_triggers();
    test_smooth_rotation_and_z_desk_tap_never_trigger();
    test_wrist_shake_triggers_reliably_and_cooldown_holds();
    test_sensitivity_presets_behave_distinctly();
    printf("ShakeDetectorTests passed\n");
    return 0;
}
