#include "sing.h"
#include "sing_net.h"
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif

/* A piece: CORE frames are kept, PAD on either side only help to judge them. */
#define CORE 128
#define PAD 32
#define PIECE (CORE + 2 * PAD)
/* Frames more than a piece needs, in case it has to be moved a little */
#define SLACK 128
#define AHEAD_S 9.0
#define KEEP_S 14.0
#define FADE_S 0.09
/* The model leaves memory this long after it was last needed. */
#define REST_S 45

static pthread_mutex_t model_mu = PTHREAD_MUTEX_INITIALIZER;
static char *model_path;
static long model_offset, model_size;
static SingNet *model_net;
static int model_users, model_bad;
/* What the listener wants, in thousandths, and how the song that plays is doing */
static atomic_int wanted = 1000, wanted_ready, doing;
static int asked(void) { return atomic_load(&wanted) < 995 || atomic_load(&wanted_ready); }

typedef struct { float re, im; } C;

struct Sing {
    pthread_mutex_t mu;
    pthread_cond_t cv;
    pthread_t th;
    int th_on, stop, failed, holds;
    int told, patient; /* whether `pos` is known; whether the next sing_voice may wait */
    SingFetch fetch;
    void *user;
    double end, pos; /* the song's length; how far it has gone into the buffer */
    unsigned song;
    /* What is known: frames [from, to) of the song, in rings of `room` frames */
    int rate, room;
    int64_t from, to;
    int16_t *mix, *voice;
    /* sing_voice only: whether the last frame had a voice, and how the player's frames lie against ours */
    int joined, shift, sure;
    int64_t next;
};

