// The audio ring of Driftglass: the one function of dg_audio_ring.h that is not inline.
// Written for Driftglass (Packages/SceneHostKit).
#include "dg_audio_ring.h"

#include <time.h>

uint64_t dg_ar_now_ns(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}
