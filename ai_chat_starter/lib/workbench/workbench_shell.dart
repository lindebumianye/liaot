import '../chinese_text_menu.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../dev_config.dart';
import '../font_settings.dart';
import 'work_style.dart';
import '../llm_client.dart';
import '../provider_store.dart';
import '../providers_page.dart';
import '../shell.dart';
import '../typing_indicator.dart';
import 'ai_patch.dart';
import 'basics.dart';
import 'step_progress.dart';
import 'ai_panel.dart';
import 'entities.dart';
import 'longform_models.dart';
import 'outline_sync_ui.dart';
import 'extras.dart';
import 'verification.dart';
import 'workbench_pages.dart';
import 'workbench_store.dart';

/// 顶层两模式：日常聊天模式 / 写作工作台模式。
class ModeRoot extends StatefulWidget {
  final ValueNotifier<UiConfig> config;
  const ModeRoot({super.key, required this.config});

  @override
  State<ModeRoot> createState() => _ModeRootState();
}

class _ModeRootState extends State<ModeRoot> {
  static const _kMode = 'workbench_mode';
  bool _workbench = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((sp) {
      if (!mounted) return;
      setState(() {
        _workbench = sp.getBool(_kMode) ?? false;
        _ready = true;
      });
    });
  }

  Future<void> _switch(bool toWorkbench) async {
    if (!mounted) return;
    setState(() => _workbench = toWorkbench);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kMode, toWorkbench);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: SoftLoading(label: '正在准备…'));
    }
    return _workbench
        ? WorkbenchShell(
            config: widget.config,
            onExit: () => _switch(false),
          )
        : AppShell(
            config: widget.config,
            onSwitchToWorkbench: () => _switch(true),
          );
  }
}

const List<String> _wbScopes = [
  'detail',
  'outline',
  'chapter',
  'character',
  'foreshadow',
  'world',
  'event',
  'library',
];
const List<IconData> _wbIcons = [
  Icons.info_outline,
  Icons.account_tree_outlined,
  Icons.article_outlined,
  Icons.people_alt_outlined,
  Icons.bookmark_added_outlined,
  Icons.public,
  Icons.timeline,
  Icons.library_books_outlined,
];

/// 非实体页面的中文名（不进 kWbKinds，避免 AI ops 生成/校验把页面当实体）。
const Map<String, String> _wbPageNames = {
  'foreshadow': '伏笔',
  'library': '资料库',
};

String wbScopeLabel(String scope) =>
    _wbPageNames[scope] ?? kWbKindNames[scope] ?? scope;

String wbScopeNavLabel(String scope) =>
    scope == 'event' ? '世界状态' : wbScopeLabel(scope);

class WorkbenchShell extends StatefulWidget {
  final ValueNotifier<UiConfig> config;
  final VoidCallback onExit;
  const WorkbenchShell(
      {super.key, required this.config, required this.onExit});

  @override
  State<WorkbenchShell> createState() => _WorkbenchShellState();
}

class _WorkbenchShellState extends State<WorkbenchShell> {
  final _store = WorkbenchStore();
  int _page = 0;
  bool _collapsed = false;
  bool _ready = false;
  List<ProviderConfig> _providers = [];
  String? _activeProviderId;
  final ValueNotifier<int> _saveSignal = ValueNotifier<int>(0);
  String _jumpQuery = '';
  /// 由大纲页注册：切页前检查未保存内容，返回 false 表示使用者选择留下。
  // 每页各自登记守卫，切页时旧页注销不会清掉新页的守卫
  final Map<String, Future<bool> Function()> _guards = {};
  static const _kCollapsed = 'wb_sidebar_collapsed';
  static const _kPage = 'wb_last_page';
  static const _kPageScope = 'wb_last_page_scope';
  /// 旧版按 6 项下标存页面；扩到 8 项后用旧映射还原，避免重启跳错页。
  static const List<String> _legacyScopes = [
    'detail', 'outline', 'chapter', 'character', 'world', 'event',
  ];

  UiConfig get _cfg => widget.config.value;

  @override
  void initState() {
    super.initState();
    _store.init().then((_) {
      if (mounted) setState(() => _ready = true);
    });
    _loadLayout();
    _loadProviders();
  }

