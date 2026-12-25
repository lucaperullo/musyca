#ifndef SING_H
#define SING_H
#include <stdint.h>
/* The singer's volume, for a song that plays. A thread works a few seconds ahead of the music and finds out
 * what the singer sings; where the sound goes out, that much of it is taken away again. The music itself is
 * never remade, so at full volume every sample is the original one. */
typedef struct Sing Sing;
/* The song's own sound from `start` seconds on, 16 bit and two channels, `*rate` set. Returns the frames there
 * are, which begin exactly there; fewer than asked for, or 0, when the rest hasn't arrived. It runs on Sing's thread. */
typedef int (*SingFetch)(void *user, double start, double seconds, int *rate, int16_t *out, int room);

/* Where sing.bin is, for all of them. Without it the singer stays. */
void sing_model(const char *path);
/* The same inside a larger file */
void sing_model_in(const char *path, long offset, long size);
int sing_possible(void);
/* Of the listener: how much of the singer is heard, 1 all, 0 as little as possible. The change is smooth. `ready`
 * gets going before the volume is touched, as when the lyrics are open. For everything this process plays. */
void sing_set(float level, int ready);
float sing_get(void);
/* 0 not at work, 1 getting ready, 2 the singer can be turned down right now, -1 this song can't */
int sing_state(void);

Sing *sing_create(SingFetch fetch, void *user);
/* Waits until a fetch that runs has returned. Never from inside a fetch. */
void sing_destroy(Sing *s);
/* Another song. Waits until a fetch that runs has returned. `end` is its length in seconds or 0. */
void sing_song(Sing *s, double end);
/* The length became known. */
void sing_ends(Sing *s, double end);
/* The player starts from another place: with the singer turned down, the next sing_voice waits a moment for what
 * belongs there, so that nobody hears the singer first. sing_go ends such a wait. */
void sing_seek(Sing *s);
void sing_go(Sing *s);
/* Where the sound goes into the player's buffer: `voice` gets what belongs to the singer in these frames of
 * `pcm`, which begin at `at` seconds. Zeros when that isn't known. */
void sing_voice(Sing *s, double at, int rate, int ch, const int16_t *pcm, int16_t *voice, int frames);
/* Where it leaves for the speaker: takes the singer away as far as the volume says. `gone` is the player's own
 * note of how much it was at the last frame, 0 to begin with. */
void sing_mix(float *gone, int16_t *pcm, const int16_t *voice, int frames, int ch, int rate);
void sing_mix_float(float *gone, float *const *pcm, const int16_t *voice, int frames, int ch, int rate);

/* A song in a file, read beside the player that plays it (FFmpeg). The rate is the file's own. */
typedef struct SingFile SingFile;
SingFile *sing_file_open(const char *path);
void sing_file_close(SingFile *f);
/* In seconds, 0 when the file doesn't say */
double sing_file_length(SingFile *f);
int sing_file_fetch(void *file, double start, double seconds, int *rate, int16_t *out, int room);
#endif
