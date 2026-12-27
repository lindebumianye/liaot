import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 所有界面文案的默认值。开发者模式里可逐条改写。
const Map<String, String> kDefaultLabels = {
  'app_title': 'AI 聊天助手',
  'nav_chat': '聊天',
  'nav_providers': '接入点',
  'nav_works': '作品',
  'nav_outlines': '大纲',
  'nav_chapters': '章节',
  'nav_help': '使用帮助',
  'nav_dev': '开发者模式',
  'pane_sessions': '会话',
  'current_provider': '当前',
  'new_session': '新建会话',
  'clear_chat': '清空会话',
  'input_hint': '输入消息…',
  'send': '发送',
  'stop': '停止生成',
  'expand': '展开侧边栏',
  'collapse': '收起侧边栏',
  'no_provider': '还没有自定义接入点，去侧栏「接入点」添加一个 OpenAI 兼容服务。',
  'empty_chat': '发一句话试试 👋',
  'help_title': '使用帮助',
  'add_provider': '添加',
  'config_title': '自定义接入点',
};

/// 可在开发者模式里调整位置的元素，key -> 可读名称。
const Map<String, String> kDevElements = {
  'sidebar_toggle': '展开/收起按钮',
  'nav_chat': '切页按钮·聊天',
  'nav_providers': '切页按钮·接入点',
  'nav_works': '切页按钮·作品',
  'nav_outlines': '切页按钮·大纲',
  'nav_chapters': '切页按钮·章节',
  'nav_help': '切页按钮·使用帮助',
  'nav_dev': '切页按钮·开发者模式',
  'new_session': '新建会话按钮',
  'session_row': '会话标题按钮',
  'square': '收起态小方块',
  'chat_clear': '清空会话按钮',
  'chat_send': '发送/停止按钮',
};

/// 一整套界面配置：占比、尺寸、元素偏移、文案。
class UiConfig {
  double sidebarRatio; // 展开侧栏占屏幕宽
  double navPaneRatio; // 侧栏内部左栏占侧栏宽
  double collapsedWidth;
  double headerHeight;
  double itemHeight;
  double squareSize;
  double iconSize;
  double fontSize;
  double radius;
  int themeSeed; // 主题主色 ARGB
  String themeMode; // light / dark / system
  bool aiControlEnabled; // 是否允许 AI 直接调整界面与会话
  final Map<String, double> dx;
  final Map<String, double> dy;
  final Map<String, String> labels;

  UiConfig({
    this.sidebarRatio = 0.5,
    this.navPaneRatio = 0.5,
    this.collapsedWidth = 60,
    this.headerHeight = 56,
    this.itemHeight = 48,
    this.squareSize = 40,
    this.iconSize = 18,
    this.fontSize = 12,
    this.radius = 9,
    this.themeSeed = 0xFF5842F2,
    this.themeMode = 'system',
    this.aiControlEnabled = true,
    Map<String, double>? dx,
    Map<String, double>? dy,
    Map<String, String>? labels,
  })  : dx = dx ?? {},
        dy = dy ?? {},
        labels = labels ?? Map<String, String>.from(kDefaultLabels);

  factory UiConfig.defaults() => UiConfig();

  UiConfig copy() => UiConfig(
        sidebarRatio: sidebarRatio,
        navPaneRatio: navPaneRatio,
        collapsedWidth: collapsedWidth,
        headerHeight: headerHeight,
        itemHeight: itemHeight,
        squareSize: squareSize,
        iconSize: iconSize,
        fontSize: fontSize,
        radius: radius,
        themeSeed: themeSeed,
        themeMode: themeMode,
        aiControlEnabled: aiControlEnabled,
        dx: Map<String, double>.from(dx),
        dy: Map<String, double>.from(dy),
        labels: Map<String, String>.from(labels),
      );

  String label(String key) => labels[key] ?? kDefaultLabels[key] ?? key;

  double offsetX(String key) => dx[key] ?? 0;
  double offsetY(String key) => dy[key] ?? 0;

