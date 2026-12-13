#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
. amr/y02-gpu.sh
# No real device access. Simulate a failed module load and a busy dependency.
y02_root=/mock
events=
insmod() {
    local name=${1##*/}
    [ "$name" != bifrost_kbase.ko ]
}
rmmod() {
    if [ "$1" = "$busy" ]; then return 1; fi
    events="$events $1"
}
sleep() { :; }
busy=
y02_load pen_system_heap
y02_load pen_gpu_power
y02_load pen_gpu_platform
if y02_load bifrost_kbase; then exit 1; fi
cleanup_gpu_modules
test "$events" = ' pen_gpu_platform pen_gpu_power pen_system_heap'
cleanup_gpu_modules
test "$events" = ' pen_gpu_platform pen_gpu_power pen_system_heap'
events=
y02_load pen_system_heap
y02_load pen_gpu_power
busy=pen_gpu_power
if cleanup_gpu_modules; then exit 1; fi
test -z "$events"
test -z "$(grep -E 'kms_swrast|--software-rendering' amr/run-denial.sh)"
echo 'Y02 GPU ownership and cleanup checks passed'
