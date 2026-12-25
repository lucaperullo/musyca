#include "sing_net.h"
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif
#ifndef _WIN32
#include <sys/mman.h>
#include <unistd.h>
#endif

/* Channels last, two empty pixels around every map, outputs in panels of 16. Every layer, down or up, is a
 * product of short runs of input with 8-bit weights that become floats a piece at a time, while they are used.
 *
 * Phones have little memory to spare. So the weights are not read but mapped: the system can drop them at any time.
 * What a run needs goes back to the system at once, not to malloc, which would keep it. */
#define P 16
#define MARGIN 2
#define DOWN 6
#define KERNEL_MAX (5 * 512)
#define STRIP 16 /* rows made at a time */

typedef float V __attribute__((vector_size(32), aligned(4)));
typedef struct { int in, out; const float *scale, *bias, *mul, *add; const int8_t *w[4]; } Layer;
typedef struct { Layer down[DOWN], up[DOWN]; const float *last; } Half;
struct SingNet { uint8_t *bytes; void *mapped; size_t length; Half half[2]; };
typedef struct { float *p; int h, w, c; } Map;

static const int CH[DOWN + 1] = {2, 16, 32, 64, 128, 256, 512};
static int panels(int c) { return (c + P - 1) / P; }

/* Zeros */
static void *lend(size_t size)
{
#ifdef _WIN32
    return calloc(size, 1);
#else
    void *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    return p == MAP_FAILED ? NULL : p;
#endif
}
static void give(void *p, size_t size)
{
#ifdef _WIN32
    (void)size;
    free(p);
#else
    if (p) munmap(p, size);
#endif
}

static const uint8_t *layer(Layer *l, const uint8_t *at, int in, int out, int up)
{
    int n = panels(out) * P;
    l->in = in; l->out = out;
    l->scale = (const float *)at; l->bias = l->scale + n; l->mul = l->bias + n; l->add = l->mul + n;
    at = (const uint8_t *)(l->add + n);
    for (int k = 0; k < (up ? 4 : 1); k++) {
        int runs = up ? (k & 2 ? 2 : 3) * (k & 1 ? 2 : 3) : 25;
        l->w[k] = (const int8_t *)at;
        at += (size_t)runs * in * n;
    }
    /* What follows is read as floats. */
    return at;
}

SingNet *sing_net_open(const char *path, long offset, long size)
{
    FILE *f = path ? fopen(path, "rb") : NULL;
    SingNet *net = NULL;
    uint32_t head[3];
    if (!f) return NULL;
    if (!size && !fseek(f, 0, SEEK_END)) size = ftell(f) - offset;
    if (size < 1000000 || size > 64000000 || fseek(f, offset, SEEK_SET)) goto done;
    net = calloc(1, sizeof(*net));
    if (!net) goto bad;
#ifndef _WIN32
    if (offset % 4 == 0) {
        long skip = offset % sysconf(_SC_PAGESIZE);
        net->length = (size_t)(skip + size);
        net->mapped = mmap(NULL, net->length, PROT_READ, MAP_PRIVATE, fileno(f), offset - skip);
        if (net->mapped == MAP_FAILED) net->mapped = NULL; else net->bytes = (uint8_t *)net->mapped + skip;
    }
#endif
    if (!net->bytes && (!(net->bytes = malloc((size_t)size + 16)) || fread(net->bytes, 1, (size_t)size, f) != (size_t)size)) goto bad;
    memcpy(head, net->bytes, 12);
    if (memcmp(head, "SING", 4) || head[1] != 1 || head[2] != 2) goto bad;
    const uint8_t *at = net->bytes + 12;
    for (int n = 0; n < 2; n++) {
        Half *h = &net->half[n];
        for (int k = 0; k < DOWN; k++) at = layer(&h->down[k], at, CH[k], CH[k + 1], 0);
        for (int k = 0; k < DOWN; k++) at = layer(&h->up[k], at, k ? CH[DOWN - k] * 2 : CH[DOWN], k == DOWN - 1 ? 1 : CH[DOWN - 1 - k], 1);
        h->last = (const float *)at;
        at += (2 * 16 + 2) * sizeof(float);
    }
    if (at != net->bytes + size) goto bad;
    goto done;
bad:
    sing_net_close(net);
    net = NULL;
done:
    fclose(f);
    return net;
}

