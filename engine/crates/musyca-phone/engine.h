#ifndef MUSYCA_ENGINE_H
#define MUSYCA_ENGINE_H
#include <stdint.h>
/// How loud the singer is, for everything that plays on this device.
#include "../../mse/native/sing.h"
typedef void (*YMCallback)(uint64_t token, const char *json);
void ym_open(const char *cache, YMCallback callback);
void ym_load(uint64_t token, const char *video);
/// Prepares the song that probably follows. NULL only starts the engine.
void ym_next(const char *video);
void ym_play(uint64_t token);
void ym_pause(uint64_t token);
void ym_seek(uint64_t token, int64_t milliseconds);
void ym_stop(uint64_t token);
#endif
