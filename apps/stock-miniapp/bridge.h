#pragma once
#include <stdint.h>
#include <stdatomic.h>

// Orange V10 has different origins for scanout and the touch sensor.
enum { WIDTH = 266, HEIGHT = 960, LEFT = 107, TOUCH_LEFT = 113, STRIDE = 480 };
struct bridge {
    atomic_int latest;
    struct { atomic_int in_use; uint32_t pixels[HEIGHT][WIDTH]; } frames[3];
};
