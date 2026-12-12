// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const channel = MethodChannel('denial/epiphany');

class BrowserPanels extends StatefulWidget {
  final String initial;
  final Map state;
  final Future<void> Function(String, [Object?]) action;
  const BrowserPanels({
    super.key,
    required this.initial,
    required this.state,
    required this.action,
  });

  @override
  State<BrowserPanels> createState() => _BrowserPanelsState();
}

class _BrowserPanelsState extends State<BrowserPanels> {
  static const titles = {
    'menu': '浏览器',
    'tabs': '标签页',
    'bookmarks': '书签',
    'history': '历史记录',
    'downloads': '本次下载',
    'settings': '浏览设置',
    'engines': '搜索引擎',
  };
  late String page = widget.initial;
  Map prefs = {};
  List<Map> items = [];
  bool undo = false;
  bool busy = false;
  String filter = '';
  String? notice;
  int request = 0;
  Timer? refresh, debounce, hide;
  final search = TextEditingController();
  Map get state => widget.state;
  bool get private => state['private'] == true;
  String get url => state['webUrl'] ?? '';
  ColorScheme get colors => Theme.of(context).colorScheme;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(BrowserPanels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((page == 'tabs' && state['tabs'] != oldWidget.state['tabs']) ||
        (page == 'menu' && state['webUrl'] != oldWidget.state['webUrl'])) {
      load();
    }
  }

  @override
  void dispose() {
    refresh?.cancel();
    debounce?.cancel();
    hide?.cancel();
    search.dispose();
    super.dispose();
  }

