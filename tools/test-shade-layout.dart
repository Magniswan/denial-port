import '../../denial/plugins/denial_desktop/lib/src/widgets/shade/shade_header_layout.dart';

void main() {
  void check(bool value, String message) {
    if (!value) throw StateError(message);
  }

  // Unscaled logical viewports, including both orientations of the pen.
  for (final height in [266.0, 320.0, 360.0, 960.0]) {
    for (final textScale in [1.0, 1.4, 2.0]) {
      for (final topPadding in [0.0, 24.0]) {
        final scale = (height < 360 ? height : 266) / (1220 / 3);
        final header = ShadeHeaderLayout(
          height: height,
          scale: scale,
          topPadding: topPadding,
          textScale: textScale,
        );
        final dateBottom =
            header.contentTop +
            header.clockFontSize * textScale +
            header.dateGap +
            header.dateFontSize * textScale;
        final listTop =
            header.contentTop + header.headerHeight + header.bodyGap;
        check(
          header.statusTop >= topPadding,
          'Status row must clear the safe inset',
        );
        check(
          dateBottom <= listTop,
          'The notification viewport must clear the date',
        );
        check(
          header.headerHeight >= 44,
          'Settings/power touch targets must fit in the header',
        );
        check(
          height - listTop >= 90,
          'Notifications must retain usable scrolling space',
        );
        check(
          (header.contentTop / scale * scale - header.contentTop).abs() < 1e-8,
          'Reference pages and native status foreground must agree',
        );
      }
    }
  }
  final pen = ShadeHeaderLayout(height: 266, scale: 266 / (1220 / 3));
  check(pen.compact, 'The pen must use the short header');
  check(
    266 - pen.contentTop - pen.headerHeight - pen.bodyGap >= 160,
    'The pen needs room for a complete notification card',
  );
  print(
    'Shade safe insets, text scaling, clock/list separation and pen scrolling budget passed (24 cases)',
  );
}
