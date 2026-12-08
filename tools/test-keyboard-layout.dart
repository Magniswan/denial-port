import '../../denial/plugins/denial_desktop/lib/src/state/floating_keyboard_layout.dart';

void main() {
  void check(bool ok, String message) {
    if (!ok) throw StateError(message);
  }

  bool near(double a, double b) => (a - b).abs() < 1e-8;

  for (final (w, h) in [
    (960.0, 266.0),
    (640.0, 360.0),
    (1280.0, 720.0),
    (1920.0, 1080.0),
  ]) {
    final initial = FloatingKeyboardLayout(viewWidth: w, viewHeight: h);
    check(
      initial.width <= 560 && initial.width < w,
      'Keyboard must float inside the output',
    );
    check(
      initial.height < h && initial.top >= 8,
      'Keyboard must stay inside the output',
    );
    check(
      initial.top + initial.height <= h - 28,
      'The navigation bar must stay available',
    );
    for (final direction in [-1, 1]) {
      final moved = FloatingKeyboardLayout(
        viewWidth: w,
        viewHeight: h,
        offsetX: direction * 10000.0,
        offsetY: direction * 10000.0,
      );
      check(
        moved.width == initial.width && moved.height == initial.height,
        'Dragging must preserve the key area',
      );
      check(
        direction < 0
            ? moved.left < 0 && moved.top < 0
            : moved.left + moved.width > w && moved.top + moved.height > h,
        'The keyboard can cross all four output edges',
      );
      check(
        moved.left + moved.width >= 112 &&
            moved.left <= w - 112 &&
            moved.top +
                    FloatingKeyboardLayout.contentInset +
                    FloatingKeyboardLayout.toolbarHeight >=
                36 &&
            moved.top <= h - 36 - 28,
        'Enough of the toolbar must stay reachable',
      );
    }
    for (final x in [-1, 0, 1]) {
      for (final y in [-1, 0, 1]) {
        if (x == 0 && y == 0) continue;
        final handle = (x: x, y: y);
        final px = (x + 1) * initial.width / 2;
        final py = (y + 1) * initial.height / 2;
        check(
          initial.handleAt(px, py) == handle,
          'Wrong border handle at $handle',
        );
        final small = initial.resized(
          handle,
          -x * initial.width * 0.2,
          -y * initial.height * 0.2,
        );
        check(
          near(small.scale, 0.8) &&
              near(small.width / small.height, initial.width / initial.height),
          'All handles resize proportionally',
        );
        check(
          near(
                small.left + (1 - x) * small.width / 2,
                initial.left + (1 - x) * initial.width / 2,
              ) &&
              near(
                small.top + (1 - y) * small.height / 2,
                initial.top + (1 - y) * initial.height / 2,
              ),
          'The opposite edge or corner must stay put',
        );
        final restored = small.resized(
          handle,
          x * initial.width,
          y * initial.height,
        );
        check(
          restored.scale == 1 &&
              near(restored.left, initial.left) &&
              near(restored.top, initial.top),
          'Dragging back reaches the original placement',
        );
        final smallest = small.resized(
          handle,
          -x * initial.width,
          -y * initial.height,
        );
        check(
          smallest.scale == FloatingKeyboardLayout.minScale,
          'Enforce minimum size',
        );
        final gutter = FloatingKeyboardLayout.contentInset * smallest.scale;
        check(
          smallest.handleAt(gutter, gutter) == null &&
              smallest.handleAt(
                    smallest.width - gutter - 1,
                    smallest.height - gutter - 1,
                  ) ==
                  null,
          'The toolbar and key area must be free of resize handles',
        );
      }
    }
  }
  final pen = FloatingKeyboardLayout(viewWidth: 960, viewHeight: 266);
  check(
    pen.width == 560 && pen.height == 222,
    'The pen must leave room for readable keys and native navigation',
  );
  final reach = FloatingKeyboardLayout.resizeOutset;
  check(
    pen.handleAt(-reach, 70) == (x: -1, y: 0) &&
        pen.handleAt(-reach - 1, 70) == null,
    'Only the border reach can capture app space',
  );
  final moved = FloatingKeyboardLayout(
    viewWidth: 960,
    viewHeight: 266,
    offsetX: 115,
    offsetY: 16,
  );
  final resized = moved.resized((x: -1, y: -1), 112, 44.4);
  check(
    near(moved.left + moved.width, resized.left + resized.width) &&
        near(moved.top + moved.height, resized.top + resized.height),
    'Resizing an already moved keyboard must not jump',
  );
  final stowed = FloatingKeyboardLayout(
    viewWidth: 960,
    viewHeight: 266,
    scale: 0.75,
    offsetX: -9999,
    offsetY: 9999,
  );
  check(
    stowed.left + stowed.width >= 112 &&
        stowed.top +
                (FloatingKeyboardLayout.contentInset + 36) * stowed.scale <=
            266 - 28,
    'The scaled toolbar remains reachable after moving off screen',
  );
  print(
    'Floating keyboard: all eight resize handles, fixed anchors, input bounds, scale limits and off-screen recovery passed',
  );
}