  void message(String text) {
    if (!mounted) return;
    hide?.cancel();
    setState(() => notice = text);
    hide = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => notice = null);
    });
  }

  Future<void> load() async {
    final ticket = ++request;
    refresh?.cancel();
    try {
      if (page == 'menu' || page == 'settings' || page == 'engines') {
        final data = await channel.invokeMethod<Map>('preferences');
        if (mounted && ticket == request) setState(() => prefs = data!);
      } else {
        final data = await channel.invokeListMethod<Map>(
          page,
          page == 'history' ? filter : null,
        );
        if (!mounted || ticket != request) return;
        setState(() => items = data ?? []);
        if (page == 'downloads')
          refresh = Timer(const Duration(seconds: 1), load);
      }
      if (mounted &&
          ticket == request &&
          (page == 'menu' || page == 'tabs') &&
          !private) {
        final canUndo = await channel.invokeMethod<bool>('canUndo');
        if (mounted && ticket == request)
          setState(() => undo = canUndo == true);
      }
    } on PlatformException {
      if (ticket == request) message('读取失败，请重试');
    }
  }

  void show(String next) {
    FocusManager.instance.primaryFocus?.unfocus();
    debounce?.cancel();
    setState(() {
      page = next;
      items = [];
      filter = '';
      search.clear();
      notice = null;
    });
    load();
  }

  void back() {
    if (page == widget.initial) {
      widget.action('focusPage');
    } else {
      show(page == 'engines' ? 'settings' : 'menu');
    }
  }

  Future<void> change(String key, [Object? value, String? success]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await channel.invokeMethod(key, value);
      if (!mounted) return;
      if (key == 'engine') {
        show('settings');
      } else {
        await load();
      }
      if (success != null) message(success);
    } on PlatformException {
      message('操作失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(
    String title,
    String detail,
    String key, [
    Object? arg,
  ]) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.all(10),
        scrollable: true,
        contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(detail, maxLines: 3, overflow: TextOverflow.ellipsis),
          ],
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await change(key, arg, '已完成');
  }

  Widget icon(IconData data, String label, VoidCallback? tap) => IconButton(
    tooltip: label,
    icon: Icon(data, size: 21),
    onPressed: tap,
    style: IconButton.styleFrom(
      minimumSize: const Size(40, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );

  Widget tool(
    IconData data,
    String label,
    VoidCallback? tap, {
    bool active = false,
  }) {
    final color = tap == null
        ? colors.outline
        : active
        ? colors.primary
        : colors.onSurface;
    return Material(
      color: active ? colors.primaryContainer : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(data, color: color, size: 21),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget menu() {
    final zoom = ((state['zoom'] ?? 1.0) * 100).round();
    final saved = prefs['saved'] == true;
    final reading = state['reader'] == true;
    final muted = state['muted'] == true;
    final tiles = [
      if (!private) ...[
        tool(
          saved ? Icons.star : Icons.star_border,
          saved ? '取消收藏' : '添加书签',
          url.isEmpty || prefs.isEmpty
              ? null
              : () => change(
                  saved ? 'removeBookmark' : 'addBookmark',
                  url,
                  saved ? '已移除书签' : '已添加书签',
                ),
          active: saved,
        ),
        tool(Icons.bookmarks_outlined, '书签', () => show('bookmarks')),
        tool(Icons.history, '历史记录', () => show('history')),
      ],
      tool(
        Icons.download_outlined,
        '下载',
        () => show('downloads'),
        active: state['downloading'] == true,
      ),
      tool(Icons.find_in_page_outlined, '页内查找', () => widget.action('find')),
      tool(
        Icons.link,
        '复制链接',
        url.isEmpty ? null : () => change('copy', url, '链接已复制'),
      ),
      tool(Icons.home_outlined, '主页', () => widget.action('home')),
      tool(
        Icons.menu_book_outlined,
        reading ? '退出阅读' : '阅读模式',
        reading || state['readable'] == true
            ? () => widget.action('reader')
            : null,
        active: reading,
      ),
      tool(
        muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
        muted ? '取消静音' : '标签静音',
        () => change('mute'),
        active: muted,
      ),
      if (!private) ...[
        tool(
          Icons.restore_page_outlined,
          '恢复标签',
          undo ? () => widget.action('undo') : null,
        ),
        tool(
          Icons.visibility_off_outlined,
          '无痕窗口',
          () => widget.action('incognito'),
        ),
        tool(Icons.settings_outlined, '设置', () => show('settings')),
      ],
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('网页缩放', style: TextStyle(fontSize: 13)),
            const SizedBox(width: 10),
            icon(
              Icons.remove,
              '缩小',
              zoom > 30 ? () => change('zoom', zoom - 10) : null,
            ),
            TextButton(
              onPressed: () => change('zoom', 100),
              child: Text('$zoom%'),
            ),
            icon(
              Icons.add,
              '放大',
              zoom < 300 ? () => change('zoom', zoom + 10) : null,
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, box) {
            final cols = (box.maxWidth / 78).floor().clamp(2, 6);
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tile in tiles)
                  SizedBox(
                    width: (box.maxWidth - 6 * (cols - 1)) / cols,
                    height: 58,
                    child: tile,
                  ),
              ],
            );
          },
        ),
        if (private)
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              '无痕窗口关闭后不保留本次浏览记录和 Cookie。下载的文件会保留。',
              style: TextStyle(fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget row(
    String title,
    VoidCallback? tap, {
    String? sub,
    Widget? trailing,
    bool selected = false,
    IconData? leading,
  }) => Material(
    color: selected ? colors.secondaryContainer : colors.surface,
    child: InkWell(
      onTap: tap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Row(
            children: [
              if (leading != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(leading, size: 20),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    ),
  );

  Widget settings() {
    if (prefs.isEmpty) return const Center(child: CircularProgressIndicator());
    if (page == 'engines') {
      return ListView(
        children: [
          for (String name in prefs['engines'])
            row(
              name,
              () => change('engine', name),
              selected: prefs['engine'] == name,
              trailing: prefs['engine'] == name
                  ? const Icon(Icons.check)
                  : null,
            ),
        ],
      );
    }
    final flags = {
      if (prefs.containsKey('mobile')) 'mobile': '请求手机版网站',
      'restore': '启动时恢复上次标签页',
      'switch-to-new-tab': '打开链接后切换到新标签',
      'enable-popups': '允许弹窗',
      'enable-itp': '防止跨站跟踪',
      'enable-adblock': '拦截广告',
    };
    return ListView(
      children: [
        row(
          '搜索引擎',
          () => show('engines'),
          sub: prefs['engine'],
          trailing: const Icon(Icons.chevron_right),
        ),
        row(
          '将当前页设为主页',
          url.isEmpty ? null : () => change('setHome', url, '已设置主页'),
          sub: prefs['home'] == '' ? '默认主页' : prefs['home'],
          trailing: prefs['home'] == ''
              ? null
              : icon(Icons.restore, '恢复默认主页', () => change('setHome', '')),
        ),
        for (final flag in flags.entries)
          row(
            flag.value,
            () => change(flag.key, prefs[flag.key] != true),
            sub: flag.key == 'mobile' ? '所有标签页下次加载时生效' : null,
            trailing: Switch(
              value: prefs[flag.key] == true,
              onChanged: (v) => change(flag.key, v),
            ),
          ),
        const Divider(height: 1),
        row('清除缓存', () => confirm('清除网页缓存？', '网页下次可能需要重新加载资源。', 'clearCache')),
        row(
          '清除 Cookie',
          () => confirm('清除所有 Cookie？', '你可能需要重新登录网站。', 'clearCookies'),
        ),
        row(
          '高级设置',
          () => widget.action('advanced'),
          sub: '打开 GNOME Web 偏好设置',
          trailing: const Icon(Icons.open_in_new, size: 18),
        ),
      ],
    );
  }

  Widget item(Map data) {
    final String uri = data['uri'];
    final String title = data['title'] == ''
        ? (uri.startsWith('ephy-about:') ? '新标签页' : uri)
        : data['title'];
    if (page == 'tabs') {
      return row(
        title,
        () => widget.action('selectTab', data['id']),
        sub: uri,
        selected: data['selected'] == true,
        trailing: icon(
          Icons.close,
          '关闭标签页',
          () => change('closeTab', data['id']),
        ),
      );
    }
    if (page == 'downloads') {
      final active = data['active'] == true;
      final size = (data['bytes'] / 1024).toStringAsFixed(1);
      final status = active
          ? '${(data['progress'] * 100).round()}%'
          : data['done'] == true
          ? '已完成'
          : '未完成';
      return row(
        title,
        () => change('copy', uri, '已复制'),
        sub: '$status · $size KB\n$uri',
        trailing: active
            ? icon(
                Icons.close,
                '取消下载',
                () => confirm('取消下载？', title, 'cancelDownload', data['id']),
              )
            : icon(
                Icons.copy_outlined,
                '复制路径',
                () => change('copy', uri, '已复制'),
              ),
      );
    }
    final history = page == 'history';
    final date = history
        ? DateTime.fromMicrosecondsSinceEpoch(data['time'])
              .toString()
              .substring(0, 16)
        : '';
    return row(
      title,
      () => widget.action('navigate', uri),
      sub: history ? '$date\n$uri' : uri,
      trailing: icon(
        Icons.delete_outline,
        '删除',
        () => confirm(
          history ? '删除此记录？' : '删除此书签？',
          title,
          history ? 'deleteHistory' : 'removeBookmark',
          uri,
        ),
      ),
    );
  }

  Widget library() {
    final rows = page == 'bookmarks' && filter.isNotEmpty
        ? items
              .where(
                (e) => '${e['title']} ${e['uri']}'.toLowerCase().contains(
                  filter.toLowerCase(),
                ),
              )
              .toList()
        : items;
    return Column(
      children: [
        if (page == 'history' || page == 'bookmarks')
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: TextField(
              controller: search,
              onTap: () => channel.invokeMethod('editAddress'),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 19),
                hintText: page == 'history' ? '搜索历史 · 最近 300 条匹配' : '搜索书签',
                hintStyle: const TextStyle(fontSize: 13),
              ),
              onChanged: (v) {
                setState(() => filter = v.trim());
                if (page == 'history') {
                  debounce?.cancel();
                  debounce = Timer(const Duration(milliseconds: 240), load);
                }
              },
            ),
          ),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Text(filter.isEmpty ? '暂无${titles[page]}' : '没有匹配项'),
                )
              : ListView.separated(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => item(rows[i]),
                  separatorBuilder: (_, _) => const Divider(height: 1),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: Row(
            children: [
              icon(Icons.arrow_back, '返回', back),
              Expanded(
                child: Text(
                  private && page == 'menu' ? '无痕浏览' : titles[page]!,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (page == 'history')
                icon(
                  Icons.delete_sweep_outlined,
                  '清空历史记录',
                  () => confirm(
                    '清空全部历史记录？',
                    '包括搜索结果以外的记录。此操作无法撤销。',
                    'clearHistory',
                  ),
                ),
              if (page == 'tabs') ...[
                if (undo) icon(Icons.undo, '恢复标签', () => widget.action('undo')),
                icon(Icons.add, '新建标签页', () => widget.action('newTab')),
              ],
              if (page != widget.initial)
                icon(Icons.close, '关闭菜单', () => widget.action('focusPage')),
            ],
          ),
        ),
        const Divider(height: 1),
        if (notice != null)
          Container(
            width: double.infinity,
            color: colors.secondaryContainer,
            padding: const EdgeInsets.all(4),
            child: Text(
              notice!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        Expanded(
          child: KeyedSubtree(
            key: ValueKey(page),
            child: switch (page) {
              'menu' => menu(),
              'settings' || 'engines' => settings(),
              _ => library(),
            },
          ),
        ),
      ],
    );
  }
}
