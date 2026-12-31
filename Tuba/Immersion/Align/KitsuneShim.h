// Minimal C wrapper around ONNX Runtime for the Kitsune timing model.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct KitsuneSession KitsuneSession;

// Returns NULL and fills `error` on failure.
KitsuneSession *kitsune_open(const char *model_path, int threads, char *error, int error_size);
void kitsune_close(KitsuneSession *session);

// `features` holds 80 * frames floats (mel bin, then time), of which `valid` frames
// are speech. Writes one token id per output frame and returns the count, or -1.
int kitsune_run(KitsuneSession *session, float *features, int frames, int valid,
                int64_t *ids, int capacity, char *error, int error_size);

#ifdef __cplusplus
}
#endif