static double seconds(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

void sing_model(const char *path) { sing_model_in(path, 0, 0); }
void sing_model_in(const char *path, long offset, long size)
{
    pthread_mutex_lock(&model_mu);
    if (path && (!model_path || strcmp(path, model_path))) {
        free(model_path);
        model_path = strdup(path);
        model_offset = offset; model_size = size;
        model_bad = 0;
    }
    pthread_mutex_unlock(&model_mu);
}
int sing_possible(void)
{
    pthread_mutex_lock(&model_mu);
    int yes = model_path && !model_bad;
    pthread_mutex_unlock(&model_mu);
    return yes;
}
static SingNet *model_take(void)
{
    pthread_mutex_lock(&model_mu);
    if (!model_net && model_path && !model_bad) { model_net = sing_net_open(model_path, model_offset, model_size); model_bad = !model_net; }
    if (model_net) model_users++;
    SingNet *net = model_net;
    pthread_mutex_unlock(&model_mu);
    return net;
}
static void model_leave(void)
{
    pthread_mutex_lock(&model_mu);
    if (--model_users == 0) { sing_net_close(model_net); model_net = NULL; }
    pthread_mutex_unlock(&model_mu);
}

/* ---- Both channels as one complex signal, so that one transform does for two */

typedef struct { int n, factors[24], count; C *tw; } Fft;
static int fft_open(Fft *f, int n)
{
    static const int primes[] = {4, 2, 3, 5, 7};
    int left = n;
    f->n = n; f->count = 0;
    for (int i = 0; i < 5; i++) while (left % primes[i] == 0) { f->factors[f->count++] = primes[i]; left /= primes[i]; }
    f->tw = left == 1 ? malloc((size_t)n * sizeof(C)) : NULL;
    if (!f->tw) return -1;
    for (int i = 0; i < n; i++) { double a = -2 * M_PI * i / n; f->tw[i] = (C){(float)cos(a), (float)sin(a)}; }
    return 0;
}
static inline C mul(C a, C b) { return (C){a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re}; }
static void fft_go(const Fft *f, const C *in, C *out, int n, int step, const int *factor)
{
    int p = *factor, m = n / p;
    if (m == 1) for (int q = 0; q < p; q++) out[q] = in[q * step];
    else for (int q = 0; q < p; q++) fft_go(f, in + q * step, out + q * m, m, step * p, factor + 1);
    for (int u = 0; u < m; u++) {
        C t[7];
        t[0] = out[u];
        for (int q = 1; q < p; q++) t[q] = mul(out[u + q * m], f->tw[q * u * step]);
        if (p == 4) {
            C a = {t[0].re + t[2].re, t[0].im + t[2].im}, b = {t[0].re - t[2].re, t[0].im - t[2].im};
            C c = {t[1].re + t[3].re, t[1].im + t[3].im}, d = {t[1].im - t[3].im, t[3].re - t[1].re};
            out[u] = (C){a.re + c.re, a.im + c.im}; out[u + m] = (C){b.re + d.re, b.im + d.im};
            out[u + 2 * m] = (C){a.re - c.re, a.im - c.im}; out[u + 3 * m] = (C){b.re - d.re, b.im - d.im};
        } else if (p == 2) {
            out[u] = (C){t[0].re + t[1].re, t[0].im + t[1].im}; out[u + m] = (C){t[0].re - t[1].re, t[0].im - t[1].im};
        } else
            for (int k = 0; k < p; k++) {
                C s = t[0];
                for (int q = 1; q < p; q++) { C v = mul(t[q], f->tw[(q * k % p) * (f->n / p)]); s.re += v.re; s.im += v.im; }
                out[u + k * m] = s;
            }
    }
}
/* The window that has the model's 4096 samples at 44100 Hz, at this rate, in a length that divides well */
static int window_for(int rate)
{
    int best = 0;
    double want = rate * 1024.0 / 44100.0;
    for (int n = (int)(want * 0.97); n <= want * 1.03 + 1; n++) {
        int left = n;
        for (int p = 2; p < 8; p++) while (left % p == 0) left /= p;
        if (left == 1 && n > 0 && (!best || fabs(n - want) < fabs(best - want))) best = n;
    }
    return best * 4;
}

typedef struct {
    int rate, n, hop;
    Fft fft;
    float *win, *in, *mask, *sum, *weight;
    int16_t *pcm;
    C *a, *b;
    int room, last; /* frames in pcm; windows of the piece before */
} Work;
static void work_free(Work *w)
{
    free(w->fft.tw); free(w->win); free(w->in); free(w->mask); free(w->sum); free(w->weight); free(w->pcm); free(w->a); free(w->b);
    memset(w, 0, sizeof(*w));
}
static int work_for(Work *w, int rate)
{
    if (w->rate == rate) return 0;
    work_free(w);
    int n = window_for(rate);
    if (n < 256 || n > 32768 || fft_open(&w->fft, n)) return -1;
    w->n = n; w->hop = n / 4; w->room = (PIECE - 1) * w->hop + n + SLACK;
    w->win = malloc((size_t)n * sizeof(float));
    w->in = malloc((size_t)PIECE * SING_BINS * 2 * sizeof(float)); w->mask = malloc((size_t)PIECE * SING_BINS * 2 * sizeof(float));
    /* What the pieces have added so far; a piece ends in the middle of its last windows. */
    w->sum = calloc((size_t)(CORE * w->hop + n) * 2, sizeof(float)); w->weight = calloc((size_t)(CORE * w->hop + n), sizeof(float));
    w->pcm = malloc((size_t)w->room * 4);
    w->a = malloc((size_t)n * sizeof(C)); w->b = malloc((size_t)n * sizeof(C));
    if (!w->win || !w->in || !w->mask || !w->sum || !w->weight || !w->pcm || !w->a || !w->b) { work_free(w); return -1; }
    for (int i = 0; i < n; i++) w->win[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / n));
    w->rate = rate;
    return 0;
}

