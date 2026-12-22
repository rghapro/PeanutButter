#ifndef CRUBBERBAND_H
#define CRUBBERBAND_H

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef bool (*rubberband_progress_fn)(
    void *context,
    size_t completedInputFrames,
    size_t totalInputFrames
);

bool rubberband_r3_process_exact(
    const float * const *inputs,
    size_t inputFrames,
    float * const *outputs,
    size_t outputFrames,
    int channels,
    double sampleRate,
    double semitones,
    double formantSemitones,
    bool preserveFormants
);

bool rubberband_r3_process_exact_with_progress(
    const float * const *inputs,
    size_t inputFrames,
    float * const *outputs,
    size_t outputFrames,
    int channels,
    double sampleRate,
    double semitones,
    double formantSemitones,
    bool preserveFormants,
    rubberband_progress_fn progressCallback,
    void *progressContext
);

#ifdef __cplusplus
}
#endif

#endif