  Map<String, dynamic> toJson() => {
        'sidebarRatio': sidebarRatio,
        'navPaneRatio': navPaneRatio,
        'collapsedWidth': collapsedWidth,
        'headerHeight': headerHeight,
        'itemHeight': itemHeight,
        'squareSize': squareSize,
        'iconSize': iconSize,
        'fontSize': fontSize,
        'radius': radius,
        'themeSeed': themeSeed,
        'themeMode': themeMode,
        'aiControlEnabled': aiControlEnabled,
        'dx': dx,
        'dy': dy,
        'labels': labels,
      };

  factory UiConfig.fromJson(Map<String, dynamic> j) => UiConfig(
        sidebarRatio: _clamp((j['sidebarRatio'] as num?)?.toDouble() ?? 0.5, 0.2, 0.8),
        navPaneRatio: _clamp((j['navPaneRatio'] as num?)?.toDouble() ?? 0.5, 0.2, 0.8),
        collapsedWidth: _clamp((j['collapsedWidth'] as num?)?.toDouble() ?? 60, 40, 140),
        headerHeight: _clamp((j['headerHeight'] as num?)?.toDouble() ?? 56, 36, 100),
        itemHeight: _clamp((j['itemHeight'] as num?)?.toDouble() ?? 48, 28, 90),
        squareSize: _clamp((j['squareSize'] as num?)?.toDouble() ?? 40, 20, 100),
        iconSize: _clamp((j['iconSize'] as num?)?.toDouble() ?? 18, 10, 40),
        fontSize: _clamp((j['fontSize'] as num?)?.toDouble() ?? 12, 8, 24),
        radius: _clamp((j['radius'] as num?)?.toDouble() ?? 9, 0, 30),
        themeSeed: (j['themeSeed'] as num?)?.toInt() ?? 0xFF5842F2,
        themeMode: ['light', 'dark', 'system'].contains(j['themeMode'])
            ? j['themeMode'] as String
            : 'system',
        aiControlEnabled: j['aiControlEnabled'] as bool? ?? true,
        dx: (j['dx'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as num).toDouble())) ?? {},
        dy: (j['dy'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as num).toDouble())) ?? {},
        labels: (j['labels'] as Map?)?.map((k, v) => MapEntry(k.toString(), v.toString())) ??
            Map<String, String>.from(kDefaultLabels),
      );

  static double _clamp(double v, double lo, double hi) =>
      v < lo ? lo : (v > hi ? hi : v);
}

/// 开发者模式下的可选中元素：编辑态显示虚线框、点击选中，并按配置做位置偏移。
class DevSelectable extends StatelessWidget {
  final String devKey;
  final UiConfig cfg;
  final bool devMode;
  final String? selectedKey;
  final ValueChanged<String> onSelect;
  final Widget child;

  const DevSelectable({
    super.key,
    required this.devKey,
    required this.cfg,
    required this.devMode,
    required this.selectedKey,
    required this.onSelect,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    Widget w = child;
    if (devMode) {
      final selected = selectedKey == devKey;
      final color = selected
          ? Theme.of(context).colorScheme.tertiary
          : Theme.of(context).colorScheme.outline.withValues(alpha: 0.5);
      w = GestureDetector(
        behavior: HitTestBehavior.opaque, // 编辑态拦住原按钮点击，优先选中
        onTap: () => onSelect(devKey),
        child: Stack(children: [
          w,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(cfg.radius),
                  border: Border.all(color: color, width: selected ? 2 : 1),
                ),
              ),
            ),
          ),
        ]),
      );
    }
    return Transform.translate(
      offset: Offset(cfg.offsetX(devKey), cfg.offsetY(devKey)),
      child: w,
    );
  }
}

class UiConfigStore {
  static const _k = 'ui_config_v1';

  Future<UiConfig> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_k);
    if (raw == null || raw.isEmpty) return UiConfig.defaults();
    try {
      return UiConfig.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return UiConfig.defaults();
    }
  }

  Future<void> save(UiConfig c) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_k, jsonEncode(c.toJson()));
  }

  Future<void> reset() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_k);
  }
}