void sing_net_close(SingNet *net)
{
    if (!net) return;
    if (net->mapped) give(net->mapped, net->length); else free(net->bytes);
    free(net);
}

static size_t map_size(const Map *m) { return (size_t)(m->h + 2 * MARGIN) * (m->w + 2 * MARGIN) * m->c * sizeof(float); }
static Map map(int h, int w, int c)
{
    Map m = {NULL, h, w, c};
    m.p = lend(map_size(&m));
    return m;
}
static void unmap(Map *m) { give(m->p, map_size(m)); m->p = NULL; }
static inline float *px(const Map *m, int y, int x) { return m->p + ((size_t)(y + MARGIN) * (m->w + 2 * MARGIN) + x + MARGIN) * m->c; }

/* sum[row][16] += run[row][k] * w[k][16], for up to 4 output pixels whose runs are `step` floats apart */
#define KERNEL(NAME, ATTR)                                                                                             \
    ATTR static void NAME(float *sum, const float *run, long step, const float *w, int n, int rows)                    \
    {                                                                                                                  \
        if (rows == 4) {                                                                                               \
            V a0 = ((V *)sum)[0], a1 = ((V *)sum)[1], b0 = ((V *)sum)[2], b1 = ((V *)sum)[3];                          \
            V c0 = ((V *)sum)[4], c1 = ((V *)sum)[5], d0 = ((V *)sum)[6], d1 = ((V *)sum)[7];                          \
            const float *r1 = run + step, *r2 = r1 + step, *r3 = r2 + step;                                            \
            for (int k = 0; k < n; k++, w += P) {                                                                      \
                V x = ((V *)w)[0], y = ((V *)w)[1];                                                                    \
                a0 += x * run[k]; a1 += y * run[k]; b0 += x * r1[k]; b1 += y * r1[k];                                  \
                c0 += x * r2[k]; c1 += y * r2[k]; d0 += x * r3[k]; d1 += y * r3[k];                                    \
            }                                                                                                          \
            ((V *)sum)[0] = a0; ((V *)sum)[1] = a1; ((V *)sum)[2] = b0; ((V *)sum)[3] = b1;                            \
            ((V *)sum)[4] = c0; ((V *)sum)[5] = c1; ((V *)sum)[6] = d0; ((V *)sum)[7] = d1;                            \
        } else                                                                                                         \
            for (int r = 0; r < rows; r++) {                                                                           \
                V a = ((V *)sum)[2 * r], b = ((V *)sum)[2 * r + 1];                                                    \
                const float *in = run + r * step, *q = w;                                                              \
                for (int k = 0; k < n; k++, q += P) { a += ((V *)q)[0] * in[k]; b += ((V *)q)[1] * in[k]; }            \
                ((V *)sum)[2 * r] = a; ((V *)sum)[2 * r + 1] = b;                                                      \
            }                                                                                                          \
    }
typedef void (*Kernel)(float *, const float *, long, const float *, int, int);
KERNEL(kernel_plain, )
#if defined(__x86_64__)
KERNEL(kernel_wide, __attribute__((target("avx2,fma"))))
#include <cpuid.h>
static int wide(void)
{
    unsigned a, b, c, d, low, high;
    if (!__get_cpuid(1, &a, &b, &c, &d) || !(c & bit_FMA) || !(c & bit_OSXSAVE)) return 0;
    __asm__("xgetbv" : "=a"(low), "=d"(high) : "c"(0));
    return (low & 6) == 6 && __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & bit_AVX2);
}
static Kernel kernel(void) { return wide() ? kernel_wide : kernel_plain; }
#else
static Kernel kernel(void) { return kernel_plain; }
#endif

static void floats(float *to, const int8_t *w, const float *scale, int n)
{
    for (int k = 0; k < n; k++, w += P, to += P)
        for (int i = 0; i < P; i++) to[i] = (float)w[i] * scale[i];
}

