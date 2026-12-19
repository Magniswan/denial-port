import math
import subprocess
import sys
from pathlib import Path


script = Path(sys.argv[1]).resolve()


def profile(**changes):
    values = dict(width=960, height=266, xoffset=0, yoffset=107,
                  direction=270, tp_direction=270, tp_xoffset=113, tp_yoffset=0)
    values.update(changes)
    return '{\n"screen": {\n' + ''.join(
        f'"{key}": {value},\n' for key, value in values.items()
    ) + '}\n}\n'


def run(text, width=480, height=960, orientation='firmware'):
    return subprocess.run(
        ['awk', '-v', f'mode_width={width}', '-v', f'mode_height={height}',
         '-v', f'orientation={orientation}',
         '-f', str(script)], input=text, text=True, capture_output=True
    )


result = run(profile())
assert result.returncode == 0, result.stderr
rectangle, matrix = result.stdout.splitlines()
assert rectangle == '107,0,266,960,270'
a, b, c, d, e, f = map(float, matrix.split())
for x, y, expected_x, expected_y in [(113, 0, 0, 0), (379, 960, 1, 1)]:
    assert math.isclose(a * x / 480 + b * y / 960 + c, expected_x, abs_tol=1e-8)
    assert math.isclose(d * x / 480 + e * y / 960 + f, expected_y, abs_tol=1e-8)
for text in [profile(width=0), profile(yoffset=400), profile(direction=13), '{}\n']:
    assert run(text).returncode != 0, text
for text in [profile(tp_direction=0), profile(tp_xoffset=-1)]:
    assert run(text).stdout.splitlines() == [rectangle]
assert run(profile(width=480, height=960, xoffset=0, yoffset=0,
                   direction=0, tp_direction=0, tp_xoffset=0)).stdout.splitlines()[0] == '0,0,480,960,0'
portrait = run(profile(), orientation='portrait')
assert portrait.stdout.splitlines()[0] == '107,0,266,960,0'
assert portrait.stdout.splitlines()[1] == matrix  # orientation cannot change calibration
assert run(profile(), orientation='landscape').stdout == result.stdout
for angle in ('0', '90', '180', '270'):
    assert run(profile(), orientation=angle).stdout.splitlines() == [
        '107,0,266,960,' + angle, matrix]
assert run(profile(), orientation='invalid').returncode != 0
assert run(profile(width=480, height=960, xoffset=0, yoffset=0,
                   direction=0), orientation='landscape').stdout.splitlines()[0] == '0,0,480,960,270'
print('Validated visible viewport, touch endpoints and invalid firmware profiles')
