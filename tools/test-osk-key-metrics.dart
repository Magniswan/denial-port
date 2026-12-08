import '../../denial/plugins/denial_desktop/lib/src/widgets/osk/osk_key_metrics.dart';
import '../../denial/plugins/denial_desktop/lib/src/state/floating_keyboard_layout.dart';

void main() {
  void check(bool ok, String message) {
    if (!ok) throw StateError(message);
  }

  for (final width in [266.0, 320.0, 360.0, 560.0]) {
    final keyWidth =
        (width -
            2 * OskKeyMetrics.horizontalPadding(width) -
            9 * OskKeyMetrics.gap(width)) /
        10;
    for (final height in [34.0, 44.0, 52.0]) {
      final radius = OskKeyMetrics.radius(keyWidth, height);
      final font = OskKeyMetrics.letterSize(keyWidth, height);
      check(
        radius <= 6 && radius < keyWidth / 3,
        'Narrow keys must not become capsules',
      );
      check(
        font >= 14 && font <= 20 && font < keyWidth - 4,
        'Labels fit native key widths',
      );
      check(
        OskKeyMetrics.iconSize(keyWidth, height) <= height - 8,
        'Icons fit vertically',
      );
    }
  }
  final pen = FloatingKeyboardLayout(viewWidth: 960, viewHeight: 266);
  // The spelling line is inside the toolbar. The frame leaves the key area free.
  final rowHeight =
      (pen.height -
          2 * FloatingKeyboardLayout.contentInset -
          FloatingKeyboardLayout.toolbarHeight -
          10 -
          12) /
      4.201;
  check(rowHeight >= 32, 'Chinese floating keys retain usable height');
  check(
    rowHeight * FloatingKeyboardLayout.minScale >= 24,
    'The smallest pen keyboard retains a 24-pixel letter row',
  );
  print(
    'Passed: native spacing, key corners, adaptive text and floating row budget',
  );
}
