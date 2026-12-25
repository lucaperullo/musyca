#include "sing.h"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libswresample/swresample.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Reads on from where it was; what two pieces have in common is kept. */
struct SingFile {
    AVFormatContext *fmt;
    AVCodecContext *dec;
    SwrContext *swr;
    AVFrame *frame;
    AVPacket *packet;
    int stream, rate, over;
    int16_t *pcm;
    int64_t first; /* of pcm, in frames of the song */
    int count, room, fresh;
};

void sing_file_close(SingFile *f)
{
    if (!f) return;
    swr_free(&f->swr);
    av_frame_free(&f->frame);
    av_packet_free(&f->packet);
    avcodec_free_context(&f->dec);
    avformat_close_input(&f->fmt);
    free(f->pcm);
    free(f);
}

SingFile *sing_file_open(const char *path)
{
    SingFile *f = calloc(1, sizeof(*f));
    const AVCodec *codec = NULL;
    if (!f) return NULL;
    f->fresh = 1;
    f->frame = av_frame_alloc();
    f->packet = av_packet_alloc();
    if (!f->frame || !f->packet || avformat_open_input(&f->fmt, path, NULL, NULL) < 0 || avformat_find_stream_info(f->fmt, NULL) < 0 ||
        (f->stream = av_find_best_stream(f->fmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0)) < 0 ||
        !(codec = avcodec_find_decoder(f->fmt->streams[f->stream]->codecpar->codec_id)) || !(f->dec = avcodec_alloc_context3(codec)) ||
        avcodec_parameters_to_context(f->dec, f->fmt->streams[f->stream]->codecpar) < 0) goto bad;
    f->dec->pkt_timebase = f->fmt->streams[f->stream]->time_base;
    if (avcodec_open2(f->dec, codec, NULL) < 0) goto bad;
    for (unsigned i = 0; i < f->fmt->nb_streams; i++)
        if ((int)i != f->stream) f->fmt->streams[i]->discard = AVDISCARD_ALL;
    return f;
bad:
    sing_file_close(f);
    return NULL;
}

double sing_file_length(SingFile *f) { return f->fmt->duration > 0 ? f->fmt->duration / (double)AV_TIME_BASE : 0; }

/* One more frame at the end of pcm. 0, or -1 when there is none. */
static int more(SingFile *f)
{
    for (;;) {
        int r = avcodec_receive_frame(f->dec, f->frame);
        if (r == AVERROR(EAGAIN)) {
            while ((r = av_read_frame(f->fmt, f->packet)) >= 0 && f->packet->stream_index != f->stream) av_packet_unref(f->packet);
            avcodec_send_packet(f->dec, r < 0 ? NULL : f->packet);
            av_packet_unref(f->packet);
            continue;
        }
        if (r < 0) { f->over = 1; return -1; }
        AVFrame *a = f->frame;
        if (!f->swr || f->rate != a->sample_rate) {
            AVChannelLayout two = AV_CHANNEL_LAYOUT_STEREO;
            swr_free(&f->swr);
            f->rate = a->sample_rate; f->count = 0; f->fresh = 1;
            if (swr_alloc_set_opts2(&f->swr, &two, AV_SAMPLE_FMT_S16, f->rate, &a->ch_layout, (enum AVSampleFormat)a->format, f->rate, 0, NULL) < 0 ||
                swr_init(f->swr) < 0) { av_frame_unref(a); return -1; }
        }
        if (f->fresh) {
            int64_t t = a->best_effort_timestamp;
            f->first = t == AV_NOPTS_VALUE ? 0 : llround(t * av_q2d(f->fmt->streams[f->stream]->time_base) * f->rate);
            f->count = 0; f->fresh = 0;
        }
        if (f->count + a->nb_samples > f->room) {
            int room = (f->count + a->nb_samples) * 3 / 2 + 65536;
            int16_t *p = realloc(f->pcm, (size_t)room * 4);
            if (!p) { av_frame_unref(a); return -1; }
            f->pcm = p; f->room = room;
        }
        uint8_t *to = (uint8_t *)(f->pcm + (size_t)f->count * 2);
        int n = swr_convert(f->swr, &to, f->room - f->count, (const uint8_t **)a->extended_data, a->nb_samples);
        av_frame_unref(a);
        if (n > 0) f->count += n;
        return 0;
    }
}

int sing_file_fetch(void *file, double start, double take, int *rate, int16_t *out, int room)
{
    SingFile *f = file;
    if (!f->rate && more(f)) return 0;
    *rate = f->rate;
    int64_t at = llround(start * f->rate);
    int need = (int)llround(take * f->rate);
    if (need > room) need = room;
    if (at < f->first - f->rate / 20 || at > f->first + f->count + 4 * (int64_t)f->rate) {
        double back = start - 0.15;
        if (back < 0) back = 0;
        if (av_seek_frame(f->fmt, -1, (int64_t)(back * AV_TIME_BASE), AVSEEK_FLAG_BACKWARD) < 0) return 0;
        avcodec_flush_buffers(f->dec);
        f->count = 0; f->fresh = 1; f->over = 0;
        if (more(f)) return 0;
    }
    int64_t old = at - f->first;
    if (old > 65536 && old <= f->count) {
        memmove(f->pcm, f->pcm + old * 2, (size_t)(f->count - old) * 4);
        f->first += old; f->count -= (int)old;
    }
    while (!f->over && f->first + f->count < at + need && !more(f)) {}
    int skip = f->first > at ? (int)(f->first - at) : 0, from = at > f->first ? (int)(at - f->first) : 0, n = f->count - from;
    /* The song's sound begins later than its first second. */
    if (skip >= need && f->count > 0) { memset(out, 0, (size_t)need * 4); return need; }
    if (n > need - skip) n = need - skip;
    if (n <= 0) return 0;
    memset(out, 0, (size_t)skip * 4);
    memcpy(out + skip * 2, f->pcm + (size_t)from * 2, (size_t)n * 4);
    return skip + n;
}