/* One panel of outputs. Pixel (y,x) of `sum` hears `rows` runs of `len` floats, the first at in(y*sy+oy, x*sx+ox). */
typedef struct { float *weights, *sum; } Scratch;
static void product(Kernel go, const Map *in, const int8_t *w, const float *scale, int rows, int cols, int sy, int oy, int sx, int ox,
                    int h, int wide, float *sum, float *weights)
{
    int len = cols * in->c;
    long step = (long)sx * in->c;
    for (int r = 0; r < rows; r++) {
        floats(weights, w + (size_t)r * len * P, scale, len);
        for (int y = 0; y < h; y++) {
            float *s = sum + (size_t)y * wide * P;
            const float *run = px(in, y * sy + oy + r, ox);
            for (int x = 0; x < wide; x += 4)
                go(s + (size_t)x * P, run + (size_t)x * step, step, weights, len, wide - x < 4 ? wide - x : 4);
        }
    }
}

/* The next smaller map. `raw` is what the way up hears as well; `next` goes on down. */
static int go_down(Kernel go, const Layer *l, const Map *in, Map *raw, Map *next, int last, Scratch *s)
{
    int h = in->h / 2, w = in->w / 2;
    *raw = map(h, w, l->out);
    *next = last ? *raw : map(h, w, l->out);
    if (!raw->p || !next->p) return -1;
    for (int p = 0; p < panels(l->out); p++) {
        const float *a = l->mul + p * P, *b = l->add + p * P;
        for (int top = 0; top < h; top += STRIP) {
            int some = h - top < STRIP ? h - top : STRIP;
            for (long i = 0, n = (long)some * w; i < n; i++) memcpy(s->sum + i * P, l->bias + p * P, P * sizeof(float));
            product(go, in, l->w[0] + (size_t)p * 25 * l->in * P, l->scale + p * P, 5, 5, 2, 2 * top - 1, 2, -1, some, w, s->sum, s->weights);
            for (int y = top; y < top + some; y++)
                for (int x = 0; x < w; x++) {
                    const float *v = s->sum + ((size_t)(y - top) * w + x) * P;
                    memcpy(px(raw, y, x) + p * P, v, P * sizeof(float));
                    if (last) continue;
                    float *to = px(next, y, x) + p * P;
                    for (int i = 0; i < P; i++) { float q = v[i] * a[i] + b[i]; to[i] = q > 0 ? q : .2f * q; }
                }
        }
    }
    return 0;
}

/* The next larger map, beside what the way down left at that size. */
static int go_up(Kernel go, const Layer *l, const Map *in, const Map *side, Map *out, Scratch *s)
{
    int h = in->h * 2, w = in->w * 2, first = side ? side->c : 0;
    *out = map(h, w, first + l->out);
    if (!out->p) return -1;
    for (int p = 0; p < panels(l->out); p++) {
        int c = l->out - p * P < P ? l->out - p * P : P;
        const float *a = l->mul + p * P, *b = l->add + p * P, *bias = l->bias + p * P;
        for (int k = 0; k < 4; k++) {
            /* Row Y of the full product is y+1 here: odd rows of the result hear the even weights. */
            int py = k >> 1, qx = k & 1, rows = py ? 2 : 3, cols = qx ? 2 : 3, y0 = !py, x0 = !qx;
            for (int top = 0; top < in->h; top += STRIP) {
                int some = in->h - top < STRIP ? in->h - top : STRIP;
                memset(s->sum, 0, (size_t)some * in->w * P * sizeof(float));
                product(go, in, l->w[k] + (size_t)p * rows * cols * l->in * P, l->scale + p * P, rows, cols, 1,
                        top + (y0 + 1 - py) / 2 - (rows - 1), 1, (x0 + 1 - qx) / 2 - (cols - 1), some, in->w, s->sum, s->weights);
                for (int y = top; y < top + some; y++)
                    for (int x = 0; x < in->w; x++) {
                        const float *v = s->sum + ((size_t)(y - top) * in->w + x) * P;
                        float *to = px(out, 2 * y + y0, 2 * x + x0) + first + p * P;
                        for (int i = 0; i < c; i++) { float q = v[i] + bias[i]; to[i] = (q > 0 ? q : 0) * a[i] + b[i]; }
                    }
            }
        }
    }
    if (side)
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) memcpy(px(out, y, x), px(side, y, x), (size_t)first * sizeof(float));
    return 0;
}