/* Window `t` of pcm, left and right in one transform, in w->b */
static void look(Work *w, int t)
{
    const int16_t *p = w->pcm + (size_t)t * w->hop * 2;
    for (int i = 0; i < w->n; i++) w->a[i] = (C){p[2 * i] * w->win[i], p[2 * i + 1] * w->win[i]};
    fft_go(&w->fft, w->a, w->b, w->n, 1, w->fft.factors);
}

/* The singer in the `core` windows from `first` on, out of `count` around them. pcm[0] is sample
 * (first - PAD) * hop - n/2 of the song. */
static int listen(SingNet *net, Work *w, int count, int core, int hurry)
{
    int n = w->n, bins = n / 2 + 1 < SING_BINS ? n / 2 + 1 : SING_BINS;
    size_t kept = (size_t)w->last * w->hop, all = (size_t)CORE * w->hop + n;
    float scale = 4096.f / n / 32768.f;
    memset(w->in, 0, (size_t)count * SING_BINS * 2 * sizeof(float));
    for (int t = 0; t < count; t++) {
        const C *z = w->b;
        look(w, t);
        float *to = w->in + (size_t)t * SING_BINS * 2;
        for (int k = 0; k < bins; k++) {
            C x = z[k], y = z[k ? n - k : 0];
            float lr = (x.re + y.re) * .5f, li = (x.im - y.im) * .5f, rr = (x.im + y.im) * .5f, ri = (y.re - x.re) * .5f;
            to[2 * k] = sqrtf(lr * lr + li * li) * scale; to[2 * k + 1] = sqrtf(rr * rr + ri * ri) * scale;
        }
    }
    if (sing_net_run(net, w->in, w->mask, count, hurry)) return -1;
    memmove(w->sum, w->sum + kept * 2, (all - kept) * 2 * sizeof(float));
    memset(w->sum + (all - kept) * 2, 0, kept * 2 * sizeof(float));
    memmove(w->weight, w->weight + kept, (all - kept) * sizeof(float));
    memset(w->weight + all - kept, 0, kept * sizeof(float));
    w->last = core;
    for (int t = 0; t < core; t++) {
        /* Once more, which costs less than keeping all of them */
        C *z = w->b;
        look(w, t + PAD);
        const float *m = w->mask + (size_t)(t + PAD) * SING_BINS * 2;
        float topl = 0, topr = 0;
        /* Above what the model hears it goes on as just below. */
        for (int k = 700; k < 1000; k++) { topl += m[2 * k]; topr += m[2 * k + 1]; }
        topl /= 300; topr /= 300;
        for (int k = 0; k <= n / 2; k++) {
            C x = z[k], y = z[k ? n - k : 0];
            float gl = k < SING_BINS ? m[2 * k] : topl, gr = k < SING_BINS ? m[2 * k + 1] : topr;
            float lr = (x.re + y.re) * .5f * gl, li = (x.im - y.im) * .5f * gl, rr = (x.im + y.im) * .5f * gr, ri = (y.re - x.re) * .5f * gr;
            /* The way back is the same transform with the imaginary side turned round. */
            z[k] = (C){lr - ri, -(li + rr)};
            if (k) z[n - k] = (C){lr + ri, -(rr - li)};
        }
        fft_go(&w->fft, z, w->a, n, 1, w->fft.factors);
        float *to = w->sum + (size_t)t * w->hop * 2, *ww = w->weight + (size_t)t * w->hop;
        for (int i = 0; i < n; i++) {
            to[2 * i] += w->a[i].re * w->win[i] / n; to[2 * i + 1] += -w->a[i].im * w->win[i] / n;
            ww[i] += w->win[i] * w->win[i];
        }
    }
    return 0;
}

static inline int16_t s16(float v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : (int16_t)lrintf(v); }

/* s->mu held */
static void nap(Sing *s, int ms)
{
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    t.tv_nsec += (long)(ms % 1000) * 1000000;
    t.tv_sec += ms / 1000 + t.tv_nsec / 1000000000;
    t.tv_nsec %= 1000000000;
    pthread_cond_timedwait(&s->cv, &s->mu, &t);
}

