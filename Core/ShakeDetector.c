#include "ShakeDetector.h"

#include <math.h>
#include <stddef.h>
#include <string.h>

static const double kGBAccelScale = 0.65;
static const double kGBCooldownSec = 0.85;
static const double kGBMaxSampleGapSec = 0.35;
static const double kGBSettleTimeoutSec = 0.22;
static const double kGBShakeWindowTimeoutSec = 2.0;

void gb_shake_detector_init(GBShakeDetector *detector) {
    if (!detector) return;
    bool include_z = false;
    memset(detector, 0, sizeof(*detector));
    detector->include_z = include_z;
    detector->last_sample_time = -10.0;
    detector->last_trigger_time = -10.0;
}

void gb_shake_detector_reset(GBShakeDetector *detector) {
    if (!detector) return;
    bool include_z = detector->include_z;
    double preserved_trigger = detector->last_trigger_time;
    gb_shake_detector_init(detector);
    detector->include_z = include_z;
    detector->last_trigger_time = preserved_trigger;
}

void gb_shake_detector_set_include_z(GBShakeDetector *detector, bool include_z) {
    if (!detector) return;
    detector->include_z = include_z;
}

bool gb_shake_detector_push_sample(GBShakeDetector *detector,
                                   double ax,
                                   double ay,
                                   double az,
                                   double timestamp_sec,
                                   GBShakeSensitivity sensitivity) {
    if (!detector) return false;
    if (!isfinite(ax) || !isfinite(ay) || !isfinite(az) || !isfinite(timestamp_sec)) {
        return false;
    }

    double sx = ax * kGBAccelScale;
    double sy = ay * kGBAccelScale;
    double sz = detector->include_z ? (az * kGBAccelScale) : 0.0;
    double p = sx * sx + sy * sy + sz * sz;
    double raw = 0.5 * p * p;

    if (!detector->initialized ||
        timestamp_sec < detector->last_sample_time ||
        (timestamp_sec - detector->last_sample_time) > kGBMaxSampleGapSec) {
        detector->initialized = true;
        detector->state = 0;
        detector->hp_state[0] = raw;
        detector->hp_state[1] = raw;
        detector->hp_index = 0;
        memset(detector->lp_state, 0, sizeof(detector->lp_state));
        detector->lp_index = 0;
        detector->last_sample_time = timestamp_sec;
        if (timestamp_sec < detector->last_trigger_time) {
            detector->last_trigger_time = -10.0;
        }
        return false;
    }

    detector->last_sample_time = timestamp_sec;

    detector->hp_state[detector->hp_index] = raw;
    double prev_raw = detector->hp_state[detector->hp_index ^ 1];
    double hp = 0.5 * (raw - prev_raw);
    detector->hp_index ^= 1;

    double abs_hp = fabs(hp);
    detector->lp_state[detector->lp_index] = abs_hp;
    detector->lp_index = (detector->lp_index + 1) % 10;

    double lp_sum = 0.0;
    for (int i = 0; i < 10; i++) {
        lp_sum += detector->lp_state[i];
    }
    double lp = lp_sum / 10.0;

    if ((timestamp_sec - detector->last_trigger_time) < kGBCooldownSec) {
        detector->state = 0;
        return false;
    }

    double low_thresh = gb_shake_low_threshold_for_sensitivity(sensitivity);
    double high_thresh = gb_shake_threshold_for_sensitivity(sensitivity);
    double level = (detector->state == 3 || detector->state == 4) ? abs_hp : lp;

    switch (detector->state) {
        case 0:
            if (level < low_thresh) {
                detector->state = 1;
            }
            break;
        case 1:
            if (level > low_thresh) {
                detector->shake_start_time = timestamp_sec;
                detector->state = 2;
            }
            break;
        case 2:
            if (level < low_thresh) {
                detector->state = 1;
            } else if (level > high_thresh) {
                detector->high_level_time = timestamp_sec;
                detector->state = 3;
            }
            break;
        case 3:
            if (level < high_thresh && timestamp_sec > detector->high_level_time) {
                detector->low_end_time = timestamp_sec;
                detector->state = 4;
            }
            break;
        case 4:
            if (level < low_thresh || (timestamp_sec - detector->low_end_time) >= kGBSettleTimeoutSec) {
                detector->state = 0;
                memset(detector->lp_state, 0, sizeof(detector->lp_state));
                detector->lp_index = 0;
                detector->last_trigger_time = timestamp_sec;
                return true;
            }
            break;
        default:
            detector->state = 0;
            break;
    }

    if ((detector->state >= 2 && detector->state <= 4) &&
        (timestamp_sec - detector->shake_start_time) > kGBShakeWindowTimeoutSec) {
        detector->state = 0;
    }

    return false;
}
