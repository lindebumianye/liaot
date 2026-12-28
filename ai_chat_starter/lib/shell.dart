import 'chinese_text_menu.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'ai_commands.dart';
import 'chat_page.dart';
import 'typing_indicator.dart';
import 'chat_store.dart';
import 'dev_config.dart';
import 'font_settings.dart';
import 'dev_editor.dart';
import 'llm_client.dart';
import 'provider_store.dart';
import 'providers_page.dart';

/// 全局外壳：
/// 展开 → 侧栏占屏幕一半（可调），侧栏再左右对半（可调）：左边切页面、右边切会话，两栏独立滚动；
/// 收起 → 只剩一列小正方形按钮，会话方块可直接点，快速切换。
/// 开发者模式 → 侧栏成为实时预览，主区显示编辑面板；保存立即生效，取消回滚。
class AppShell extends StatefulWidget {
  final ValueNotifier<UiConfig> config;
  final VoidCallback? onSwitchToWorkbench;
  const AppShell({super.key, required this.config, this.onSwitchToWorkbench});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _providerStore = ProviderStore();
  final _chatStore = ChatStore();
  final _uiStore = UiConfigStore();

  UiConfig get _cfg => widget.config.value;

  int _pageIndex = 0;
  bool _collapsed = false;
  bool _sizeInited = false;
  int _configToken = 0;

  List<ChatSession> _sessions = [];
  String? _activeSessionId;
  ProviderConfig? _activeProvider;

  // 界面配置：_cfg 已生效，_draft 仅编辑态使用（_cfg 来自 widget.config.value）
  UiConfig _draft = UiConfig.defaults();
  bool _devMode = false;
  String? _selectedKey;
  int _devRevision = 0;