  Future<void> _loadLayout() async {
    final sp = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _collapsed = sp.getBool(_kCollapsed) ?? false;
      final savedScope = sp.getString(_kPageScope);
      if (savedScope != null && _wbScopes.contains(savedScope)) {
        _page = _wbScopes.indexOf(savedScope);
      } else {
        final legacy = sp.getInt(_kPage) ?? 0;
        final oldScope = (legacy >= 0 && legacy < _legacyScopes.length)
            ? _legacyScopes[legacy]
            : 'detail';
        _page = _wbScopes.indexOf(oldScope).clamp(0, _wbScopes.length - 1);
      }
    });
  }

  Future<void> _saveLayout() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kCollapsed, _collapsed);
    await sp.setInt(_kPage, _page);
    await sp.setString(_kPageScope, _wbScopes[_page]);
  }

  String _activeModel() {
    for (final c in _providers) {
      if (c.id == _activeProviderId) {
        return c.model.isEmpty ? c.name : c.model;
      }
    }
    return '选择模型';
  }

  Future<void> _loadProviders() async {
    final list = await ProviderStore().load();
    final cur = list.isEmpty ? null : await ProviderStore().active(list);
    if (!mounted) return;
    setState(() {
      _providers = list;
      _activeProviderId = cur?.id;
    });
  }

  Future<void> _activate(String id) async {
    final g = _guards[_wbScopes[_page]];
    if (g != null && !(await g())) return;
    await _store.setActive(id);
    if (!mounted) return;
    setState(() {
      _collapsed = false; // 放入工作台后左边侧栏自动展开
      _page = 0;
      _jumpQuery = '';
    });
    await _saveLayout();
    await _loadProviders();
  }

  Future<void> _goto(int i) async {
    if (i == _page) return;
    final g = _guards[_wbScopes[_page]];
    if (g != null && !(await g())) return;
    if (!mounted) return;
    setState(() {
      _page = i;
      _jumpQuery = '';
    });
    await _saveLayout();
  }

  @override
  void dispose() {
    _saveSignal.dispose();
    super.dispose();
  }

  /// 全局搜索结果跳转：切到对应页并把该条目标题带进搜索框定位。
  Future<void> _jumpToSearch(String scope, String query) async {
    final idx = _wbScopes.indexOf(scope);
    await _goto(idx < 0 ? 0 : idx);
    if (!mounted) return;
    setState(() => _jumpQuery = query);
  }

  Future<void> _showAiHistory() async {
    final w = _store.activeWork;
    if (w == null) return;
    final currentScope = (_page >= 0 && _page < _wbScopes.length)
        ? _wbScopes[_page]
        : null;
    await AiSessionHistoryDialog.show(
      context,
      work: w,
      initialScope: currentScope,
      onResume: (session) async {
        if (!mounted) return;
        await AiPanel.show(context,
            store: _store,
            work: w,
            scope: session.scope,
            onChanged: _refresh,
            resumeSession: session);
      },
    );
  }

  Future<void> _showProviderConfig() async {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: SizedBox(
          width: 720,
          height: 620,
          child: ProvidersPage(
            store: ProviderStore(),
            onChanged: _loadProviders,
            ui: _cfg,
          ),
        ),
      ),
    );
    await _loadProviders();
  }

  Future<void> _quickSwitch() async {
    final id = await showDialog<String>(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('快速切换作品', style: TextStyle(fontSize: 15)),
        children: _store.orderedWorks()
            .map((w) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, w.id),
                  child: Text(w.title, style: const TextStyle(fontSize: 12.5)),
                ))
            .toList(),
      ),
    );
    if (id != null) await _activate(id);
  }

  /// 核验冲突点一下即可跳到相关页面，并把关键词带进搜索框定位。
  void _jumpFromConflict(VerifyConflict c) {
    final text = '${c.description} ${c.where} ${c.suggestion}';
    var scope = '';
    for (final o in c.fixOps) {
      if (_wbScopes.contains(o.kind)) {
        scope = o.kind;
        break;
      }
    }
    if (scope.isEmpty) {
      if (text.contains('大纲')) scope = 'outline';
      else if (text.contains('人物') || text.contains('角色')) scope = 'character';
      else if (text.contains('章节')) scope = 'chapter';
      else if (text.contains('世界观') || text.contains('设定')) scope = 'world';
      else if (text.contains('事件') || text.contains('世界状态')) scope = 'event';
    }
    final idx = _wbScopes.indexOf(scope);
    // 取冲突描述里第一个「」或《》中的名字作为定位关键词
    final m = RegExp(r'[「《]([^」》]{1,20})[」》]').firstMatch(text);
    setState(() {
      _page = idx < 0 ? 0 : idx;
      _jumpQuery = m?.group(1) ?? '';
    });
    _saveLayout();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = _cfg;
    final screen = MediaQuery.of(context).size.width;
    // 侧栏宽度：尊重开发者模式的比例，但保证左栏「功能」与右栏「作品」
    // 都有可用最小宽度，避免窄窗口把「世界状态」这类标签截成省略号。
    final double width;
    if (_collapsed) {
      width = cfg.collapsedWidth;
    } else {
      final target = screen * cfg.sidebarRatio;
      final cap = screen * 0.44;
      const minW = 264.0;
      width = cap <= minW
          ? cap
          : (target < minW ? minW : (target > cap ? cap : target));
    }
    final work = _store.activeWork;

    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
            if (work != null) {
              GlobalSearchDialog.show(context,
                  store: _store,
                  work: work,
                  onJump: (s, q) {
                    _jumpToSearch(s, q);
                  });
            }
          },
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            _saveSignal.value++;
          },
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): _quickSwitch,
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (Navigator.of(context).canPop()) Navigator.of(context).pop();
          },
        },
        child: Scaffold(
      body: Row(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeInOut,
          width: width,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            border:
                Border(right: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4))),
          ),
          child: ClipRect(
            child: SafeArea(
              right: false,
              child: _collapsed
                  ? _collapsedBar(theme, cfg)
                  : _expandedBar(theme, cfg, width),
            ),
          ),
        ),
        Expanded(
          child: SafeArea(
            left: false,
            child: Column(children: [
              _topBar(theme, work),
              Expanded(
                child: !_ready
                    ? const SoftLoading(label: '正在读取工作台…')
                    : (work == null
                        ? _WorksHome(store: _store, onCreated: _activate)
                        : WbPageRouter(
                            key: ValueKey('${work.id}_$_page'),
                            store: _store,
                            work: work,
                            scope: _wbScopes[_page],
                            onChanged: _refresh,
                            saveSignal: _saveSignal,
                            onNeedProvider: _showProviderConfig,
                            highlight: _jumpQuery,
                            registerGuard: (scope, g, {bool? unregister}) {
                              if (unregister == true) {
                                // 只注销自己那一页的守卫：新页 initState 已先注册，
                                // 旧页 dispose 后到，不能把新页的守卫删掉。
                                if (g != null && _guards[scope] == g) {
                                  _guards.remove(scope);
                                }
                              } else if (g != null) {
                                _guards[scope] = g;
                              }
                            },
                            ui: cfg,
                          )),
              ),
            ]),
          ),
        ),
      ]),
        ),
      ),
    );
  }

  void _refresh() => setState(() {});

  // ---------------- 顶栏：主操作常驻 + 低频功能收进「更多」

  Widget _barIcon(ThemeData theme,
      {required IconData icon,
      required String tip,
      required VoidCallback? onTap,
      bool active = false}) {
    final scheme = theme.colorScheme;
    return IconButton(
      onPressed: onTap,
      icon: Icon(icon, size: 17),
      tooltip: tip,
      style: IconButton.styleFrom(
        foregroundColor:
            active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        backgroundColor:
            active ? scheme.primaryContainer.withValues(alpha: 0.7) : null,
        minimumSize: const Size(34, 32),
        maximumSize: const Size(34, 32),
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Widget _barButton(ThemeData theme,
      {required IconData icon,
      required String label,
      required String tip,
      required VoidCallback? onTap,
      bool active = false}) {
    final scheme = theme.colorScheme;
    return Tooltip(
      message: tip,
      child: Material(
        color: active
            ? scheme.primaryContainer.withValues(alpha: 0.8)
            : scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: active
                      ? Colors.transparent
                      : scheme.outlineVariant.withValues(alpha: 0.45)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon,
                  size: 14,
                  color: active
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(label,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: active ? scheme.onPrimaryContainer : scheme.onSurface)),
            ]),
          ),
        ),
      ),
    );
  }

  /// 低频功能统一收进「更多」，顶栏只保留常用动作，窗口变窄也不会被遮挡。
  Widget _moreMenu(ThemeData theme, WbWork work) {
    final scheme = theme.colorScheme;
    final items = <(IconData, String, VoidCallback)>[
      (
        Icons.history,
        '变更历史',
        () => ChangeHistoryDialog.show(context,
            store: _store, work: work, onChanged: _refresh)
      ),
      (
        Icons.backup_outlined,
        '导出 / 备份 / 恢复',
        () => BackupDialog.show(context,
            store: _store, work: work, onChanged: _refresh)
      ),
      (Icons.forum_outlined, 'AI 对话历史', _showAiHistory),
      (
        Icons.speed,
        '请求诊断 / 用量明细',
        () => DiagnosticsDialog.show(context, work: work)
      ),
      (
        Icons.account_tree_outlined,
        '与大纲同步（全量扫描）',
        () => OutlineSyncUi.scanAllAndConfirm(context,
            store: _store, work: work, onChanged: _refresh)
      ),
      (
        Icons.drive_file_move_outline,
        '迁移旧大纲 / 章节',
        () async {
          final r = await _store.migrateLongform(work);
          if (!context.mounted) return;
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('长篇数据迁移完成：$r')));
          _refresh();
        }
      ),
      (
        Icons.text_fields,
        '字体与显示清晰度',
        () => FontSettingsDialog.show(context)
      ),
      (
        Icons.help_outline,
        '工作台使用帮助',
        () => WorkbenchHelpDialog.show(context)
      ),
    ];
    return PopupMenuButton<int>(
      tooltip: '更多工作台功能（历史 / 备份 / 同步 / 字体 / 帮助）',
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      color: scheme.surfaceContainerHigh,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      onSelected: (i) => items[i].$3(),
      itemBuilder: (_) => [
        for (var i = 0; i < items.length; i++) ...[
          if (i == 2 || i == 6) const PopupMenuDivider(height: 8),
          PopupMenuItem<int>(
            value: i,
            height: 38,
            child: Row(children: [
              Icon(items[i].$1, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Text(items[i].$2, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ],
      ],
      child: Container(
        height: 32,
        width: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Icon(Icons.more_horiz, size: 18, color: scheme.onSurfaceVariant),
      ),
    );
  }

  Widget _topBar(ThemeData theme, WbWork? work) {
    final scheme = theme.colorScheme;
    final scopeName = work == null ? '' : wbScopeLabel(_wbScopes[_page]);
    final style = work == null ? '' : WorkConstraints.from(work.constraints).style;
    return Container(
      height: _cfg.headerHeight,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
            bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.45))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(builder: (context, box) {
        // compact：按钮只留图标 + tooltip；tight：模型名也收起，只留图标
        final compact = box.maxWidth < 980;
        final tight = box.maxWidth < 720;
        return Row(children: [
          _barIcon(theme,
              icon: _collapsed ? Icons.menu_open : Icons.menu,
              tip: _collapsed ? '展开侧边栏' : '收起侧边栏',
              onTap: () {
                setState(() => _collapsed = !_collapsed);
                _saveLayout();
              }),
          const SizedBox(width: 2),
          Expanded(
            child: Tooltip(
              message: work == null
                  ? '写作工作台 · 我的作品'
                  : '当前作品：${work.title}｜当前页面：$scopeName',
              child: Row(children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(work == null ? Icons.edit_note : _wbIcons[_page],
                      size: 17, color: scheme.onPrimaryContainer),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        Flexible(
                          child: Text(
                            work == null
                                ? '写作工作台 · 我的作品'
                                : '写作工作台 · $scopeName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.2),
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer
                                  .withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text('工作台模式',
                                style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: scheme.onPrimaryContainer)),
                          ),
                        ],
                      ]),
                      if (work != null && !tight)
                        Text(work.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10.5,
                                color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          // 工作台内直接切接入点 / 模型，不用回聊天模式
          if (_providers.isNotEmpty) ...[
            PopupMenuButton<String>(
              tooltip: '当前模型：${_activeModel()}\n点击切换接入点 / 模型',
              position: PopupMenuPosition.under,
              padding: EdgeInsets.zero,
              onSelected: (id) async {
                await ProviderStore().setActiveId(id);
                if (mounted) setState(() => _activeProviderId = id);
              },
              itemBuilder: (_) => _providers
                  .map((c) => PopupMenuItem<String>(
                        value: c.id,
                        height: 40,
                        child: Row(children: [
                          Icon(Icons.smart_toy_outlined,
                              size: 15, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${c.name} · ${c.model}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12)),
                          ),
                        ]),
                      ))
                  .toList(),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.45)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.hub_outlined,
                      size: 14, color: scheme.onSurfaceVariant),
                  if (!tight) ...[
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: compact ? 86 : 128),
                      child: Text(_activeModel(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(width: 2),
                  ] else
                    const SizedBox(width: 1),
                  Icon(Icons.expand_more,
                      size: 15, color: scheme.onSurfaceVariant),
                ]),
              ),
            ),
            const SizedBox(width: 4),
          ],
          if (work != null) ...[
            _barIcon(theme,
                icon: Icons.search,
                tip: '全局搜索（Ctrl+F）',
                onTap: () => GlobalSearchDialog.show(context,
                    store: _store, work: work, onJump: (s, q) {
                      _jumpToSearch(s, q);
                    })),
            if (compact)
              _barIcon(theme,
                  icon: Icons.brush_outlined,
                  tip: style.isEmpty ? '整本文风（未设置）' : '整本文风：$style',
                  active: style.isNotEmpty,
                  onTap: () => WorkStyleDialog.show(context,
                      store: _store, work: work, onChanged: _refresh))
            else
              _barButton(theme,
                  icon: Icons.brush_outlined,
                  label: style.isEmpty ? '整本文风' : '整本文风 ✓',
                  active: style.isNotEmpty,
                  tip: '设置整本文风（全书生效，自动保存）',
                  onTap: () => WorkStyleDialog.show(context,
                      store: _store, work: work, onChanged: _refresh)),
            const SizedBox(width: 4),
            if (compact)
              _barIcon(theme,
                  icon: Icons.fact_check_outlined,
                  tip: '核验',
                  active: true,
                  onTap: () => _showVerify(context, work))
            else
              _barButton(theme,
                  icon: Icons.fact_check_outlined,
                  label: '核验',
                  active: true,
                  tip: '设定一致性核验',
                  onTap: () => _showVerify(context, work)),
            const SizedBox(width: 4),
          ],
          if (compact)
            _barIcon(theme,
                icon: Icons.chat_bubble_outline,
                tip: '切到日常聊天',
                onTap: widget.onExit)
          else
            _barButton(theme,
                icon: Icons.chat_bubble_outline,
                label: '日常聊天',
                tip: '切到日常聊天模式',
                onTap: widget.onExit),
          if (work != null) ...[
            const SizedBox(width: 2),
            _moreMenu(theme, work),
          ],
        ]);
      }),
    );
  }

  // ---------------- 左侧栏：展开 / 收起

  Widget _expandedBar(ThemeData theme, UiConfig cfg, double width) {
    // 左栏（功能）至少 114、右栏（作品）至少 150，避免「世界状态」与作品名被截断
    final maxLeft = width - 150.0;
    final left = maxLeft < 106.0
        ? width * 0.46
        : (width * cfg.navPaneRatio).clamp(114.0, maxLeft).toDouble();
    // 作品栏较窄时收起书本图标、缩短副标题，把宽度让给作品名
    final denseWorks = (width - left) < 158.0;
    final work = _store.activeWork;
    return Row(children: [
      SizedBox(
        width: left,
        child: Column(children: [
          _barHeader(theme, cfg, '功能', Icons.menu),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(top: 8),
              itemCount: _wbScopes.length,
              itemBuilder: (_, i) => _scopeRow(theme, cfg, i),
            ),
          ),
        ]),
      ),
      Container(width: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
      Expanded(
        child: Column(children: [
          _barHeader(theme, cfg, '作品', Icons.library_books_outlined),
          const Divider(height: 1),
          Expanded(
            child: _store.works.isEmpty
                ? const Center(child: Text('还没有作品', style: TextStyle(fontSize: 11.5)))
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 8),
                    itemCount: _store.orderedWorks().length,
                    itemBuilder: (_, i) {
                      final w = _store.orderedWorks()[i];
                      final selected = work?.id == w.id;
                      final scheme = theme.colorScheme;
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        child: Material(
                          color: selected
                              ? scheme.primaryContainer.withValues(alpha: 0.75)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(cfg.radius),
                          child: ListTile(
                            dense: true,
                            selected: selected,
                            contentPadding:
                                const EdgeInsets.only(left: 8, right: 2),
                            shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(cfg.radius)),
                            leading: denseWorks
                                ? null
                                : Icon(Icons.book_outlined,
                                    size: cfg.iconSize - 2,
                                    color: selected
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurfaceVariant),
                            title: Text(w.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: cfg.fontSize,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500)),
                            subtitle: Text(
                                denseWorks
                                    ? '${w.existingWords}字·${w.chapterCount}章'
                                    : '${w.existingWords} 字 · ${w.chapterCount} 章',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: cfg.fontSize - 2,
                                    color: selected
                                        ? scheme.onPrimaryContainer
                                            .withValues(alpha: 0.8)
                                        : scheme.onSurfaceVariant)),
                            trailing: IconButton(
                              onPressed: () => _store.togglePinned(w),
                              icon: Icon(
                                  w.pinned
                                      ? Icons.push_pin
                                      : Icons.push_pin_outlined,
                                  size: 14,
                                  color: w.pinned
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant),
                              tooltip: w.pinned ? '取消置顶' : '置顶这本作品',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 26, minHeight: 26),
                              style: IconButton.styleFrom(
                                  minimumSize: const Size(26, 26),
                                  padding: EdgeInsets.zero),
                            ),
                            onTap: () => _activate(w.id),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
            child: Column(children: [
              FilledButton.icon(
                onPressed: () => _showCreate(context),
                icon: const Icon(Icons.add, size: 15),
                label: const Text('新建作品',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5)),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(34),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: () => _importLegacy(context),
                icon: const Icon(Icons.input, size: 15),
                label: const Text('导入旧作品数据',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(34),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ]),
          ),
        ]),
      ),
    ]);
  }

  Widget _barHeader(ThemeData theme, UiConfig cfg, String title, IconData icon) {
    final scheme = theme.colorScheme;
    final h = cfg.headerHeight < 44 ? 44.0 : cfg.headerHeight;
    return SizedBox(
      height: h,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(icon, size: 14, color: scheme.onPrimaryContainer),
          ),
          const SizedBox(width: 7),
          Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                      color: scheme.onSurfaceVariant))),
          IconButton(
            onPressed: () => setState(() => _collapsed = true),
            icon: const Icon(Icons.keyboard_double_arrow_left, size: 16),
            tooltip: '收起侧边栏',
            style: IconButton.styleFrom(
              minimumSize: const Size(28, 28),
              maximumSize: const Size(28, 28),
              padding: EdgeInsets.zero,
              foregroundColor: scheme.onSurfaceVariant,
            ),
          ),
        ]),
      ),
    );
  }

  /// 侧栏短标签：完整名「世界状态与事件」在窄导航栏会截断，
  /// 导航里简写为「世界状态」，tooltip / 页头 / AI 仍显示全名。
  String _navLabel(String scope) =>
      wbScopeNavLabel(scope);

  Widget _scopeRow(ThemeData theme, UiConfig cfg, int i) {
    final scheme = theme.colorScheme;
    final selected = _page == i;
    final scope = _wbScopes[i];
    final name = _navLabel(scope);
    final fullName = wbScopeLabel(scope);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Tooltip(
        message: fullName,
        waitDuration: const Duration(milliseconds: 700),
        child: Material(
          color: selected
              ? scheme.primaryContainer.withValues(alpha: 0.85)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(cfg.radius),
          child: InkWell(
            borderRadius: BorderRadius.circular(cfg.radius),
            hoverColor: scheme.primary.withValues(alpha: 0.06),
            onTap: () => _goto(i),
            child: SizedBox(
              height: cfg.itemHeight < 38 ? 38 : cfg.itemHeight,
              child: Row(children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  width: 3,
                  height: selected ? 18 : 0,
                  margin: const EdgeInsets.only(left: 3),
                  decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 5),
                Icon(_wbIcons[i],
                    size: (cfg.iconSize - 2).clamp(14.0, 20.0).toDouble(),
                    color: selected
                        ? scheme.primary
                        : scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: (cfg.fontSize - 0.5)
                                .clamp(11.0, 15.0)
                                .toDouble(),
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface))),
                const SizedBox(width: 4),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _collapsedBar(ThemeData theme, UiConfig cfg) {
    return Column(children: [
      SizedBox(
        height: cfg.headerHeight,
        child: Center(
          child: IconButton(
            onPressed: () => setState(() => _collapsed = false),
            icon: Icon(Icons.menu_open, size: cfg.iconSize + 1),
            tooltip: '展开侧边栏',
          ),
        ),
      ),
      const Divider(height: 1),
      for (var i = 0; i < _wbScopes.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Tooltip(
            message: wbScopeLabel(_wbScopes[i]),
            child: Material(
              color: _page == i ? theme.colorScheme.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(cfg.radius),
              child: InkWell(
                borderRadius: BorderRadius.circular(cfg.radius),
                onTap: () => _goto(i),
                child: SizedBox(
                  width: cfg.squareSize,
                  height: cfg.squareSize,
                  child: Icon(_wbIcons[i], size: cfg.iconSize + 1),
                ),
              ),
            ),
          ),
        ),
      const Divider(height: 9),
      Tooltip(
        message: '导入旧作品数据',
        child: InkWell(
          onTap: () => _importLegacy(context),
          child: SizedBox(
            width: cfg.squareSize,
            height: cfg.squareSize,
            child: const Icon(Icons.input, size: 16),
          ),
        ),
      ),
      const Divider(height: 9),
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 2),
          itemCount: _store.orderedWorks().length,
          itemBuilder: (_, i) {
            final w = _store.orderedWorks()[i];
            return Tooltip(
              message: w.title,
              child: InkWell(
                onTap: () => _activate(w.id),
                child: Container(
                  width: cfg.squareSize,
                  height: cfg.squareSize,
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _store.activeId == w.id
                        ? theme.colorScheme.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(cfg.radius),
                  ),
                  child: w.pinned
                      ? Icon(Icons.push_pin,
                          size: cfg.iconSize - 3,
                          color: theme.colorScheme.primary)
                      : Text('${i + 1}',
                          style: TextStyle(
                              fontSize: cfg.fontSize,
                              fontWeight: FontWeight.w600)),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }

  // ---------------- 旧数据导入（常驻入口，放入工作台后仍可达）

  Future<void> _importLegacy(BuildContext context) async {
    final n = await _store.importLegacy();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(n == 0
            ? '没有新的旧作品可导入（已导入过的会跳过）'
            : '已导入 $n 本新作品；旧页面数据保持不变')));
    _refresh();
  }

  // ---------------- 创建作品 / 想法速成

  Future<void> _showCreate(BuildContext context) async {
    final title = TextEditingController();
    final author = TextEditingController();
    final intro = TextEditingController();
    final target = TextEditingController();
    final outlineTarget = TextEditingController();
    String? coverPath; // 选中的本机图片绝对路径，确认创建时再复制进作品目录
    bool busy = false;
    String progress = '';
    CancelToken? quickToken; // 供弹窗里的「停止生成」按钮取消
    final quickSteps = StepRunner();

    Future<void> pickCover(StateSetter setDialog) async {
      try {
        final r = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
          dialogTitle: '选择作品封面图片',
          withData: false,
        );
        if (r != null && r.files.isNotEmpty) {
          final f = r.files.single;
          if (f.path != null) {
            setDialog(() => coverPath = f.path);
          }
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('选择封面失败：$e')));
        }
      }
    }

    try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false, // 填了一半点空白处不再直接退出
      builder: (_) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('创建作品', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _smallField('作品名（必填）', title),
                _smallField('作家名', author),
                _smallField('简介', intro, maxLines: 3),
                Row(children: [
                  Expanded(child: _smallField('预计全本字数', target)),
                  const SizedBox(width: 8),
                  Expanded(child: _smallField('大纲预计字数', outlineTarget)),
                ]),
                Row(children: [
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => pickCover(setDialog),
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 15),
                    label: Text(coverPath == null ? '添加封面图片' : '更换封面',
                        style: const TextStyle(fontSize: 11.5)),
                  ),
                  if (coverPath != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(coverPath!.split(Platform.pathSeparator).last,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11)),
                    ),
                    IconButton(
                      onPressed: busy
                          ? null
                          : () => setDialog(() => coverPath = null),
                      icon: const Icon(Icons.close, size: 15),
                      tooltip: '移除封面',
                    ),
                  ],
                ]),
                if (coverPath != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(coverPath!),
                      width: 84,
                      height: 112,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 84,
                        height: 112,
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                ],
                if (busy) ...[
                  const SizedBox(height: 8),
                  StepProgressPanel(runner: quickSteps, compact: true),
                  const SizedBox(height: 6),
                  Text(progress.isEmpty ? 'AI 正在生成整套资料…' : progress,
                      maxLines: 2, style: const TextStyle(fontSize: 11)),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => quickToken?.cancel(),
                      icon: const Icon(Icons.stop, size: 14),
                      label: const Text('停止生成', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ],
              ]),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () => _quickCreate(context, setDialog,
                      (s) { progress = s; setDialog(() {}); }, (v) { busy = v; },
                      (t) => quickToken = t, quickSteps),
              child: const Text('想法速成'),
            ),
            TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        final filled = title.text.trim().isNotEmpty ||
                            author.text.trim().isNotEmpty ||
                            intro.text.trim().isNotEmpty ||
                            target.text.trim().isNotEmpty ||
                            outlineTarget.text.trim().isNotEmpty ||
                            coverPath != null;
                        var ok = true;
                        if (filled) {
                          ok = await showDialog<bool>(
                                context: context,
                                builder: (_) => AlertDialog(
                                  title: const Text('放弃填写的内容？'),
                                  content: const Text('已填写的作品信息会丢失。'),
                                  actions: [
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, false),
                                        child: const Text('继续编辑')),
                                    FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        child: const Text('放弃')),
                                  ],
                                ),
                              ) ??
                              false;
                        }
                        if (ok && context.mounted) Navigator.pop(context);
                      },
                child: const Text('取消')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      // pop 会在 showDialog 返回后触发 controller.dispose()，
                      // 所以先把值取成局部变量，再关弹窗、再做异步落盘。
                      final t = title.text.trim();
                      if (t.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请填作品名')));
                        return;
                      }
                      final a = author.text;
                      final i = intro.text;
                      final tw = target.text;
                      final ot = outlineTarget.text;
                      final cp = coverPath;
                      Navigator.pop(context);
                      final w = await _store.createWork(
                        title: t,
                        author: a,
                        intro: i,
                        targetWords: tw,
                        outlineTargetWords: ot,
                      );
                      if (cp != null && cp.isNotEmpty) {
                        final copied = await _store.copyCover(w.id, cp);
                        if (copied != null) {
                          await _store.updateWorkMeta(w, coverPath: copied);
                        }
                      }
                      await _activate(w.id);
                    },
              child: const Text('确认创建'),
            ),
          ],
        ),
      ),
    );
    } finally {
      quickSteps.dispose();
      title.dispose();
      author.dispose();
      intro.dispose();
      target.dispose();
      outlineTarget.dispose();
    }
  }

  Future<void> _quickCreate(
    BuildContext context,
    StateSetter setDialog,
    void Function(String) onProgress,
    void Function(bool) onBusy,
    void Function(CancelToken) onToken,
    StepRunner steps,
  ) async {
    final ideaController = TextEditingController();
    String? idea;
    try {
      idea = await showDialog<String>(
      context: context,
      builder: (_) {
        return AlertDialog(
          title: const Text('想法速成', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 440,
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: ideaController,
              maxLines: 5,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '只说一个想法就行，其余（作品名/简介/大纲/角色卡/世界观/事件等）全交给 AI',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(context, ideaController.text.trim()),
                child: const Text('全自动生成')),
          ],
        );
      },
      );
    } finally {
      ideaController.dispose();
    }
    if (idea == null || idea.isEmpty) return;
    onBusy(true);
    steps.setup([
      StepItem(id: 'idea', title: '读取你的想法', hint: '只说一个想法即可'),
      StepItem(id: 'prompt', title: '组装作品初始化指令', hint: '本地确定性完成'),
      StepItem(id: 'ai', title: 'AI 全自动生成整套资料', hint: '作品名/简介/大纲/章节/人物卡/世界观/事件'),
      StepItem(id: 'parse', title: '解析并校验生成结果', hint: '不落盘半成品'),
      StepItem(id: 'create', title: '创建作品并写入各页'),
      StepItem(id: 'open', title: '放入工作台并展开侧栏'),
    ]);
    steps.next();
    steps.detail('想法 ${WordCount.words(idea)} 字');
    steps.next();
    steps.next();
    setDialog(() {});
    final token = CancelToken();
    onToken(token);
    try {
      final w = await quickCreateFromIdea(
        _store,
        idea,
        token: token,
        onProgress: (_) {
          onProgress('AI 正在生成整套资料…（已开始输出）');
          steps.detail('已开始输出…');
        },
      );
      steps.next();
      if (token.isCancelled) {
        steps.fail('已停止生成，未创建作品');
        onProgress('已停止生成，未创建作品');
        return;
      }
      if (!mounted || !context.mounted) return;
      if (w != null) {
        steps.next();
        steps.detail('「${w.title}」及其余各页资料已写入');
        steps.next();
        steps.finish();
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已生成「${w.title}」，之后所有内容都可以自己改')));
        await _activate(w.id);
      } else {
        steps.fail('AI 没有返回可解析的内容，未创建作品，可以重试');
        onProgress('AI 没有返回可解析的内容，未创建作品，可以重试');
      }
    } catch (e) {
      steps.fail(token.isCancelled ? '已停止生成，未创建作品' : '生成失败：$e');
      if (mounted) {
        onProgress(token.isCancelled ? '已停止生成，未创建作品' : '生成失败：$e');
      }
    } finally {
      onBusy(false);
      try {
        setDialog(() {});
      } catch (_) {
        // 弹窗已在生成成功后关闭，忽略
      }
    }
  }

  Widget _smallField(String label, TextEditingController c, {int maxLines = 1}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: c,
          maxLines: maxLines,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            labelText: label,
            labelStyle: const TextStyle(fontSize: 11),
            border: const OutlineInputBorder(),
          ),
        ),
      );

  // ---------------- 核验

  Future<void> _showVerify(BuildContext context, WbWork work) async {
    await showDialog<void>(
      context: context,
      builder: (_) => VerificationDialog(
          store: _store,
          work: work,
          onChanged: _refresh,
          onJump: _jumpFromConflict),
    );
  }
}

