#ifndef SING_NET_H
#define SING_NET_H
#include <stddef.h>
/* Tells the singer from the music: two small networks (Spleeter's 2 stems, Deezer, MIT licence). */
typedef struct SingNet SingNet;
#define SING_BINS 1024
/* NULL when the file isn't there or isn't what it should be. */
/* `size` 0: all of the file. Otherwise that much of it from `offset` on, as in an app's package. */
SingNet *sing_net_open(const char *path, long offset, long size);
void sing_net_close(SingNet *net);
/* `in`: [frames][SING_BINS][2] magnitudes, frames a multiple of 64. `mask`: the same shape, how much of it is
 * the singer, 0 to 1. `hurry` takes twice the memory (about 35 MB) for half the time. Returns 0, or -1 without
 * memory. One caller at a time. */
int sing_net_run(SingNet *net, const float *in, float *mask, int frames, int hurry);
#endif
