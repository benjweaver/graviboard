#ifndef GRAVIBOARD_SHAKE_DETECTOR_H
#define GRAVIBOARD_SHAKE_DETECTOR_H

#include <stdbool.h>

#include "GravityConfig.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    bool initialized;
    bool include_z;
    int state;
    double hp_state[2];
    int hp_index;
    double lp_state[10];
    int lp_index;
    double shake_start_time;
    double high_level_time;
    double low_end_time;
    double last_sample_time;
    double last_trigger_time;
} GBShakeDetector;

void gb_shake_detector_init(GBShakeDetector *detector);
void gb_shake_detector_reset(GBShakeDetector *detector);
void gb_shake_detector_set_include_z(GBShakeDetector *detector, bool include_z);

// Feeds raw acceleration (in g, including gravity) at `timestamp_sec` using the
// UIMotionEvent energy + high-pass/low-pass + 6-state machine.
bool gb_shake_detector_push_sample(GBShakeDetector *detector,
                                   double ax,
                                   double ay,
                                   double az,
                                   double timestamp_sec,
                                   GBShakeSensitivity sensitivity);

#ifdef __cplusplus
}
#endif

#endif
