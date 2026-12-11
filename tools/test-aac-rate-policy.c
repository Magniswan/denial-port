/* Run against the built ARM64 plugin through its exported codec ABI. */
#include <assert.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include "media-codecs.h"

int main(int argc, char **argv)
{
    assert(argc == 2);
    void *plugin = dlopen(argv[1], RTLD_NOW);
    if (!plugin) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    const struct media_codec *const *list = *(const struct media_codec *const **)
        dlsym(plugin, "codec_plugin_media_codecs");
    assert(list && list[0] && !list[1]);
    const struct media_codec *codec = list[0];
    uint8_t caps[A2DP_MAX_CAPS_SIZE], config[A2DP_MAX_CAPS_SIZE];
    struct spa_audio_info info;
    struct media_codec_audio_info preferred = { .rate = 44100, .channels = 2 };
    unsetenv("DENIAL_BLUETOOTH_AAC_RATE");
    int size = codec->fill_caps(codec, 0, caps);
    assert(size == sizeof(a2dp_aac_t));
    a2dp_aac_t all = *(a2dp_aac_t *)caps;
    assert(AAC_GET_FREQUENCY(all) & AAC_SAMPLING_FREQ_44100);
    assert(AAC_GET_FREQUENCY(all) & AAC_SAMPLING_FREQ_48000);
    setenv("DENIAL_BLUETOOTH_AAC_RATE", "48000", 1);
    assert(codec->fill_caps(codec, 0, caps) == size);
    assert(AAC_GET_FREQUENCY(*(a2dp_aac_t *)caps) == AAC_SAMPLING_FREQ_48000);
    assert(codec->select_config(codec, 0, &all, size, &preferred, NULL, config) == size);
    assert(AAC_GET_FREQUENCY(*(a2dp_aac_t *)config) == AAC_SAMPLING_FREQ_48000);
    assert(codec->validate_config(codec, 0, config, size, &info) == 0);
    assert(info.info.raw.rate == 48000 && info.info.raw.channels == 2);
    void *encoder = codec->init(codec, 0, config, size, &info, NULL, 1000);
    assert(encoder && codec->get_block_size(encoder) > 0);
    codec->deinit(encoder);
    a2dp_aac_t remote = *(a2dp_aac_t *)config;
    AAC_SET_FREQUENCY(remote, AAC_SAMPLING_FREQ_44100);
    assert(codec->select_config(codec, 0, &remote, size, NULL, NULL, config) < 0);
    assert(codec->validate_config(codec, 0, &remote, size, &info) < 0);
    AAC_SET_FREQUENCY(remote, AAC_SAMPLING_FREQ_44100 | AAC_SAMPLING_FREQ_48000);
    assert(codec->validate_config(codec, 0, &remote, size, &info) < 0);
    setenv("DENIAL_BLUETOOTH_AAC_RATE", "0", 1);
    assert(codec->fill_caps(codec, 0, caps) == size);
    assert(AAC_GET_FREQUENCY(*(a2dp_aac_t *)caps) == AAC_GET_FREQUENCY(all));
    AAC_SET_FREQUENCY(remote, AAC_SAMPLING_FREQ_44100);
    assert(codec->validate_config(codec, 0, &remote, size, &info) == 0);
    assert(info.info.raw.rate == 44100);
    setenv("DENIAL_BLUETOOTH_AAC_RATE", "44100", 1);
    assert(codec->fill_caps(codec, 0, caps) == size);
    assert(AAC_GET_FREQUENCY(*(a2dp_aac_t *)caps) == AAC_SAMPLING_FREQ_44100);
    setenv("DENIAL_BLUETOOTH_AAC_RATE", "bad", 1);
    assert(codec->fill_caps(codec, 0, caps) < 0);
    dlclose(plugin);
    puts("AAC caps, selection, validation, encoder init and opt-out passed");
    return 0;
}