/* Times in a stream are rounded, so a new piece may lie a few samples off the one before. Their common part says
 * by how much: `pcm` begins at sample `base` and has `have` frames, `mix` knows up to s->to. Only the thread here. */
static int offset(const Sing *s, const int16_t *pcm, int64_t base, int have)
{
    int n = 4096, best = 0;
    int64_t at = s->to - n - 64;
    double low = 9;
    if (at < s->from || at - 64 < base || s->to + 64 > base + have) return 0;
    for (int k = 0; k <= 128; k++) {
        int o = k & 1 ? -(k + 1) / 2 : k / 2; /* 0, -1, 1, -2, ... */
        double d = 0, e = 1;
        for (int i = 0; i < n; i += 3) {
            const int16_t *x = pcm + (at + i + o - base) * 2;
            int r = (int)((at + i) % s->room) * 2;
            d += abs(x[0] - s->mix[r]); e += abs(x[0]) + abs(s->mix[r]);
        }
        d /= e;
        if (k == 0 && d < 0.01) return 0;
        if (d < low) { low = d; best = o; }
    }
    return low < 0.1 ? best : 0;
}

static void *ahead(void *arg)
{
    Sing *s = arg;
    Work w = {0};
    SingNet *net = NULL;
    unsigned song = 0;
    int64_t first = 0; /* the window the next piece begins with */
    int running = 0, hurry = -1;
    double idle = seconds();
    pthread_mutex_lock(&s->mu);
    while (!s->stop) {
        int want = asked() && !s->failed;
        double pos = s->pos;
        if (song != s->song) { song = s->song; running = 0; s->from = s->to = 0; }
        if (!want) {
            running = 0; s->from = s->to = 0;
            if (net && seconds() - idle > REST_S) {
                free(s->mix); free(s->voice); s->mix = s->voice = NULL; s->rate = s->room = 0;
                pthread_mutex_unlock(&s->mu);
                model_leave(); net = NULL; work_free(&w);
                pthread_mutex_lock(&s->mu);
                continue;
            }
        }
        double known = s->rate ? (double)s->to / s->rate : 0, begin = s->rate ? (double)s->from / s->rate : 0;
        int out = !running || pos > known + 0.05 || pos < begin - 0.05;
        if (!want || !s->told || (!out && known > pos + AHEAD_S) || (s->end > 0 && !out && known >= s->end - 0.002)) { nap(s, 1000); continue; }
        idle = seconds();
        s->holds = 1;
        double length = s->end > 0 ? s->end : 1e9;
        pthread_mutex_unlock(&s->mu);
#ifdef __APPLE__
        /* In a hurry until there is enough in hand. */
        if (hurry != (out || known < pos + 6)) { hurry = out || known < pos + 6; pthread_set_qos_class_self_np(hurry ? QOS_CLASS_USER_INITIATED : QOS_CLASS_DEFAULT, 0); }
#else
        (void)hurry;
#endif
        /* Short pieces until there is something in hand, so that the first is there sooner and the next in time. */
        int count = out || known < pos + 3 ? PIECE - 64 : PIECE, core = 0, rate = w.rate ? w.rate : 44100, bad = 0, have = 0;
        int64_t base = 0;
        if (!net && !(net = model_take())) bad = 1;
        for (int again = 0; again < 2 && !bad; again++) {
            if (work_for(&w, rate)) { bad = 1; break; }
            if (out) {
                first = (int64_t)floor(pos * w.rate / w.hop) - 2;
                memset(w.sum, 0, (size_t)(CORE * w.hop + w.n) * 2 * sizeof(float));
                memset(w.weight, 0, (size_t)(CORE * w.hop + w.n) * sizeof(float));
                w.last = 0;
            }
            base = (first - PAD) * w.hop - w.n / 2;
            int lead = base < 0 ? (int)-base : 0, need = (count - 1) * w.hop + w.n, spare = SLACK;
            if (lead >= need) { bad = 1; break; }
            double tell = (double)(base + lead) / w.rate, take = (double)(need - lead + spare) / w.rate;
            int less = tell + take > length;
            if (less) take = length - tell;
            memset(w.pcm, 0, (size_t)w.room * 4);
            rate = w.rate;
            int got = take > 0.1 ? s->fetch(s->user, tell, take, &rate, w.pcm + (size_t)lead * 2, need - lead + spare) : 0;
            if (got > 0 && rate != w.rate) continue;
            if (got <= 0) break;
            have = lead + got;
            if (less && got > take * w.rate - w.rate / 5) core = count - 2 * PAD;
            else {
                int windows = (have - w.n) / w.hop + 1;
                if (windows >= count) core = count - 2 * PAD;
                /* What has arrived is less than a piece: that much, if there is no time to wait for more. */
                else if ((out || known < pos + 1.5) && windows - PAD - 4 >= 12) core = windows - PAD - 4 < count - 2 * PAD ? windows - PAD - 4 : count - 2 * PAD;
            }
            break;
        }
        pthread_mutex_lock(&s->mu);
        s->holds = 0;
        pthread_cond_broadcast(&s->cv);
        pthread_mutex_unlock(&s->mu);
        if (core && !out && s->rate == w.rate) {
            int off = offset(s, w.pcm, base, have);
            if (off > 0) memmove(w.pcm, w.pcm + off * 2, (size_t)(w.room - off) * 4);
            if (off < 0) memmove(w.pcm - off * 2, w.pcm, (size_t)(w.room + off) * 4);
        }
        int heard = !bad && core > 0 && listen(net, &w, count, core, out || known < pos + 3) == 0;
        pthread_mutex_lock(&s->mu);
        if (bad) { s->failed = 1; continue; }
        /* Not there yet, as when the line is slow */
        if (!heard) { if (!s->stop) nap(s, out || known < pos + 2 ? 40 : 400); continue; }
        if (song != s->song || s->stop) continue;
        if (s->rate != w.rate || !s->mix) {
            free(s->mix); free(s->voice);
            s->rate = w.rate; s->room = (int)(KEEP_S * w.rate) + (CORE + 8) * w.hop;
            s->mix = malloc((size_t)s->room * 4); s->voice = malloc((size_t)s->room * 4);
            if (!s->mix || !s->voice) { s->failed = 1; continue; }
            if (!out) { running = 0; continue; }
        }
        int64_t start = first * w.hop - w.n / 2;
        int size = core * w.hop;
        if (out) { s->from = s->to = start < 0 ? 0 : start; s->joined = 0; }
        for (int i = 0; i < size; i++) {
            int64_t f = start + i;
            if (f < s->to) continue;
            int r = (int)(f % s->room);
            float g = w.weight[i] > .05f ? 1.f / w.weight[i] : 0;
            s->voice[2 * r] = s16(w.sum[2 * i] * g); s->voice[2 * r + 1] = s16(w.sum[2 * i + 1] * g);
            memcpy(s->mix + 2 * r, w.pcm + (f - base) * 2, 4);
            s->to = f + 1;
        }
        if (s->to - s->from > s->room) s->from = s->to - s->room;
        first += core;
        running = 1;
        pthread_cond_broadcast(&s->cv);
    }
    pthread_mutex_unlock(&s->mu);
    if (net) model_leave();
    work_free(&w);
    return NULL;
}

