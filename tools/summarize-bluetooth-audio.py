"""Summarize A2DP RTP transmission cadence from a local btmon btsnoop trace.

This measures host transmission, not received RF packets or audible quality.
Payloads and device addresses are never included in the report.
"""
import argparse
import collections
import json
import statistics
import struct
from pathlib import Path


def summarize(path):
    streams = collections.defaultdict(list)
    generations = collections.Counter()
    with path.open('rb') as source:
        if source.read(16) != b'btsnoop\0' + struct.pack('>II', 1, 2001):
            raise ValueError('Expected btmon monitor-format btsnoop')
        while header := source.read(24):
            if len(header) != 24:
                raise ValueError('Truncated record header')
            original, size, flags, drops, timestamp = struct.unpack('>IIIIQ', header)
            packet = source.read(size)
            if len(packet) != size:
                raise ValueError('Truncated record payload')
            opcode = flags & 0xffff
            if opcode == 3 and len(packet) >= 5 and packet[0] == 5:
                generations[struct.unpack_from('<H', packet, 3)[0]] += 1
            if opcode != 4 or len(packet) < 24:
                continue
            handle_flags, length, l2_length, cid = struct.unpack_from('<HHHH', packet)
            handle = handle_flags & 0xfff
            boundary = (handle_flags >> 12) & 3
            if boundary == 1 or cid < 0x40:
                continue
            if packet[8] >> 6 != 2 or packet[9] & 0x7f != 96:
                continue
            sequence = struct.unpack_from('>H', packet, 10)[0]
            key = (handle, generations[handle], cid)
            streams[key].append((timestamp, sequence))
    result = []
    for records in streams.values():
        if len(records) < 20:
            continue
        intervals = [(b[0] - a[0]) / 1000 for a, b in zip(records, records[1:])]
        result.append({
            'packets': len(records),
            'duration_seconds': round((records[-1][0] - records[0][0]) / 1e6, 3),
            'interval_median_ms': round(statistics.median(intervals), 3),
            'interval_max_ms': round(max(intervals), 3),
            'intervals_over_100_ms': sum(value > 100 for value in intervals),
            'sequence_discontinuities': sum((b[1] - a[1]) % 65536 != 1 for a, b in zip(records, records[1:])),
        })
    return {'streams': result}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('trace', type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(args.trace), indent=2))
