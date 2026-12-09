import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff256753)),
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
  static const channel = MethodChannel('denial/epiphany');
  final address = TextEditingController();
  final focus = FocusNode();
  String location = '';
  bool back = false, forward = false, loading = false;
  int tabs = 1;
  double progress = 0;

  @override
  void initState() {
    super.initState();
    focus.addListener(onFocus);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'state') update(call.arguments as Map);
      if (call.method == 'focus') {
        focus.requestFocus();
        selectAddress();
      }
      if (call.method == 'blur') focus.unfocus();
    });
    channel.invokeMapMethod<String, dynamic>('ready').then((state) {
      if (mounted && state != null) update(state);
    });
  }

  void selectAddress() {
    address.selection = TextSelection(
      baseOffset: 0,
      extentOffset: address.text.length,
    );
  }

  void onFocus() {
    if (focus.hasFocus) {
      selectAddress();
    } else {
      address.text = location;
    }
  }

  void update(Map state) {
    setState(() {
      location = state['uri'] as String;
      if (!focus.hasFocus && address.text != location) address.text = location;
      back = state['back'] as bool;
      forward = state['forward'] as bool;
      loading = state['loading'] as bool;
      progress = state['progress'] as double;
      tabs = state['tabs'] as int;
    });
  }

  void action(String name, [String? value]) {
    focus.unfocus();
    channel.invokeMethod<void>(name, value);
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    focus.dispose();
    address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 480;
    final colors = Theme.of(context).colorScheme;
    final field = SizedBox(
      height: 40,
      child: TextField(
        controller: address,
        focusNode: focus,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        enableSuggestions: false,
        onTap: () => channel.invokeMethod<void>('editAddress'),
        maxLines: 1,
        style: const TextStyle(fontSize: 15),
        decoration: InputDecoration(
          hintText: '搜索或输入网址',
          hintStyle: TextStyle(color: colors.onSurfaceVariant),
          filled: true,
          fillColor: colors.surfaceContainerHigh,
          prefixIcon: const Icon(Icons.language, size: 19),
          prefixIconConstraints: const BoxConstraints(minWidth: 37),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: colors.primary),
          ),
        ),
        onSubmitted: (value) {
          if (value.trim().isNotEmpty) action('navigate', value.trim());
        },
      ),
    );
    Widget button(
      IconData icon,
      String label,
      String method, {
      bool enabled = true,
    }) => IconButton(
      tooltip: label,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      onPressed: enabled ? () => action(method) : null,
      icon: Icon(icon, size: 22),
    );
    final navigation = [
      button(Icons.arrow_back, '后退', 'back', enabled: back),
      button(Icons.arrow_forward, '前进', 'forward', enabled: forward),
      button(
        loading ? Icons.close : Icons.refresh,
        loading ? '停止' : '刷新',
        'reload',
      ),
    ];
    final tabControls = [
      button(Icons.add, '新建标签页', 'newTab'),
      IconButton(
        tooltip: '标签页 ($tabs)',
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        onPressed: () => action('tabs'),
        icon: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minWidth: 23, minHeight: 23),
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
    ];
    return Material(
      color: colors.surface,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: narrow
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        field,
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [...navigation, ...tabControls],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        ...navigation,
                        Expanded(child: field),
                        ...tabControls,
                      ],
                    ),
            ),
          ),
          SizedBox(
            height: 2,
            child: loading
                ? LinearProgressIndicator(value: progress)
                : Divider(height: 1, color: colors.outlineVariant),
          ),
        ],
      ),
    );
  }
}