Sing *sing_create(SingFetch fetch, void *user)
{
    Sing *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->fetch = fetch; s->user = user; s->song = 1;
    pthread_mutex_init(&s->mu, NULL);
    pthread_cond_init(&s->cv, NULL);
    return s;
}
void sing_destroy(Sing *s)
{
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    s->stop = 1;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    if (s->th_on) pthread_join(s->th, NULL);
    pthread_mutex_destroy(&s->mu);
    pthread_cond_destroy(&s->cv);
    free(s->mix); free(s->voice);
    free(s);
}
/* s->mu held. The thread only exists for those who use it. */
static void wake(Sing *s)
{
    if (!s->th_on && asked() && sing_possible()) {
        pthread_attr_t a;
        pthread_attr_init(&a);
        pthread_attr_setstacksize(&a, 512 * 1024);
        s->th_on = pthread_create(&s->th, &a, ahead, s) == 0;
        pthread_attr_destroy(&a);
    }
    pthread_cond_broadcast(&s->cv);
}
void sing_set(float level, int ready)
{
    atomic_store(&wanted, (int)lrintf((level < 0 ? 0 : level > 1 ? 1 : level) * 1000));
    atomic_store(&wanted_ready, ready);
}
float sing_get(void) { return atomic_load(&wanted) / 1000.f; }
int sing_state(void) { return !sing_possible() ? -1 : asked() ? atomic_load(&doing) : 0; }
void sing_ends(Sing *s, double end)
{
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    if (fabs(s->end - end) > 0.02) { s->end = end; pthread_cond_broadcast(&s->cv); }
    pthread_mutex_unlock(&s->mu);
}
void sing_song(Sing *s, double end)
{
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    s->song++; s->end = end; s->from = s->to = 0; s->joined = 0; s->sure = 0; s->shift = 0; s->failed = 0; s->told = 0; s->patient = 1;
    pthread_cond_broadcast(&s->cv);
    /* A fetch may still read the song before. */
    while (s->holds) pthread_cond_wait(&s->cv, &s->mu);
    pthread_mutex_unlock(&s->mu);
}

