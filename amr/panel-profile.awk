# Read the firmware's screen object and emit a physical viewport plus touch
# calibration. The native scanout mode is supplied by the connected DRM output.
/"screen"[[:space:]]*:/ { in_screen = 1; next }
in_screen && /}/ { in_screen = 0 }
in_screen {
    key = $1
    value = $2
    gsub(/[":,]/, "", key)
    gsub(/,/, "", value)
    if (value ~ /^[0-9]+$/) screen[key] = value + 0
}
END {
    required = "width height xoffset yoffset direction"
    count = split(required, keys, " ")
    for (i = 1; i <= count; ++i) {
        if (!(keys[i] in screen)) exit 2
    }
    rotation = screen["direction"]
    if (rotation == 90 || rotation == 270) {
        width = screen["height"]
        height = screen["width"]
        x = screen["yoffset"]
        y = screen["xoffset"]
    } else if (rotation == 0 || rotation == 180) {
        width = screen["width"]
        height = screen["height"]
        x = screen["xoffset"]
        y = screen["yoffset"]
    } else exit 4
    if (width <= 0 || height <= 0 || x + width > mode_width || y + height > mode_height) exit 5
    # Firmware rotation describes the panel geometry. Desktop orientation is
    # independent: changing it must not move the crop or touch calibration.
    output_rotation = rotation
    if (orientation == "portrait") output_rotation = width <= height ? 0 : 90
    else if (orientation == "landscape") output_rotation = width <= height ? 270 : 0
    else if (orientation ~ /^(0|90|180|270)$/) output_rotation = orientation + 0
    else if (orientation != "" && orientation != "firmware") exit 6
    printf "%d,%d,%d,%d,%d\n", x, y, width, height, output_rotation
    if (("tp_direction" in screen) && rotation == screen["tp_direction"] &&
        ("tp_xoffset" in screen) && ("tp_yoffset" in screen))
        printf "%.10f 0 %.10f 0 %.10f %.10f\n", mode_width / width,
            -screen["tp_xoffset"] / width, mode_height / height, -screen["tp_yoffset"] / height
}
