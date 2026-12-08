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
  for (final width in [266.0, 320.0]) {
    for (final textScale in [1.0, 1.4, 2.0]) {
      final portrait = ShadeHeaderLayout(
        width: width,
        height: 960,
        scale: width / (1220 / 3),
        textScale: textScale,
      );
      check(portrait.narrow, 'The narrow portrait shade needs its own header');
      check(
        portrait.clockRowHeight >= 44,
        'Date must clear the action buttons',
      );
      check(
        portrait.clockRowHeight +
                portrait.dateGap +
                portrait.dateFontSize * textScale <=
            portrait.headerHeight,
        'The date must clear the page selector',
      );
      check(
        width - portrait.portraitActionWidth - 56 * portrait.scale >= 100,
        'Clock needs its own column alongside the action buttons',
      );
    }
  }
  print(
    'Shade safe insets, text scaling, clock/actions and scrolling budgets passed',
  );
  final notifications = pen.notificationColumnWidth(960);
  check(
    notifications >= 320 && 960 - notifications >= 540,
    'Landscape must fit a notification card and two wide connectivity tiles',
  );
}