// ---------------------------------------------------------------- 我的作品

class _WorksHome extends StatelessWidget {
  final WorkbenchStore store;
  final Future<void> Function(String) onCreated;
  const _WorksHome({required this.store, required this.onCreated});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (store.works.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.menu_book, size: 64, color: theme.colorScheme.outlineVariant),
          const SizedBox(height: 12),
          const Text('还没有作品', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _create(context),
            icon: const Icon(Icons.add),
            label: const Text('创建作品'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => context
                .findAncestorStateOfType<_WorkbenchShellState>()
                ?._importLegacy(context),
            icon: const Icon(Icons.input, size: 15),
            label: const Text('导入旧作品数据', style: TextStyle(fontSize: 12)),
          ),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
        child: Row(children: [
          Expanded(
            child: Text('我的作品 · 点作品查看详情，放入工作台后左侧栏功能自动绑定这本书',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
          ),
          TextButton.icon(
            onPressed: () => context
                .findAncestorStateOfType<_WorkbenchShellState>()
                ?._importLegacy(context),
            icon: const Icon(Icons.input, size: 14),
            label: const Text('导入旧作品数据', style: TextStyle(fontSize: 11.5)),
          ),
        ]),
      ),
      Expanded(
        child: GridView.builder(
          padding: const EdgeInsets.all(18),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 260, mainAxisSpacing: 10, crossAxisSpacing: 10,
              childAspectRatio: 1.35),
          itemCount: store.works.length,
          itemBuilder: (_, i) {
            final w = store.works[i];
            return Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _detail(context, w),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(w.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(w.intro.isEmpty ? '（无简介）' : w.intro,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5)),
                        const Spacer(),
                        Text('${w.existingWords} 字 · ${w.chapterCount} 章 · ${w.characterCount} 人物卡',
                            style: TextStyle(
                                fontSize: 10.5,
                                color: theme.colorScheme.onSurfaceVariant)),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.tonal(
                            onPressed: () => onCreated(w.id),
                            child: const Text('放入工作台',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                        ),
                      ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }

  Future<void> _detail(BuildContext context, WbWork w) async {
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(w.title),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Text(
                '作者：${w.author.isEmpty ? '未填' : w.author}\n\n${w.intro.isEmpty ? '（无简介）' : w.intro}\n\n已有字数：${w.existingWords}\n章节：${w.chapterCount}\n人物卡：${w.characterCount}\n大纲预计字数：${w.outlineTargetWords.isEmpty ? '未设' : w.outlineTargetWords}\n预计全本字数：${w.targetWords.isEmpty ? '未设' : w.targetWords}'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
          FilledButton(
              onPressed: () {
                Navigator.pop(context);
                onCreated(w.id);
              },
              child: const Text('放入工作台')),
        ],
      ),
    );
  }

  void _create(BuildContext context) {
    // 复用外壳里的创建弹窗：通过约定的回调向上找
    final state = context.findAncestorStateOfType<_WorkbenchShellState>();
    state?._showCreate(context);
  }
}

// ---------------------------------------------------------------- 核验弹窗

class VerificationDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final ValueChanged<VerifyConflict>? onJump;
  const VerificationDialog(
      {super.key,
      required this.store,
      required this.work,
      required this.onChanged,
      this.onJump});

