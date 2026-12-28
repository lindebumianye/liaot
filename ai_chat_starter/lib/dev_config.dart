import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全局界面配置。放在 dev_config 里，字体设置与其它配置共用同一入口。
final ValueNotifier<UiConfig> uiConfig = ValueNotifier<UiConfig>(UiConfig.defaults());

/// 字体预设：Windows 自带字体，不需要把字体文件塞进绿色包。
/// 中文「不清楚」多半是默认回退到了宋体/细体，换成 UI 优化的等线黑体即可。
class FontPreset {
  final String key;
  final String name;
  final String family;
  final List<String> fallbacks;
  final String note;
  const FontPreset(this.key, this.name, this.family,
      {this.fallbacks = const [], this.note = ''});
}

const List<FontPreset> kFontPresets = [
  FontPreset('yahei_ui', '微软雅黑 UI（推荐 · 界面最清晰）', 'Microsoft YaHei UI',
      fallbacks: ['Microsoft YaHei', '微软雅黑', 'DengXian', 'SimHei', 'Segoe UI'],
      note: 'Windows 为界面显示优化的黑体，笔画均匀、小字号也不发虚'),
  FontPreset('yahei', '微软雅黑', 'Microsoft YaHei',
      fallbacks: ['Microsoft YaHei UI', '微软雅黑', 'SimHei', 'Segoe UI'],
      note: '比 UI 版稍厚重，适合喜欢更实一点的字面'),
  FontPreset('dengxian', '等线', 'DengXian',
      fallbacks: ['Microsoft YaHei UI', 'Microsoft YaHei', 'SimHei'],
      note: 'Windows 10 起自带，横竖等线、清爽'),
  FontPreset('simhei', '黑体', 'SimHei',
      fallbacks: ['Microsoft YaHei', 'SimSun'],
      note: '经典黑体，笔画粗、辨识度高，但字面偏旧'),
  FontPreset('simsun', '宋体', 'SimSun',
      fallbacks: ['Microsoft YaHei'],
      note: '衬线字体，小字号容易发虚，一般不建议'),
  FontPreset('system', '系统默认（Flutter 原生）', '',
      fallbacks: [], note: '不指定字体，回到原来的显示效果'),
];

FontPreset fontPresetOf(String key) => kFontPresets.firstWhere(
      (e) => e.key == key,
      orElse: () => kFontPresets.first,
    );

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
  'nav_workbench': '切换到写作工作台按钮',
  'new_session': '新建会话按钮',
  'session_row': '会话标题按钮',
  'square': '收起态小方块',
  'chat_clear': '清空会话按钮',
  'chat_send': '发送/停止按钮',
  // 写作工作台（名称登记；工作台布局由同一套 UiConfig 的占比/尺寸驱动）
  'wb_sidebar': '工作台左侧栏',
  'wb_topbar': '工作台顶栏',
  'wb_nav_detail': '工作台切页·详情',
  'wb_nav_outline': '工作台切页·大纲',
  'wb_nav_chapter': '工作台切页·章节',
  'wb_nav_character': '工作台切页·人物卡',
  'wb_nav_world': '工作台切页·世界观',
  'wb_nav_event': '工作台切页·世界状态与事件',
  'wb_ai_button': '页面 AI 按钮',
  'wb_verify': '核验按钮',
  'wb_history': '变更历史按钮',
  'wb_search': '全局搜索按钮',
  'wb_diagnostics': '请求诊断按钮',
  'wb_backup': '导出与备份按钮',
  'wb_help': '工作台帮助按钮',
  'wb_models': '接入点/模型快切',
  'wb_ai_history': 'AI 对话历史按钮',
  'wb_chapter_workspace': '章节工作台',
  'wb_packet': '上下文写作包预览',
  'wb_steps': '生成步骤进度',
  'wb_longform_data': '大纲节点/伏笔/术语/约束设置',
  'wb_migrate_longform': '长篇数据迁移按钮',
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
  String fontFamily; // kFontPresets 的 key
  double fontScale; // 全局文字缩放，作用于所有显式 fontSize
  bool textBold; // 清晰字重：正文提到 w500，中文细体不再发虚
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
    this.fontFamily = 'yahei_ui',
    this.fontScale = 1.06,
    this.textBold = true,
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
        fontFamily: fontFamily,
        fontScale: fontScale,
        textBold: textBold,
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
        'fontFamily': fontFamily,
        'fontScale': fontScale,
        'textBold': textBold,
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
        fontFamily: kFontPresets.any((e) => e.key == j['fontFamily'])
            ? j['fontFamily'] as String
            : 'yahei_ui',
        fontScale: _clamp((j['fontScale'] as num?)?.toDouble() ?? 1.06, 0.85, 1.5),
        textBold: j['textBold'] as bool? ?? true,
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
