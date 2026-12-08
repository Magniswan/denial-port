#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/pixdesc.h>
#include <libavutil/time.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc != 2) return 64;
    if (strcmp(argv[1], "--list") == 0) {
        const char *names[] = {"h264_rkmpp", "hevc_rkmpp", "vp8_rkmpp", "vp9_rkmpp", "libdav1d", "libwebp_anim"};
        int failed = 0;
        printf("AVCODEC_VERSION=%u AVFORMAT_VERSION=%u\n", avcodec_version(), avformat_version());
        for (unsigned i = 0; i < sizeof(names) / sizeof(names[0]); ++i) {
            const AVCodec *codec = i == 5 ? avcodec_find_encoder_by_name(names[i]) : avcodec_find_decoder_by_name(names[i]);
            printf("CODEC %s=%s\n", names[i], codec ? "available" : "MISSING");
            failed += !codec;
        }
        return failed ? 7 : 0;
    }
    AVFormatContext *format = NULL;
    if (avformat_open_input(&format, argv[1], NULL, NULL) < 0 ||
        avformat_find_stream_info(format, NULL) < 0) return 2;
    int stream = av_find_best_stream(format, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    if (stream < 0) return 3;
    enum AVCodecID id = format->streams[stream]->codecpar->codec_id;
    const char *name = id == AV_CODEC_ID_H264 ? "h264_rkmpp" :
                       id == AV_CODEC_ID_HEVC ? "hevc_rkmpp" : "vp9_rkmpp";
    const AVCodec *codec = avcodec_find_decoder_by_name(name);
    if (!codec) { fprintf(stderr, "MISSING_DECODER=%s\n", name); return 4; }
    AVCodecContext *context = avcodec_alloc_context3(codec);
    avcodec_parameters_to_context(context, format->streams[stream]->codecpar);
    if (avcodec_open2(context, codec, NULL) < 0) return 5;
    AVPacket *packet = av_packet_alloc();
    AVFrame *frame = av_frame_alloc();
    int count = 0, hardware = 0;
    while (count < 60 && av_read_frame(format, packet) >= 0) {
        if (packet->stream_index == stream && avcodec_send_packet(context, packet) >= 0) {
            while (avcodec_receive_frame(context, frame) >= 0) {
                if (!count) printf("MPP_FIRST_FRAME decoder=%s width=%d height=%d format=%s\n",
                    name, frame->width, frame->height, av_get_pix_fmt_name(frame->format));
                hardware += frame->format == AV_PIX_FMT_DRM_PRIME;
                ++count;
                av_frame_unref(frame);
            }
        }
        av_packet_unref(packet);
        // MPP decodes asynchronously; give its worker time before reading
        // another packet instead of flooding and then dropping the stream.
        av_usleep(2000);
    }
    avcodec_send_packet(context, NULL);
    int64_t end = av_gettime_relative() + 1000000;
    while (count < 60 && av_gettime_relative() < end) {
        int result = avcodec_receive_frame(context, frame);
        if (result == AVERROR_EOF) break;
        if (result < 0) { av_usleep(2000); continue; }
        if (!count) printf("MPP_FIRST_FRAME decoder=%s width=%d height=%d format=%s\n",
            name, frame->width, frame->height, av_get_pix_fmt_name(frame->format));
        hardware += frame->format == AV_PIX_FMT_DRM_PRIME;
        ++count;
        av_frame_unref(frame);
    }
    printf("MPP_FRAMES=%d DRM_PRIME_FRAMES=%d\n", count, hardware);
    avcodec_free_context(&context);
    avformat_close_input(&format);
    av_frame_free(&frame);
    av_packet_free(&packet);
    return count > 0 && count == hardware ? 0 : 6;
}