  // 两栏各自独立的滚动控制器
  final _navScroll = ScrollController();
  final _sessionScroll = ScrollController();
  final _collapsedSessionScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _reloadAll();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_sizeInited) {
      _collapsed = MediaQuery.of(context).size.width < 640;
      _sizeInited = true;
    }
  }

  Future<void> _reloadAll() async {
    _draft = _cfg.copy();
    await _reloadSessions();
    await _reloadConfig();
    if (mounted) setState(() {});
  }

  Future<void> _reloadSessions() async {
    final list = await _chatStore.load();
    final id = await _chatStore.ensureActive(list);
    if (!mounted) return;
    setState(() {
      _sessions = list;
      _activeSessionId = id;
    });
  }

  Future<void> _reloadConfig() async {
    final list = await _providerStore.load();
    final active = await _providerStore.active(list);
    if (active != null && active.id != await _providerStore.activeId()) {
      await _providerStore.setActiveId(active.id);
    }
    if (!mounted) return;
    setState(() {
      _activeProvider = active;
      _configToken = active?.toJson().toString().hashCode ?? 0;
    });
  }

  // ---------- 开发者模式 ----------

  void _onNavTap(int i) {
    if (i == 3 && !_devMode) {
      // 进入开发者模式：以当前生效配置为草稿开始编辑（取消可回滚）
      _draft = _cfg.copy();
      _devMode = true;
      _selectedKey = null;
    } else if (_devMode) {
      // 已在编辑态：再点「开发者模式」或切走其它页面都取消本次编辑，草稿作废
      _devMode = false;
      _draft = _cfg.copy();
      _selectedKey = null;
    }
    setState(() => _pageIndex = i);
  }

  void _onDevChanged() => setState(() {});

  Future<void> _onDevSave() async {
    final saved = _draft.copy();
    // 字体设置是全局即时生效的（不进草稿），保存草稿时不能被旧草稿回滚
    final live = widget.config.value;
    saved.fontFamily = live.fontFamily;
    saved.fontScale = live.fontScale;
    saved.textBold = live.textBold;
    await _uiStore.save(saved);
    if (!mounted) return;
    widget.config.value = saved; // 立即生效（含主题）
    setState(() {
      _draft = saved.copy();
      _devMode = false;
      _selectedKey = null;
      _pageIndex = 0;
    });
  }

  void _onDevCancel() {
    setState(() {
      _devMode = false;
      _draft = _cfg.copy();
      _selectedKey = null;
      _pageIndex = 0;
    });
  }

  void _onDevReset() {
    _draft = UiConfig.defaults();
    _devRevision++;
    _selectedKey = null;
    setState(() {});
  }

  void _onSelectElement(String key) {
    setState(() => _selectedKey = key);
  }

  /// AI 命令执行引擎：把模型输出的结构化命令落到界面配置 / 会话 / 导航上，
  /// 与开发者模式共用同一套配置对象，因此执行完立即生效。
  Future<List<String>> _executeCommands(List<AiCommand> cmds) async {
    final results = <String>[];
    final cfg = widget.config.value.copy();
    var uiChanged = false;

    double clamp(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);

    for (final c in cmds) {
      switch (c.action) {
        // ---- 界面尺寸与占比 ----
        case 'set_sidebar_ratio':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.sidebarRatio = clamp(v, 0.2, 0.8);
            uiChanged = true;
            results.add('✓ 侧栏占比 → ${(cfg.sidebarRatio * 100).toStringAsFixed(0)}%');
          }
          break;
        case 'set_nav_pane_ratio':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.navPaneRatio = clamp(v, 0.2, 0.8);
            uiChanged = true;
            results.add('✓ 左栏占比 → ${(cfg.navPaneRatio * 100).toStringAsFixed(0)}%');
          }
          break;
        case 'set_collapsed_width':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.collapsedWidth = clamp(v, 40, 140);
            uiChanged = true;
            results.add('✓ 收起宽度 → ${cfg.collapsedWidth.toStringAsFixed(0)}');
          }
          break;
        case 'set_item_height':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.itemHeight = clamp(v, 28, 90);
            uiChanged = true;
            results.add('✓ 按钮行高 → ${cfg.itemHeight.toStringAsFixed(0)}');
          }
          break;
        case 'set_square_size':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.squareSize = clamp(v, 20, 100);
            uiChanged = true;
            results.add('✓ 小方块 → ${cfg.squareSize.toStringAsFixed(0)}');
          }
          break;
        case 'set_header_height':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.headerHeight = clamp(v, 36, 100);
            uiChanged = true;
            results.add('✓ 标题栏高 → ${cfg.headerHeight.toStringAsFixed(0)}');
          }
          break;
        case 'set_icon_size':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.iconSize = clamp(v, 10, 40);
            uiChanged = true;
            results.add('✓ 图标大小 → ${cfg.iconSize.toStringAsFixed(0)}');
          }
          break;
        case 'set_font_size':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.fontSize = clamp(v, 8, 24);
            uiChanged = true;
            results.add('✓ 文字字号 → ${cfg.fontSize.toStringAsFixed(0)}');
          }
          break;
        case 'set_radius':
          final v = numParam(c, 'value');
          if (v != null) {
            cfg.radius = clamp(v, 0, 30);
            uiChanged = true;
            results.add('✓ 圆角 → ${cfg.radius.toStringAsFixed(0)}');
          }
          break;

        // ---- 主题配色 ----
        case 'set_theme_color':
          final v = parseThemeColor(strParam(c, 'color') ?? '');
          if (v == null) {
            results.add('✗ 无法识别颜色：${strParam(c, 'color') ?? ""}');
          } else {
            cfg.themeSeed = v;
            uiChanged = true;
            results.add('✓ 主题主色 → #${(v & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}');
          }
          break;
        case 'set_theme_mode':
          final m = (strParam(c, 'mode') ?? '').toLowerCase();
          final zh = {'浅色': 'light', '亮色': 'light', '深色': 'dark', '暗色': 'dark', '跟随系统': 'system'};
          final mode = zh[m] ?? (['light', 'dark', 'system'].contains(m) ? m : '');
          if (mode.isEmpty) {
            results.add('✗ 明暗模式只支持 light / dark / system');
          } else {
            cfg.themeMode = mode;
            uiChanged = true;
            results.add('✓ 明暗模式 → $mode');
          }
          break;

        // ---- 位置与文案 ----
        case 'set_offset':
          final e = strParam(c, 'element') ?? '';
          if (!kDevElements.containsKey(e)) {
            results.add('✗ 未知元素：$e');
            break;
          }
          final x = numParam(c, 'x');
          final y = numParam(c, 'y');
          if (x != null) cfg.dx[e] = clamp(x, -120, 120);
          if (y != null) cfg.dy[e] = clamp(y, -120, 120);
          uiChanged = true;
          results.add('✓ ${kDevElements[e]} 偏移 → (${cfg.offsetX(e).toStringAsFixed(0)}, ${cfg.offsetY(e).toStringAsFixed(0)})');
          break;
        case 'set_label':
          final k = strParam(c, 'key') ?? '';
          final v = strParam(c, 'value');
          if (!kDefaultLabels.containsKey(k) || v == null) {
            results.add('✗ 未知文案 key 或缺少 value');
            break;
          }
          cfg.labels[k] = v;
          uiChanged = true;
          results.add('✓ 文案 $k → $v');
          break;

        // ---- 侧栏与页面 ----
        case 'expand_sidebar':
          _collapsed = false;
          results.add('✓ 已展开侧边栏');
          break;
        case 'collapse_sidebar':
          _collapsed = true;
          results.add('✓ 已收起侧边栏');
          break;
        case 'goto_page':
          final p = (strParam(c, 'page') ?? '').toLowerCase();
          final names = {
            'chat': '聊天',
            'providers': '接入点',
            'help': '使用帮助',
            'dev': '开发者模式',
          };
          if (!names.containsKey(p)) {
            results.add('✗ 未知页面：$p（作品/大纲/章节已移到写作工作台，请切换模式）');
            break;
          }
          // 与 IndexedStack 子项顺序一一对应：0 聊天 / 1 接入点 / 2 使用帮助 / 3 开发者模式
          _onNavTap(switch (p) {
            'providers' => 1,
            'help' => 2,
            'dev' => 3,
            _ => 0,
          });
          results.add('✓ 已切换到「${names[p]}」');
          break;
        case 'toggle_dev_mode':
          if (_devMode) {
            _onDevCancel();
            results.add('✓ 已退出开发者模式');
          } else {
            _onNavTap(3);
            results.add('✓ 已进入开发者模式');
          }
          break;

        // ---- 会话管理 ----
        case 'new_session':
          await _newSession();
          results.add('✓ 已新建会话');
          break;
        case 'switch_session':
          final s = _findSession(c);
          if (s == null) {
            results.add('✗ 找不到指定会话');
          } else {
            await _switchSession(s.id);
            results.add('✓ 已切到「${s.title}」');
          }
          break;
        case 'rename_session':
          final s = _findSession(c);
          final name = strParam(c, 'name') ?? '';
          if (s == null || name.trim().isEmpty) {
            results.add('✗ 找不到会话或缺少 name');
            break;
          }
          s.title = name.trim();
          await _chatStore.save(_sessions);
          results.add('✓ 已重命名为「${s.title}」');
          break;
        case 'delete_session':
          final s = _findSession(c);
          if (s == null) {
            results.add('✗ 找不到指定会话，未删除');
            break;
          }
          final title = s.title;
          _sessions.removeWhere((e) => e.id == s.id);
          if (_sessions.isEmpty) _sessions.add(ChatSession.create());
          if (_activeSessionId == s.id) _activeSessionId = _sessions.first.id;
          await _chatStore.save(_sessions);
          await _chatStore.setActiveId(_activeSessionId);
          results.add('✓ 已删除会话「$title」');
          break;
      }
    }

    if (uiChanged) {
      await _uiStore.save(cfg);
      widget.config.value = cfg; // 主题与布局立即生效
      if (_devMode) _draft = cfg.copy();
    }
    if (mounted) setState(() {});
    return results;
  }

  ChatSession? _findSession(AiCommand c) {
    final idx = numParam(c, 'index');
    if (idx != null) {
      final i = idx.toInt() - 1;
      if (i >= 0 && i < _sessions.length) return _sessions[i];
    }
    final title = strParam(c, 'title');
    if (title != null) {
      for (final s in _sessions) {
        if (s.title == title || s.title.contains(title)) return s;
      }
    }
    return null;
  }

  void _dragOuterHandle(double dx, double screenWidth, UiConfig cfg) {
    cfg.sidebarRatio = (cfg.sidebarRatio + dx / screenWidth).clamp(0.2, 0.8);
    _onDevChanged();
  }

  void _dragInnerHandle(double dx, double sidebarWidth, UiConfig cfg) {
    if (sidebarWidth <= 0) return;
    cfg.navPaneRatio = (cfg.navPaneRatio + dx / sidebarWidth).clamp(0.2, 0.8);
    _onDevChanged();
  }

  Widget _dragHandle({required ValueChanged<double> onDrag}) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
        child: Container(
          width: 10,
          height: double.infinity,
          color: Colors.transparent,
          alignment: Alignment.center,
          child: Container(
            width: 4,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.tertiary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  // ---------- 会话操作 ----------

  Future<void> _switchSession(String id) async {
    await _chatStore.setActiveId(id);
    if (!mounted) return;
    setState(() {
      _activeSessionId = id;
      if (!_devMode) _pageIndex = 0;
    });
  }

  Future<void> _newSession() async {
    final s = ChatSession.create();
    _sessions.insert(0, s);
    await _chatStore.save(_sessions);
    await _chatStore.setActiveId(s.id);
    if (!mounted) return;
    setState(() {
      _activeSessionId = s.id;
      if (!_devMode) _pageIndex = 0;
    });
  }

  Future<void> _deleteSession(ChatSession s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('将删除「${s.title}」及其全部消息。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    _sessions.removeWhere((e) => e.id == s.id);
    if (_sessions.isEmpty) _sessions.add(ChatSession.create());
    if (_activeSessionId == s.id) _activeSessionId = _sessions.first.id;
    await _chatStore.save(_sessions);
    await _chatStore.setActiveId(_activeSessionId);
    if (mounted) setState(() {});
  }

  Future<void> _renameSession(ChatSession s) async {
    final controller = TextEditingController(text: s.title == '新会话' ? '' : s.title);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '会话标题', border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text), child: const Text('保存')),
        ],
      ),
    );
    if (name == null) return;
    final v = name.trim();
    if (v.isEmpty) return;
    s.title = v;
    await _chatStore.save(_sessions);
    if (mounted) setState(() {});
  }

  Future<void> _sessionMenu(ChatSession s) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('重命名'),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: Colors.red),
            title: const Text('删除', style: TextStyle(color: Colors.red)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (action == 'rename') await _renameSession(s);
    if (action == 'delete') await _deleteSession(s);
  }

  // 作品/大纲/章节三页已迁到写作工作台，聊天模式只保留这 4 页
  static const _navIcons = [
    Icons.chat_bubble_outline,
    Icons.hub_outlined,
    Icons.help_outline,
    Icons.tune,
  ];
  static const _navLabelKeys = ['nav_chat', 'nav_providers', 'nav_help', 'nav_dev'];

  // ---------- 收起态 ----------

  Widget _square({
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    required UiConfig cfg,
    required String devKey,
    VoidCallback? onLongPress,
    String? label,
    String? tooltip,
    Color? color,
  }) {
    final theme = Theme.of(context);
    final size = math.min(cfg.squareSize, cfg.collapsedWidth - 12);
    return DevSelectable(
      devKey: devKey,
      cfg: cfg,
      devMode: _devMode,
      selectedKey: _selectedKey,
      onSelect: _onSelectElement,
      child: Tooltip(
        message: tooltip ?? label ?? '',
        child: Material(
          color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(cfg.radius),
          child: InkWell(
            borderRadius: BorderRadius.circular(cfg.radius),
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: label != null
                    ? Text(label,
                        style: TextStyle(
                            fontSize: cfg.fontSize,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? theme.colorScheme.onPrimaryContainer
                                : color ?? theme.colorScheme.onSurfaceVariant))
                    : Icon(icon,
                        size: cfg.iconSize + 1,
                        color: selected
                            ? theme.colorScheme.primary
                            : color ?? theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _collapsedBody(ThemeData theme, UiConfig cfg) {
    return Column(children: [
      SizedBox(
        height: cfg.headerHeight,
        child: Center(
          child: _square(
            icon: Icons.menu_open,
            selected: false,
            onTap: () => setState(() => _collapsed = false),
            cfg: cfg,
            devKey: 'sidebar_toggle',
            tooltip: cfg.label('expand'),
          ),
        ),
      ),
      Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
      const SizedBox(height: 6),
      if (widget.onSwitchToWorkbench != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: _square(
            icon: Icons.dashboard_customize_outlined,
            selected: false,
            onTap: widget.onSwitchToWorkbench!,
            cfg: cfg,
            devKey: 'nav_workbench',
            tooltip: '切换到写作工作台',
          ),
        ),
      for (var i = 0; i < _navIcons.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: _square(
            icon: _navIcons[i],
            selected: _pageIndex == i,
            onTap: () => _onNavTap(i),
            cfg: cfg,
            devKey: _navLabelKeys[i],
            tooltip: cfg.label(_navLabelKeys[i]),
          ),
        ),
      Divider(height: 9, color: theme.dividerColor.withValues(alpha: 0.4)),
      Expanded(
        child: DevSelectable(
          devKey: 'square',
          cfg: cfg,
          devMode: _devMode,
          selectedKey: _selectedKey,
          onSelect: _onSelectElement,
          child: ListView.builder(
            controller: _collapsedSessionScroll,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemExtent: cfg.squareSize + 4,
            itemCount: _sessions.length,
            itemBuilder: (_, i) => _square(
              icon: Icons.chat_bubble_outline,
              selected: _sessions[i].id == _activeSessionId,
              label: '${i + 1}',
              onTap: () => _switchSession(_sessions[i].id),
              onLongPress: () => _sessionMenu(_sessions[i]),
              tooltip: _sessions[i].title,
              cfg: cfg,
              devKey: 'square',
            ),
          ),
        ),
      ),
      Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: _square(
          icon: Icons.add,
          selected: false,
          onTap: _newSession,
          tooltip: cfg.label('new_session'),
          cfg: cfg,
          devKey: 'new_session',
        ),
      ),
    ]);
  }

  // ---------- 展开态 ----------

  Widget _paneHeader(ThemeData theme, UiConfig cfg,
      {required IconData icon, required String title, Widget? trailing}) {
    return SizedBox(
      height: cfg.headerHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Row(children: [
          Icon(icon, size: cfg.iconSize, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: cfg.fontSize + 1, fontWeight: FontWeight.w700)),
          ),
          if (trailing != null) trailing,
        ]),
      ),
    );
  }

  Widget _navPane(ThemeData theme, UiConfig cfg) {
    return Column(children: [
      _paneHeader(theme, cfg,
          icon: Icons.menu,
          title: cfg.label('app_title'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              onPressed: () => FontSettingsDialog.show(context),
              icon: Icon(Icons.text_fields, size: cfg.iconSize + 1),
              tooltip: '字体与显示清晰度',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            if (widget.onSwitchToWorkbench != null)
              IconButton(
                onPressed: widget.onSwitchToWorkbench,
                icon: Icon(Icons.dashboard_customize_outlined, size: cfg.iconSize + 1),
                tooltip: '切换到写作工作台',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              ),
            DevSelectable(
              devKey: 'sidebar_toggle',
              cfg: cfg,
              devMode: _devMode,
              selectedKey: _selectedKey,
              onSelect: _onSelectElement,
              child: IconButton(
                onPressed: () => setState(() => _collapsed = true),
                icon: Icon(Icons.menu_open, size: cfg.iconSize + 1),
                tooltip: cfg.label('collapse'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              ),
            ),
          ])),
      Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
      Expanded(
        child: ListView.builder(
          controller: _navScroll,
          padding: const EdgeInsets.only(top: 8),
          itemExtent: cfg.itemHeight,
          itemCount: _navIcons.length + 1,
          itemBuilder: (_, i) {
            if (i == _navIcons.length) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 0),
                child: Text(
                  _activeProvider == null
                      ? '${cfg.label('current_provider')}：未配置接入点'
                      : '${cfg.label('current_provider')}：${_activeProvider!.name}\n${_activeProvider!.model}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: cfg.fontSize - 2, color: theme.colorScheme.onSurfaceVariant),
                ),
              );
            }
            final navKey = _navLabelKeys[i];
            return _navRow(i, theme, cfg, navKey: navKey);
          },
        ),
      ),
    ]);
  }

  Widget _navRow(int i, ThemeData theme, UiConfig cfg, {required String navKey}) {
    final selected = _pageIndex == i;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: DevSelectable(
        devKey: navKey,
        cfg: cfg,
        devMode: _devMode,
        selectedKey: _selectedKey,
        onSelect: _onSelectElement,
        child: Material(
          color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(cfg.radius),
          child: InkWell(
            borderRadius: BorderRadius.circular(cfg.radius),
            onTap: () => _onNavTap(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(children: [
                Icon(_navIcons[i],
                    size: cfg.iconSize,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(cfg.label(navKey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: cfg.fontSize,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                          color: selected
                              ? theme.colorScheme.onPrimaryContainer
                              : theme.colorScheme.onSurface)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sessionPane(ThemeData theme, UiConfig cfg) {
    return Column(children: [
      _paneHeader(theme, cfg,
          icon: Icons.forum_outlined,
          title: cfg.label('pane_sessions'),
          trailing: DevSelectable(
            devKey: 'new_session',
            cfg: cfg,
            devMode: _devMode,
            selectedKey: _selectedKey,
            onSelect: _onSelectElement,
            child: IconButton(
              onPressed: _newSession,
              icon: Icon(Icons.add, size: cfg.iconSize + 1),
              tooltip: cfg.label('new_session'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
          )),
      Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
      Expanded(
        child: _sessions.isEmpty
            ? Center(
                child: Text('点右上角 + ${cfg.label('new_session')}',
                    style: TextStyle(fontSize: cfg.fontSize)))
            : ListView.builder(
                controller: _sessionScroll,
                padding: const EdgeInsets.only(top: 8),
                itemExtent: cfg.itemHeight,
                itemCount: _sessions.length,
                itemBuilder: (_, i) => _sessionRow(_sessions[i], theme, cfg),
              ),
      ),
    ]);
  }

  Widget _sessionRow(ChatSession s, ThemeData theme, UiConfig cfg) {
    final selected = s.id == _activeSessionId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: DevSelectable(
        devKey: 'session_row',
        cfg: cfg,
        devMode: _devMode,
        selectedKey: _selectedKey,
        onSelect: _onSelectElement,
        child: Tooltip(
          message: s.title,
          child: Material(
            color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(cfg.radius),
            child: InkWell(
              borderRadius: BorderRadius.circular(cfg.radius),
              onTap: () => _switchSession(s.id),
              onLongPress: () => _sessionMenu(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(children: [
                  Icon(selected ? Icons.chat_bubble : Icons.chat_bubble_outline,
                      size: cfg.iconSize - 1,
                      color: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: cfg.fontSize,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                            color: selected
                                ? theme.colorScheme.onPrimaryContainer
                                : theme.colorScheme.onSurface)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _expandedBody(ThemeData theme, UiConfig cfg, double sidebarWidth) {
    final leftWidth = sidebarWidth * cfg.navPaneRatio;
    return Stack(children: [
      Row(children: [
        SizedBox(width: leftWidth, child: _navPane(theme, cfg)),
        Container(width: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
        Expanded(child: _sessionPane(theme, cfg)),
      ]),
      if (_devMode)
        Positioned(
          left: math.max(0, leftWidth - 5),
          top: 0,
          bottom: 0,
          width: 10,
          child: _dragHandle(
            onDrag: (dx) => _dragInnerHandle(dx, sidebarWidth, cfg),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final cfg = _devMode ? _draft : _cfg; // 编辑态用草稿做实时预览
    final expandedWidth = screenWidth * cfg.sidebarRatio;
    final sidebarWidth = _collapsed ? cfg.collapsedWidth : expandedWidth;

    return Scaffold(
      body: Stack(children: [
        Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            width: sidebarWidth,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              border: Border(right: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4))),
            ),
            child: ClipRect(
              child: SafeArea(
                right: false,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: _collapsed
                      ? SizedBox(
                          key: const ValueKey('collapsed'),
                          width: cfg.collapsedWidth,
                          child: _collapsedBody(theme, cfg))
                      : SizedBox(
                          key: const ValueKey('expanded'),
                          width: expandedWidth,
                          child: _expandedBody(theme, cfg, expandedWidth)),
                ),
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              left: false,
              child: IndexedStack(
                index: _pageIndex,
                children: [
                  _activeSessionId == null
                      ? const SoftLoading(label: '正在准备会话…')
                      : ChatPage(
                          key: ValueKey('chat_${_activeSessionId}_$_configToken'),
                          store: _providerStore,
                          chatStore: _chatStore,
                          sessionId: _activeSessionId!,
                          onTitleChanged: _reloadSessions,
                          ui: cfg,
                          devMode: _devMode,
                          selectedKey: _selectedKey,
                          onSelect: _onSelectElement,
                          controlEnabled: _cfg.aiControlEnabled,
                          sessions: _sessions,
                          providerName: _activeProvider?.name,
                          onCommands: _executeCommands,
                        ),
                  ProvidersPage(store: _providerStore, onChanged: _reloadConfig, ui: cfg),
                  HelpPage(ui: cfg),
                  DevEditorPage(
                    key: ValueKey('dev_$_devRevision'),
                    cfg: cfg,
                    onChanged: _onDevChanged,
                    onSave: _onDevSave,
                    onCancel: _onDevCancel,
                    onReset: _onDevReset,
                    selectedKey: _selectedKey,
                    onSelect: _onSelectElement,
                  ),
                ],
              ),
            ),
          ),
        ]),
        if (_devMode && !_collapsed)
          Positioned(
            left: math.max(0, sidebarWidth - 5),
            top: 0,
            bottom: 0,
            width: 10,
            child: _dragHandle(
              onDrag: (dx) => _dragOuterHandle(dx, screenWidth, cfg),
            ),
          ),
      ]),
    );
  }

  @override
  void dispose() {
    _navScroll.dispose();
    _sessionScroll.dispose();
    _collapsedSessionScroll.dispose();
    super.dispose();
  }
}

/// 第三页（索引 2）：使用说明
class HelpPage extends StatelessWidget {
  final UiConfig ui;
  const HelpPage({super.key, required this.ui});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      SizedBox(
        height: ui.headerHeight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Icon(Icons.help_outline, size: ui.iconSize + 2, color: theme.colorScheme.primary),
            const SizedBox(width: 10),
            Text(ui.label('help_title'),
                style: TextStyle(fontSize: ui.fontSize + 3, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            _Hint('手机 + 桌面', '同一套 Flutter 代码覆盖 Android / iOS / Windows / macOS / Linux。布局规则在所有平台一致：展开侧栏占屏幕一半，另一半是会话界面；手机窄屏默认收起，桌面宽屏默认展开。'),
            _Hint('两种模式', '日常聊天模式与写作工作台模式可一键切换（侧栏顶部按钮或收起态小方块），重启会回到上次使用的模式。作品、大纲、章节、人物卡、世界观、事件都在写作工作台里；聊天模式只保留聊天、接入点、使用帮助、开发者模式四项。'),
            _Hint('字体与显示', '聊天模式侧栏顶部、工作台顶栏的「文字 Aa」图标，或开发者模式的「界面字体与清晰度设置…」打开：可切换界面字体（默认微软雅黑 UI）、全局文字缩放（默认 106%）、清晰字重。字体取自 Windows 自带字体，改动立即生效并重启保留。'),
            _Hint('开发者模式', '侧栏最后一项（第 4 项）「开发者模式」进入编辑：拖拽分隔线调占比、滑块调按钮与文字尺寸、点侧栏元素或下拉选元素后调 X/Y 偏移、逐条编辑显示文字。左侧栏就是实时预览。点「保存并生效」立即应用，「取消」或切走页面即回滚，「恢复默认」只改草稿，需再点保存。'),
            _Hint('侧栏怎么分', '展开后侧栏左右对半：左边是切页按钮，右边是会话标题按钮，点一下即切换会话。两栏行高一致、顶部对齐，但各自独立滚动——滑动会话列表时切页按钮不会跟着动。'),
            _Hint('收起态', '收起后只剩一列小正方形按钮：上方切页方块，下方每个会话一个编号方块，直接点就能快速切换，不用展开。长按会话方块可重命名或删除。'),
            _Hint('会话管理', '右侧栏顶部「+」新建会话；会话标题默认取第一条消息的前 14 字，过长单行省略、悬停或长按看全称；长按可重命名、删除。切换会话不丢聊天记录，消息存在本机。'),
            _Hint('零内置', '应用不预置任何厂商地址、模型名或 API Key。「接入点」页添加你自己的 OpenAI 兼容服务，可保存多套并随时切换。'),
            _Hint('三步开始', '① 接入点页点「添加」；② 填服务地址与鉴权，点「拉取模型列表」从 GET /models 选模型；③ 保存后点「测试连接」，再回「聊天」发消息。'),
            _Hint('地址怎么填', '填到 /v1 那一层即可，或填完整 /chat/completions。应用只做「去尾斜杠 → 拼 /chat/completions」，不会自作主张补 /v1，/compatible-mode/v1 这类路径也能用。/models 会拼在同一根地址下。'),
            _Hint('鉴权方式', '默认 Authorization: Bearer <Key>；本地服务可关掉 Bearer 并留空 Key；若网关要求 api-key / x-api-key，用「自定义请求头」填 {"api-key":"你的密钥"}，拉取模型时同样生效。'),
            _Hint('常见形态', '云厂商 OpenAI 兼容模式、one-api / new-api 网关、Ollama（http://127.0.0.1:11434/v1）、LM Studio、vLLM 自建服务都可以。'),
            _Hint('手机连本地服务', 'Android 模拟器用 10.0.2.2，真机用局域网 IP，电脑需监听 0.0.0.0 并放行防火墙；Android 用 http:// 明文地址还需在 AndroidManifest.xml 的 application 上加 android:usesCleartextTraffic="true"。'),
            _Hint('报错速查', '401 查 Bearer 开关与 Key；404 查模型名或地址是否少了 /v1；流式卡住多为中间代理开了缓冲；测试连接会回显服务端错误原文。'),
            _Hint('密钥边界', 'Key 仅保存在本机，App 直连你自己的服务。若要对外分发且由你统一提供额度，需要补一层后端代理把额度 Key 放服务端。'),
          ],
        ),
      ),
    ]);
  }
}

class _Hint extends StatelessWidget {
  final String title;
  final String body;
  const _Hint(this.title, this.body);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary)),
          const SizedBox(height: 6),
          Text(body, style: const TextStyle(fontSize: 12, height: 1.55)),
        ]),
      ),
    );
  }
}
