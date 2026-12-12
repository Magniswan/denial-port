import 'package:denial_web/main.dart';
import 'package:denial_web/panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const url = 'https://example.org/article';
  final calls = <MethodCall>[];
  bool private = false;
  bool saved = false;
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    private = saved = false;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'ready':
        case 'panel':
          return {
            'uri': url,
            'webUrl': url,
            'private': private,
            'tabs': 2,
            'readable': true,
          };
        case 'preferences':
          return {
            'engine': 'Bing',
            'engines': ['Bing', '百度'],
            'saved': saved,
            'mobile': false,
            'restore': true,
            'home': '',
          };
        case 'addBookmark':
          saved = true;
        case 'removeBookmark':
          saved = false;
        case 'canUndo':
          return true;
        case 'downloads':
          return [
            {
              'title': 'a.zip',
              'uri': '/Downloads/a.zip',
              'bytes': 250,
              'progress': 0.24,
              'id': 4,
              'active': true,
            },
          ];
        case 'history':
        case 'bookmarks':
          return [
            {'title': 'page', 'uri': url, 'time': 1000000},
          ];
        case 'tabs':
          return [
            {'title': 'page', 'uri': url, 'selected': true, 'id': 123},
          ];
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> resize(WidgetTester t, Size size) async {
    await t.binding.setSurfaceSize(size);
    await t.pumpAndSettle();
  }

  Future<void> start(WidgetTester t, Size size) async {
    addTearDown(() => t.binding.setSurfaceSize(null));
    await resize(t, size);
    await t.pumpWidget(const MaterialApp(home: NavigationBarView()));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  for (final size in [const Size(266, 960), const Size(960, 266)]) {
    final bar = Size(size.width, size.width < 480 ? 96 : 50);
    testWidgets('menu, saved pages, history, downloads, settings at $size', (
      t,
    ) async {
      await start(t, bar);
      await tap(t, find.byTooltip('菜单'));
      await resize(t, size);
      await tap(t, find.text('添加书签'));
      expect(saved, isTrue);
      expect(calls.firstWhere((c) => c.method == 'addBookmark').arguments, url);
      await tap(t, find.text('书签'));
      expect(find.text('page'), findsOneWidget);
      await tap(t, find.byTooltip('返回'));
      await tap(t, find.text('历史记录'));
      await tap(t, find.byTooltip('清空历史记录'));
      await tap(t, find.text('取消'));
      expect(calls.any((c) => c.method == 'clearHistory'), isFalse);
      await tap(t, find.byTooltip('返回'));
      await tap(t, find.text('下载'));
      await tap(t, find.byTooltip('取消下载'));
      await tap(t, find.text('确定'));
      expect(
        calls.firstWhere((c) => c.method == 'cancelDownload').arguments,
        4,
      );
      await tap(t, find.byTooltip('返回'));
      await tap(t, find.text('设置'));
      await tap(t, find.text('搜索引擎'));
      await tap(t, find.text('百度'));
      expect(calls.firstWhere((c) => c.method == 'engine').arguments, '百度');
      await tap(t, find.text('请求手机版网站'));
      expect(calls.firstWhere((c) => c.method == 'mobile').arguments, isTrue);
      await tap(t, find.text('启动时恢复上次标签页'));
      expect(calls.firstWhere((c) => c.method == 'restore').arguments, isFalse);
      await tap(t, find.byTooltip('关闭菜单'));
      await resize(t, bar);
      expect(calls.last.method, 'focusPage');
    });
    testWidgets('search in page and change tab at $size', (t) async {
      await start(t, bar);
      await tap(t, find.byTooltip('菜单'));
      await resize(t, size);
      await tap(t, find.text('页内查找'));
      await resize(t, bar);
      await t.enterText(find.byType(TextField), '词典');
      await t.pump(const Duration(milliseconds: 300));
      expect(calls.last.arguments, '词典');
      await tap(t, find.byTooltip('下一处'));
      await tap(t, find.byTooltip('关闭查找'));
      expect(calls.any((c) => c.method == 'endFind'), isTrue);
      await tap(t, find.byTooltip('标签页 (2)'));
      await resize(t, size);
      await tap(t, find.text('page'));
      expect(calls.last.method, 'selectTab');
      expect(calls.last.arguments, 123);
    });
  }
  testWidgets(
    'address submission uses the typed query, not the previous location',
    (t) async {
      await start(t, const Size(266, 96));
      await t.enterText(find.byType(TextField), '  词典笔  ');
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(calls.last.method, 'navigate');
      expect(calls.last.arguments, '词典笔');
    },
  );

  testWidgets('private window hides regular browsing data', (t) async {
    private = true;
    await start(t, const Size(266, 96));
    await tap(t, find.byTooltip('菜单'));
    await resize(t, const Size(266, 960));
    expect(find.text('无痕浏览'), findsOneWidget);
    expect(find.text('历史记录'), findsNothing);
    expect(find.text('添加书签'), findsNothing);
    expect(find.text('恢复标签'), findsNothing);
  });
}
