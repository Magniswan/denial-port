"""Apply the optional Denial AAC negotiation rate policy to pinned PipeWire source."""
from pathlib import Path
import sys


def patch(source: Path):
    path = source / 'plugins/bluez5/a2dp-codec-aac.c'
    text = path.read_text()
    replacements = [
        ('#include "media-codecs.h"', '''#include "media-codecs.h"
#include <stdlib.h>

/* Private runtime policy: unset/0 keeps upstream capabilities. Restrict both
 * advertised and accepted configurations, including headset-initiated opens. */
static int denial_aac_frequency(void)
{
    const char *rate = getenv("DENIAL_BLUETOOTH_AAC_RATE");
    if (rate == NULL || strcmp(rate, "0") == 0 || *rate == '\\0')
        return 0;
    if (strcmp(rate, "48000") == 0)
        return AAC_SAMPLING_FREQ_48000;
    if (strcmp(rate, "44100") == 0)
        return AAC_SAMPLING_FREQ_44100;
    return -EINVAL;
}'''),
        ('\tmemcpy(caps, &a2dp_aac, sizeof(a2dp_aac));', '''\ta2dp_aac_t allowed = a2dp_aac;
\tint frequency = denial_aac_frequency();
\tif (frequency < 0)
\t\treturn frequency;
\tif (frequency != 0)
\t\tAAC_SET_FREQUENCY(allowed, frequency);
\tmemcpy(caps, &allowed, sizeof(allowed));'''),
        ('\tconf = *(a2dp_aac_t*)caps;', '''\tconf = *(a2dp_aac_t*)caps;
\tint frequency = denial_aac_frequency();
\tif (frequency < 0)
\t\treturn frequency;
\tif (frequency != 0)
\t\tAAC_SET_FREQUENCY(conf, AAC_GET_FREQUENCY(conf) & frequency);'''),
        ('\tsize_t j;', '\tsize_t j;\n\tint frequency = denial_aac_frequency();'),
        ('\tspa_zero(*info);', '''\tif (frequency < 0)
\t\treturn frequency;
\tif (frequency != 0 && AAC_GET_FREQUENCY(conf) != frequency)
\t\treturn -EINVAL;
\tspa_zero(*info);'''),
    ]
    for old, new in replacements:
        if text.count(old) != 1:
            raise ValueError(f'AAC source mismatch: {old!r}')
        text = text.replace(old, new)
    path.write_text(text)


if __name__ == '__main__':
    patch(Path(sys.argv[1]))