static int run_half(const Half *net, const float *in, float *out, int frames)
{
    Kernel go = kernel();
    Map at = map(frames, SING_BINS, 2), raw[DOWN] = {{0}}, next = {0};
    Scratch s = {malloc((size_t)KERNEL_MAX * P * sizeof(float) * 2), malloc((size_t)STRIP * SING_BINS / 2 * P * sizeof(float))};
    int err = -1;
    if (!at.p || !s.weights || !s.sum) goto done;
    for (int y = 0; y < frames; y++) memcpy(px(&at, y, 0), in + (size_t)y * SING_BINS * 2, SING_BINS * 2 * sizeof(float));
    for (int k = 0; k < DOWN; k++) {
        int bad = go_down(go, &net->down[k], &at, &raw[k], &next, k == DOWN - 1, &s);
        unmap(&at);
        at = next;
        if (bad) { if (k == DOWN - 1) at.p = NULL; goto done; }
    }
    raw[DOWN - 1].p = NULL;
    for (int k = 0; k < DOWN; k++) {
        const Map *side = k < DOWN - 1 ? &raw[DOWN - 2 - k] : NULL;
        int bad = go_up(go, &net->up[k], &at, side, &next, &s);
        unmap(&at);
        at = next;
        if (side) unmap(&raw[DOWN - 2 - k]);
        if (bad) goto done;
    }
    /* 4 x 4 weights, two apart, three pixels of nothing around: rows and columns that aren't there are left out. */
    for (int c = 0; c < 2; c++) {
        const float *w = net->last + c * 16;
        float bias = net->last[32 + c];
        for (int y = 0; y < frames; y++) {
            float line[SING_BINS];
            for (int x = 0; x < SING_BINS; x++) line[x] = bias;
            for (int i = 0; i < 4; i++) {
                int from = y - 3 + 2 * i;
                if (from < 0 || from >= frames) continue;
                const float *r = px(&at, from, 0);
                for (int j = 0; j < 4; j++) {
                    int off = 2 * j - 3, a = off < 0 ? -off : 0, b = off > 0 ? SING_BINS - off : SING_BINS;
                    float v = w[i * 4 + j];
                    for (int x = a; x < b; x++) line[x] += v * r[x + off];
                }
            }
            for (int x = 0; x < SING_BINS; x++) out[((size_t)y * SING_BINS + x) * 2 + c] = 1.f / (1.f + expf(-line[x]));
        }
    }
    err = 0;
done:
    unmap(&at);
    for (int k = 0; k < DOWN; k++) unmap(&raw[k]);
    free(s.weights);
    free(s.sum);
    return err;
}

typedef struct { const Half *net; const float *in; float *out; int frames, err; } Job;
static void *job(void *arg) { Job *j = arg; j->err = run_half(j->net, j->in, j->out, j->frames); return NULL; }

int sing_net_run(SingNet *net, const float *in, float *mask, int frames, int hurry)
{
    size_t n = (size_t)frames * SING_BINS * 2;
    float *music = lend(n * sizeof(float));
    Job a = {&net->half[0], in, mask, frames, -1}, b = {&net->half[1], in, music, frames, -1};
    pthread_t th;
    if (!music) return -1;
    pthread_attr_t like;
    pthread_attr_init(&like);
#ifdef __APPLE__
    pthread_attr_set_qos_class_np(&like, qos_class_self(), 0); /* as urgent as the caller */
#endif
    /* Both at once is sooner, one after the other needs half the memory. */
    int two = hurry && pthread_create(&th, &like, job, &b) == 0;
    pthread_attr_destroy(&like);
    job(&a);
    if (two) pthread_join(th, NULL); else job(&b);
    if (!a.err && !b.err)
        for (size_t i = 0; i < n; i++) {
            float v = mask[i] * sqrtf(mask[i]), m = music[i] * sqrtf(music[i]);
            mask[i] = (v + 1e-12f) / (v + m + 2e-12f);
        }
    give(music, n * sizeof(float));
    return a.err || b.err ? -1 : 0;
}
