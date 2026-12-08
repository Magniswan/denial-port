from pathlib import Path

file = Path('/opt/pen-mobile-build/rkmpp/ffmpeg-5.1.8/libavcodec/rkmppdec.c')
text = file.read_text()
if 'AVPacket pending_packet;' in text:
    print('RKMPP packet backpressure patch already present')
    raise SystemExit(0)
text = text.replace('    char eos_reached;\n', '    char eos_reached;\n\n    AVPacket pending_packet;\n')
text = text.replace('    if (decoder->mpi) {\n', '    av_packet_unref(&decoder->pending_packet);\n\n    if (decoder->mpi) {\n', 1)
text = text.replace('    AVPacket pkt = {0};\n', '')
old = '''            ret = ff_decode_get_packet(avctx, &pkt);
            if (ret < 0 && ret != AVERROR_EOF) {
                return ret;
            }

            ret = rkmpp_send_packet(avctx, &pkt);
            av_packet_unref(&pkt);

            if (ret < 0) {'''
new = '''            if (!decoder->pending_packet.buf && !decoder->pending_packet.data) {
                ret = ff_decode_get_packet(avctx, &decoder->pending_packet);
                if (ret < 0 && ret != AVERROR_EOF)
                    return ret;
            }

            ret = rkmpp_send_packet(avctx, &decoder->pending_packet);
            // MPP can fill between querying slots and submitting. Retain the
            // packet and drain output instead of losing compressed input.
            if (ret == AVERROR(EAGAIN))
                return rkmpp_retrieve_frame(avctx, frame);
            av_packet_unref(&decoder->pending_packet);

            if (ret < 0) {'''
assert old in text
text = text.replace(old, new)
text = text.replace('    ret = decoder->mpi->reset(decoder->ctx);\n    if (ret == MPP_OK)',
    '    av_packet_unref(&decoder->pending_packet);\n    decoder->eos_reached = 0;\n    ret = decoder->mpi->reset(decoder->ctx);\n    if (ret == MPP_OK)')
file.write_text(text)
print('Applied RKMPP packet retention and flush reset')
