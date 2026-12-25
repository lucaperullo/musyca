/* Capture immutable compressed packets while the live queue is locked. The independent
 * decoder runs after both locks have been released, without moving the playback cursor. */
struct VoiceWindow {
    Cfb frames;
    AVCodecParameters *params;
};

static void voice_free(VoiceWindow *window) {
    if (!window) return;
    cfb_free(&window->frames);
    avcodec_parameters_free(&window->params);
    free(window);
}

/* What there is of it, from the first part on. */
VoiceWindow *mse_sing_copy(MseAv *a, double start, double end) {
    if (!a || start < 0 || !isfinite(start) || !isfinite(end) ||
        end <= start || end - start > 8.001) return NULL;
    pthread_mutex_lock(&a->amu);
    VoiceWindow *window = NULL;
    if (!a->adec || !a->af.n) goto done;
    size_t i = 0;
    while (i < a->af.n && a->af.f[i].pts + a->af.f[i].dur < start - 0.12) i++;
    if (i == a->af.n || a->af.f[i].pts > start + 1.2) goto done;
    double through = fmax(start, a->af.f[i].pts);
    size_t j = i;
    for (; j < a->af.n && a->af.f[j].pts < end + 0.02; j++) {
        const Cf *f = &a->af.f[j];
        if (f->pts > through + 0.08) break;
        through = fmax(through, f->pts + f->dur);
    }
    if (j-i > 4096) goto done;
    window = calloc(1,sizeof(*window));
    if (!window) goto done;
    window->params = avcodec_parameters_alloc();
    if (!window->params || avcodec_parameters_from_context(window->params,a->adec) < 0)
        goto fail;
    for (; i<j; ++i) {
        const Cf *f = &a->af.f[i];
        if (window->frames.bytes + f->n > 2097152 ||
            cfb_push(&window->frames,f->pts,f->dts,f->dur,f->key,f->data,f->n)<0)
            goto fail;
    }
    goto done;
fail:
    voice_free(window);
    window = NULL;
done:
    pthread_mutex_unlock(&a->amu);
    return window;
}

/* SingFetch's part: 16 bit, two channels, at the song's own rate, from exactly `start` on. */
int mse_sing_decode(VoiceWindow *window, double start, int *rate, int16_t *out, int room) {
    if (!window) return 0;
    int64_t next = INT64_MIN;
    int filled = 0, stop = 0;
    int16_t *scratch = NULL;
    AVFrame *frame = av_frame_alloc();
    const AVCodec *codec = avcodec_find_decoder(window->params->codec_id);
    AVCodecContext *decoder = codec ? avcodec_alloc_context3(codec) : NULL;
    SwrContext *swr = NULL;
    AVChannelLayout two = AV_CHANNEL_LAYOUT_STEREO;
    if (!frame || !decoder || avcodec_parameters_to_context(decoder,window->params)<0 ||
        avcodec_open2(decoder,codec,NULL)<0) goto done;
    decoder->pkt_timebase=(AVRational){1,1000};
    for (size_t i=0; i<window->frames.n && !stop; ++i) {
        const Cf *cf=&window->frames.f[i];
        AVPacket *packet=coded_packet(cf);
        if (!packet) break;
        int sent = avcodec_send_packet(decoder,packet);
        av_packet_free(&packet);
        if (sent<0) continue;
        while (!stop && avcodec_receive_frame(decoder,frame)==0) {
            int n=frame->nb_samples;
            if (frame->sample_rate<8000) goto done;
            if (!swr) {
                *rate=frame->sample_rate;
                if (swr_alloc_set_opts2(&swr,&two,AV_SAMPLE_FMT_S16,*rate,&frame->ch_layout,
                       (enum AVSampleFormat)frame->format,*rate,0,NULL)<0 || swr_init(swr)<0) goto done;
            }
            int16_t *more=realloc(scratch,(size_t)n*4);
            if (!more || frame->sample_rate!=*rate) goto done;
            scratch=more;
            uint8_t *dest=(uint8_t*)scratch;
            n=swr_convert(swr,&dest,n,(const uint8_t**)frame->extended_data,frame->nb_samples);
            av_frame_unref(frame);
            if (n<=0) continue;
            /* A decoder's first frame may be cut at its front. Times are rounded: what follows on, does so exactly. */
            int64_t at=llround((cf->pts-start)*(*rate));
            int length=(int)llround(cf->dur*(*rate));
            if (length>n) at+=length-n;
            if (next!=INT64_MIN && llabs(at-next)<*rate/100) at=next;
            next=at+n;
            int skip=at<0 ? (int)(-at<n ? -at : n) : 0, last=at+n>room ? (int)(room-at) : n;
            if (last>skip) {
                memcpy(out+(at+skip)*2,scratch+skip*2,(size_t)(last-skip)*4);
                filled=(int)at+last;
            }
            if (next>=room) stop=1;
        }
    }
done:
    free(scratch);
    swr_free(&swr);
    avcodec_free_context(&decoder);
    av_frame_free(&frame);
    voice_free(window);
    return filled;
}
