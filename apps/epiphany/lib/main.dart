// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';

import 'panels.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff166654)),
      fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
      useMaterial3: true,
    ),
    home: const NavigationBarView(),
  ),
);

class NavigationBarView extends StatefulWidget {
  const NavigationBarView({super.key});
  @override
  State<NavigationBarView> createState() => _NavigationBarState();
}

class _NavigationBarState extends State<NavigationBarView> {
  final address = TextEditingController();
  final focus = FocusNode();
  final query = TextEditingController();
  final searchFocus = FocusNode();
  Map state = {};
  String? panel;
  bool finding = false;
  int? matches;
  Timer? debounce;
  String get location => state['uri'] ?? '';

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (focus.hasFocus) {
        selectAddress();
      } else {
        address.text = location;
      }
    });
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'state':
          update(call.arguments);
        case 'focus':
          await dismiss();
          if (!mounted) return;
          await channel.invokeMethod('editAddress');
          focus.requestFocus();
          selectAddress();
        case 'blur':
          FocusManager.instance.primaryFocus?.unfocus();
        case 'dismiss':
          await dismiss();
          await channel.invokeMethod('focusPage');
        case 'matches':
          if (finding && query.text.isNotEmpty) {
            setState(() => matches = call.arguments as int);
          }
      }
    });
    channel.invokeMethod('ready').then(update);
  }

  void update(dynamic data) {
    if (!mounted || data == null) return;
    setState(() {
      state = data as Map;
      if (!focus.hasFocus && address.text != location) address.text = location;
    });
  }

  void selectAddress() {
    address.selection = TextSelection(
      baseOffset: 0,
      extentOffset: address.text.length,
    );
  }

  Future<void> dismiss() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!mounted) return;
    debounce?.cancel();
    final wasPanel = panel != null;
    final wasFinding = finding;
    setState(() {
      panel = null;
      finding = false;
      query.clear();
      matches = null;
    });
    if (wasFinding) await channel.invokeMethod('endFind');
    if (wasPanel) update(await channel.invokeMethod('panel', false));
  }

  Future<void> open(String name) async {
    focus.unfocus();
    setState(() => panel = name);
    update(await channel.invokeMethod('panel', true));
  }

  Future<void> action(String name, [Object? arg]) async {
    await dismiss();
    if (!mounted) return;
    if (name == 'find') {
      setState(() => finding = true);
      await channel.invokeMethod('editAddress');
      await channel.invokeMethod('find', '');
      if (mounted && finding) searchFocus.requestFocus();
    } else {
      await channel.invokeMethod(name, arg);
    }
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    debounce?.cancel();
    focus.dispose();
    address.dispose();
    query.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  Widget button(
    IconData icon,
    String label,
    VoidCallback? press, {
    Widget? child,
  }) => IconButton(
    tooltip: label,
    onPressed: press,
    icon: child ?? Icon(icon, size: 21),
    style: IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(38, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );

  Widget findBar(bool narrow) {
    final field = TextField(
      controller: query,
      focusNode: searchFocus,
      onTap: () => channel.invokeMethod('editAddress'),
      textInputAction: TextInputAction.search,
      onChanged: (text) {
        debounce?.cancel();
        setState(() => matches = null);
        debounce = Timer(
          const Duration(milliseconds: 180),
          () => channel.invokeMethod('find', text),
        );
      },
      onSubmitted: (text) {
        debounce?.cancel();
        channel.invokeMethod('find', text);
      },
      decoration: const InputDecoration(
        hintText: '在网页中查找',
        isDense: true,
        prefixIcon: Icon(Icons.search),
      ),
    );
    final controls = [
      Text(
        matches == null
            ? ''
            : matches! > 1000
            ? '1000+'
            : '$matches 处',
        style: const TextStyle(fontSize: 13),
      ),
      button(
        Icons.keyboard_arrow_up,
        '上一处',
        () => channel.invokeMethod('findPrev'),
      ),
      button(
        Icons.keyboard_arrow_down,
        '下一处',
        () => channel.invokeMethod('findNext'),
      ),
      button(Icons.close, '关闭查找', () => action('focusPage')),
    ];
    return narrow
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(height: 42, child: field),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: controls,
              ),
            ],
          )
        : Row(
            children: [
              Expanded(child: field),
              ...controls,
            ],
          );
  }

  Widget navigation(bool narrow, ColorScheme colors) {
    final loading = state['loading'] == true;
    final private = state['private'] == true;
    final secure = state['secure'] == true;
    final tabs = state['tabs'] ?? 1;
    final field = SizedBox(
      height: 40,
      child: TextField(
        controller: address,
        focusNode: focus,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        onTap: () => channel.invokeMethod('editAddress'),
        style: const TextStyle(fontSize: 15),
        decoration: InputDecoration(
          hintText: private ? '无痕搜索或输入网址' : '搜索或输入网址',
          filled: true,
          fillColor: private
              ? colors.tertiaryContainer
              : colors.surfaceContainerHigh,
          prefixIcon: Icon(
            private
                ? Icons.visibility_off_outlined
                : secure
                ? Icons.lock_outline
                : location.isEmpty
                ? Icons.search
                : Icons.info_outline,
            size: 18,
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
        onEditingComplete: () {},
        onSubmitted: (value) {
          if (value.trim().isNotEmpty) action('navigate', value.trim());
        },
      ),
    );
    final navigation = [
      button(
        Icons.arrow_back,
        '后退',
        state['back'] == true ? () => action('back') : null,
      ),
      button(
        Icons.arrow_forward,
        '前进',
        state['forward'] == true ? () => action('forward') : null,
      ),
      button(
        loading ? Icons.close : Icons.refresh,
        loading ? '停止' : '刷新',
        () => action('reload'),
      ),
    ];
    final tools = [
      button(Icons.add, '新建标签页', () => action('newTab')),
      button(
        Icons.tab,
        '标签页 ($tabs)',
        () => open('tabs'),
        child: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minWidth: 22),
          height: 22,
          decoration: BoxDecoration(
            border: Border.all(color: colors.onSurface, width: 1.5),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            '$tabs',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      button(
        Icons.more_vert,
        '菜单',
        () => open('menu'),
        child: Badge(
          isLabelVisible: state['downloading'] == true,
          child: const Icon(Icons.more_vert),
        ),
      ),
    ];
    return narrow
        ? Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              field,
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [...navigation, ...tools],
              ),
            ],
          )
        : Row(
            children: [
              ...navigation,
              Expanded(child: field),
              ...tools,
            ],
          );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          // GTK and Flutter resize on separate frames during rotation and panel transitions.
          if (box.maxWidth < 232 || box.maxHeight < 44)
            return const SizedBox.shrink();
          if (panel != null) {
            if (box.maxHeight < 120) return const SizedBox.shrink();
            return BrowserPanels(initial: panel!, state: state, action: action);
          }
          final narrow = box.maxWidth < 480;
          if (narrow && box.maxHeight < 88) return const SizedBox.shrink();
          return Column(
            children: [
              const Spacer(),
              SizedBox(
                height: narrow ? 86 : 42,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: finding ? findBar(narrow) : navigation(narrow, colors),
                ),
              ),
              const Spacer(),
              SizedBox(
                height: 2,
                child: state['loading'] == true
                    ? LinearProgressIndicator(value: state['progress'])
                    : Divider(height: 1, color: colors.outlineVariant),
              ),
            ],
          );
        },
      ),
    );
  }
}