  @override
  State<VerificationDialog> createState() => _VerificationDialogState();
}

class _VerificationDialogState extends State<VerificationDialog> {
  VerifyReport? _report;
  bool _busy = false;
  int _done = 0;
  int _total = 0;
  CancelToken? _token;
  String _note = '';
  final StepRunner _steps = StepRunner();

  @override
  void dispose() {
    _token?.cancel();
    _steps.dispose();
    super.dispose();
  }

  Future<void> _run(VerifyScope scope) async {
    final pre = LocalPrecheck(
        widget.work, await widget.store.bodyMap(widget.work));
    if (scope == VerifyScope.wholeBook) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('核验整本作品 · 提示与警告'),
          content: Text(
              'AI 会真正通读全文与全部设定、人物卡、事件。\n\n'
              '· 内容约 ${pre.totalChars} 字，预计分 ${pre.chunks} 批调用\n'
              '· 会产生 ${pre.chunks} 次左右的 API 调用，按你接入点的计费规则产生费用\n'
              '· 耗时较长，期间可随时取消；取消不会改动任何内容\n'
              '· 模型可能误报或漏报，请人工判断后再应用修复\n\n'
              '若只想检查最近改动，请选「核验修改内容」。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('返回')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('继续核验')),
          ],
        ),
      );
      if (ok != true) return;
    }
    _steps.setup([
      StepItem(id: 'precheck', title: '本地规则预检', hint: '人物状态/标准值，不调用模型'),
      StepItem(id: 'scope', title: '确定核验范围与分块', hint: '本地确定性完成'),
      StepItem(id: 'ai', title: 'AI 分块核验', hint: '带进度，可随时取消'),
      StepItem(id: 'summary', title: '汇总冲突与修复建议'),
      StepItem(id: 'mark', title: '标记已核验并保留待核验记录'),
    ]);
    _steps.next();
    _steps.detail('${pre.chunks} 批 · 约 ${pre.totalChars} 字');
    _steps.next();
    _steps.next();
    setState(() {
      _busy = true;
      _done = 0;
      _total = scope == VerifyScope.wholeBook ? pre.chunks : 1;
      _report = null;
      _note = 'AI 正在核验…';
    });
    final token = CancelToken();
    _token = token;
    try {
      final r = await runVerification(widget.work, scope,
          store: widget.store,
          token: token,
          onProgress: (d, t) {
            if (mounted) setState(() { _done = d; _total = t; });
            _steps.detail('已完成 $d / $t 批');
          });
      if (r.cancelled || token.isCancelled) {
        // 与弹窗承诺一致：取消不改动任何内容，待核验变更留到下次
        if (!mounted) return;
        _steps.fail('已取消，未改动任何内容，待核验修改仍保留');
        setState(() {
          _report = null;
          _busy = false;
          _note = '已取消，未改动任何内容，待核验修改仍保留';
        });
        return;
      }
      _steps.next(detail: '发现 ${r.conflicts.length} 处冲突');
      await widget.store.markVerified(widget.work, r.checkedChangeIds);
      _steps.next();
      _steps.finish();
      if (!mounted) return;
      setState(() {
        _report = r;
        _busy = false;
        _note = r.conflicts.isEmpty ? '未发现冲突' : '发现 ${r.conflicts.length} 处待处理';
      });
    } catch (e) {
      _steps.fail('核验中断：$e');
      if (!mounted) return;
      setState(() { _busy = false; _note = '核验中断：$e'; });
    }
  }

  Future<void> _applyFix(VerifyConflict c, {String direction = 'all'}) async {
    // 与 AI 写作通道同一套校验：非法 op / 未知 kind / 缺 id 一律丢弃
    var safe = WbPatch.validated(c.fixOps);
    if (direction == 'outline') {
      safe = WbPatch.validated(
          safe.ops.where((o) => o.kind == 'outline').toList());
    } else if (direction == 'other') {
      safe = WbPatch.validated(
          safe.ops.where((o) => o.kind != 'outline').toList());
    }
    if (safe.ops.isEmpty) {
      if (mounted) {
        setState(() => _note = direction == 'outline'
            ? 'AI 没有给出改大纲的方案，可在对应页面点 AI 按钮说明要怎么改'
            : 'AI 没有给出改角色卡/设定/事件的方案，可在对应页面点 AI 按钮说明');
      }
      return;
    }
    final touchesOutline = safe.ops.any((o) => o.kind == 'outline');
    if (touchesOutline) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('警告：此修复会修改大纲'),
          content: const Text(
              '大纲是作品的重要基线，改动它可能影响后续全部剧情与章节。\n\n'
              '建议优先修改角色卡、事件或世界状态。确定要按此方案改大纲吗？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('仍要修改大纲')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await applyWbPatch(widget.store, widget.work, safe);
    if (!mounted) return;
    setState(() => c.resolved = true);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('核验', style: TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(VerifyScope.recentChanges),
                icon: const Icon(Icons.rule, size: 15),
                label: const Text('核验修改内容'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _run(VerifyScope.wholeBook),
                icon: const Icon(Icons.menu_book, size: 15),
                label: const Text('核验整本作品'),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          if (_busy || _steps.finished)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StepProgressPanel(runner: _steps, compact: true),
            ),
          if (_busy) ...[
            LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
            const SizedBox(height: 6),
            Row(children: [
              Text('$_done / $_total 批 · $_note', style: const TextStyle(fontSize: 11.5)),
              const Spacer(),
              TextButton(onPressed: () => _token?.cancel(), child: const Text('取消')),
            ]),
          ] else
            Text(_note, style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Expanded(
            child: _report == null || _report!.conflicts.isEmpty
                ? Center(
                    child: Text(
                        _report == null ? '选择核验范围开始' : '未发现设定冲突 ✅',
                        style: const TextStyle(fontSize: 12.5)))
                : ListView.builder(
                    itemCount: _report!.conflicts.length,
                    itemBuilder: (_, i) {
                      final c = _report!.conflicts[i];
                      final outlineOps = c.fixOps
                          .where((o) => o.kind == 'outline')
                          .length;
                      final otherOps = c.fixOps.length - outlineOps;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: widget.onJump == null
                              ? null
                              : () {
                                  Navigator.pop(context);
                                  widget.onJump!(c);
                                },
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Row(children: [
                                Icon(Icons.warning_amber_rounded,
                                    color: c.level == 'high'
                                        ? Colors.red
                                        : Colors.orange,
                                    size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(c.description,
                                        style: const TextStyle(fontSize: 12.5))),
                              ]),
                              const SizedBox(height: 5),
                              Text('${c.where}　建议：${c.suggestion}',
                                  style: const TextStyle(fontSize: 11)),
                              const SizedBox(height: 6),
                              OverflowBar(
                                alignment: MainAxisAlignment.end,
                                spacing: 4,
                                children: [
                                  if (widget.onJump != null)
                                    TextButton.icon(
                                      onPressed: () {
                                        Navigator.pop(context);
                                        widget.onJump!(c);
                                      },
                                      icon: const Icon(Icons.open_in_new, size: 13),
                                      label: const Text('定位相关内容',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  if (c.resolved)
                                    const Text('已处理',
                                        style: TextStyle(fontSize: 11)),
                                  if (!c.resolved && otherOps > 0)
                                    FilledButton.tonal(
                                      onPressed: () =>
                                          _applyFix(c, direction: 'other'),
                                      child: const Text('改角色卡/设定/事件',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  if (!c.resolved && outlineOps > 0)
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.red,
                                          side: const BorderSide(color: Colors.red)),
                                      onPressed: () =>
                                          _applyFix(c, direction: 'outline'),
                                      child: const Text('改大纲（危险）',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  if (!c.resolved && c.fixOps.isEmpty)
                                    Text('AI 未提供修复方案，可点 AI 按钮说明怎么改',
                                        style: TextStyle(
                                            fontSize: 10.5,
                                            color: theme.colorScheme
                                                .onSurfaceVariant)),
                                ],
                              ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }
}