void sing_seek(Sing *s)
{
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    s->patient = 1; s->joined = 0;
    pthread_mutex_unlock(&s->mu);
}
void sing_go(Sing *s)
{
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    s->patient = 0;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
}

/* How far apart the player's sound and ours are, over `n` frames: 0 the same */
static double apart(const Sing *s, int64_t at, const int16_t *pcm, int ch, int n, int step)
{
    double d = 0, e = 0;
    for (int i = 0; i < n; i += step) {
        int r = (int)((at + i) % s->room) * 2, x = ch == 1 ? pcm[i] : (pcm[ch * i] + pcm[ch * i + 1]) / 2, y = (s->mix[r] + s->mix[r + 1]) / 2;
        d += abs(x - y); e += abs(x) + abs(y);
    }
    return e < 60.0 * n / step ? -1 : 2 * d / e;
}
void sing_voice(Sing *s, double at, int rate, int ch, const int16_t *pcm, int16_t *voice, int frames)
{
    memset(voice, 0, (size_t)frames * ch * 2);
    if (!s) return;
    pthread_mutex_lock(&s->mu);
    s->pos = at; s->told = 1;
    if (!asked()) { s->joined = 0; pthread_mutex_unlock(&s->mu); return; }
    if (!s->th_on) wake(s); else pthread_cond_signal(&s->cv);
    /* Their times are rounded: a piece that goes on where the last one ended does so to the sample. */
    int64_t f = llround(at * rate);
    if (s->patient) {
        double until = seconds() + 0.7;
        while (s->patient && atomic_load(&wanted) < 995 && s->th_on && !s->failed && !s->stop && !(s->rate == rate && f + s->shift >= s->from && f + s->shift + frames <= s->to) && seconds() < until) nap(s, 50);
        s->patient = 0;
    }
    int was = s->joined && llabs(f - s->next) < rate / 50, k = 0, quiet = 0;
    if (was) f = s->next;
    s->joined = 0;
    s->next = f + frames;
    if (rate != s->rate || !s->voice || ch > 2 || s->to <= s->from) goto done;
    f += s->shift;
    if (f >= s->from && f + frames <= s->to) {
        double d = apart(s, f, pcm, ch, frames, s->sure && was ? 8 : 1);
        if (d < 0) { quiet = 1; if (!s->sure) goto done; } /* silence says nothing, and has no singer */
        else if (s->sure && was) {
            /* Something else plays than what was looked at, as when a song changed without a word. */
            if (d > 0.5) { s->song++; s->from = s->to = 0; s->sure = 0; s->shift = 0; pthread_cond_signal(&s->cv); goto done; }
        } else if (d > 0.02) {
            int64_t back = s->from - f, on = s->to - frames - f, best = 0;
            if (back < -rate * 3 / 2) back = -rate * 3 / 2;
            if (on > rate * 3 / 2) on = rate * 3 / 2;
            double low = d;
            /* Close by first, sample by sample; then all around in larger steps, and close by there. */
            for (int64_t o = back > -64 ? back : -64; o <= 64 && o <= on; o++) { double q = apart(s, f + o, pcm, ch, frames, 2); if (q >= 0 && q < low) { low = q; best = o; } }
            if (low > 0.25) {
                double far = 9;
                int64_t there = 0;
                for (int64_t o = back; o <= on; o += 6) { double q = apart(s, f + o, pcm, ch, frames, 16); if (q >= 0 && q < far) { far = q; there = o; } }
                for (int64_t o = there - 8 < back ? back : there - 8; o <= there + 8 && o <= on; o++) { double q = apart(s, f + o, pcm, ch, frames, 2); if (q >= 0 && q < low) { low = q; best = o; } }
            }
            if (low > 0.25) goto done;
            s->shift += (int)best; f += best; s->sure = 1;
        } else s->sure = 1;
    } else if (!s->sure) goto done;
    {
        int fade = (int)(FADE_S * rate), last = f + frames > s->to ? (int)(s->to - f) : frames;
        if (f < s->from) k = (int)(s->from - f);
        if (k >= last) goto done;
        for (int i = k; i < last; i++) {
            int r = (int)((f + i) % s->room) * 2;
            float g = !was && i - k < fade ? (float)(i - k) / fade : 1;
            if (last < frames && last - i < 480) g *= (float)(last - i) / 480;
            if (ch == 1) voice[i] = s16((s->voice[r] + s->voice[r + 1]) * .5f * g);
            else { voice[2 * i] = s16(s->voice[r] * g); voice[2 * i + 1] = s16(s->voice[r + 1] * g); }
        }
        s->joined = last == frames && frames - k >= (was ? 0 : fade < frames ? fade : frames);
        /* A short piece can't hold the whole fade: it goes on fading in the next. */
        if (!was && frames - k < fade) s->joined = 1;
    }
done:
    atomic_store(&doing, s->failed ? -1 : s->joined || quiet ? 2 : 1);
    pthread_mutex_unlock(&s->mu);
}

static float glide(int rate, float *step) { *step = 1.f / (0.06f * rate); return 1 - sing_get(); }
void sing_mix(float *gone, int16_t *pcm, const int16_t *voice, int frames, int ch, int rate)
{
    float step, to = glide(rate, &step), g = *gone;
    if (g <= 0 && to <= 0) return;
    for (int i = 0; i < frames; i++) {
        if (g < to) g = g + step > to ? to : g + step; else if (g > to) g = g - step < to ? to : g - step;
        for (int c = 0; c < ch; c++) pcm[i * ch + c] = s16(pcm[i * ch + c] - g * voice[i * ch + c]);
    }
    *gone = g;
}
void sing_mix_float(float *gone, float *const *pcm, const int16_t *voice, int frames, int ch, int rate)
{
    float step, to = glide(rate, &step), g = *gone;
    if (g <= 0 && to <= 0) return;
    for (int i = 0; i < frames; i++) {
        if (g < to) g = g + step > to ? to : g + step; else if (g > to) g = g - step < to ? to : g - step;
        for (int c = 0; c < ch; c++) pcm[c][i] -= g * voice[i * ch + c] / 32768.f;
    }
    *gone = g;
}
