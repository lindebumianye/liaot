import 'dart:convert';
import 'dev_config.dart';
import 'chat_store.dart';

/// AI 控制通道：不依赖 function calling / tools 支持，任何 OpenAI 兼容端点都能用。
/// 约定：模型在回复里插入 ```ai-cmd 代码块（JSON 数组），App 解析后执行并立即生效，
/// 代码块本身从显示文本里剥离，换成执行结果摘要。
class AiCommand {
  final String action;
  final Map<String, dynamic> params;
  AiCommand(this.action, this.params);

  factory AiCommand.fromJson(Map<String, dynamic> j) => AiCommand(
        (j['action'] ?? '').toString(),
        Map<String, dynamic>.from(j)..remove('action'),
      );
}

class ParsedReply {
  final String text; // 剥离命令块后的正文
  final List<AiCommand> commands;
  ParsedReply(this.text, this.commands);
}

/// 给模型看的命令说明（同时用于 prompt 与结果校验）
const Map<String, String> kCommandDocs = {
  'delete_session': '删除会话。参数 index（从 1 开始的序号）或 title（会话标题）',
  'new_session': '新建一个会话并切换过去。无参数',
  'switch_session': '切换会话。参数 index 或 title',
  'rename_session': '重命名会话。参数 index 或 title，以及 name',
  'set_sidebar_ratio': '侧栏占屏幕宽比例。参数 value（0.2~0.8 小数，如 0.6 表示 60%）',
  'set_nav_pane_ratio': '侧栏内左栏占比。参数 value（0.2~0.8）',
  'set_collapsed_width': '收起态侧栏宽度 px。参数 value（40~140）',
  'set_item_height': '按钮行高 px。参数 value（28~90）',
  'set_square_size': '收起态小方块大小 px。参数 value（20~100）',
  'set_header_height': '标题栏高 px。参数 value（36~100）',
  'set_icon_size': '图标大小 px。参数 value（10~40）',
  'set_font_size': '文字字号 px。参数 value（8~24）',
  'set_radius': '按钮圆角 px。参数 value（0~30）',
  'set_offset': '移动某个界面元素。参数 element（见元素表）、x、y（像素偏移，可为负）',
  'set_label': '改显示文字。参数 key（见文案表）、value',
  'set_theme_color': '设置主题主色。参数 color：颜色名（蓝/紫/绿/红/橙/青/粉/灰）或 #RRGGBB',
  'set_theme_mode': '明暗模式。参数 mode：light / dark / system',
  'expand_sidebar': '展开侧边栏。无参数',
  'collapse_sidebar': '收起侧边栏。无参数',
  'goto_page': '切换主区域页面。参数 page：chat / providers / works / outlines / chapters / help / dev',
  'toggle_dev_mode': '进入或退出开发者模式。无参数',
};

/// 生成注入到 messages 首位的 system prompt。
String buildControlPrompt(
    UiConfig cfg, List<ChatSession> sessions, String? providerName) {
  final buf = StringBuffer()
    ..writeln('你是这个聊天应用的内置助手。除了正常回答问题，你还可以通过结构化命令直接操作这个应用的界面与会话。')
    ..writeln('')
    ..writeln('【什么时候输出命令】只有当用户的这句话明确是在要求修改界面、主题或管理会话时，才输出命令块；普通聊天、问答、写作一律不要输出命令块。')
    ..writeln('')
    ..writeln('【输出格式】命令必须放在一个独立代码块里，代码块语言标记必须是 ai-cmd，内容是 JSON 数组，可以含多条命令：')
    ..writeln('```ai-cmd')
    ..writeln('[{"action":"set_sidebar_ratio","value":0.6},{"action":"set_theme_color","color":"蓝"}]')
    ..writeln('```')
    ..writeln('代码块之外可以正常写一句简短中文说明。不要输出多余解释、不要用其他语言标记、不要输出未列出的 action。')
    ..writeln('')
    ..writeln('【可用命令】');
  kCommandDocs.forEach((k, v) => buf.writeln('- $k：$v'));
  buf
    ..writeln('')
    ..writeln('【set_offset 的 element 可选值】')
    ..writeln(kDevElements.keys.join(', '))
    ..writeln('')
    ..writeln('【set_label 的 key 可选值】')
    ..writeln(kDefaultLabels.keys.join(', '))
    ..writeln('')
    ..writeln('【当前状态，用于理解"第二个""再宽一点""换个颜色"这类指代】')
    ..writeln('侧栏占比 ${(cfg.sidebarRatio * 100).toStringAsFixed(0)}%，侧栏左栏占比 ${(cfg.navPaneRatio * 100).toStringAsFixed(0)}%，收起宽度 ${cfg.collapsedWidth.toStringAsFixed(0)}，行高 ${cfg.itemHeight.toStringAsFixed(0)}，方块 ${cfg.squareSize.toStringAsFixed(0)}，字号 ${cfg.fontSize.toStringAsFixed(0)}，主题模式 ${cfg.themeMode}，主色 #${(cfg.themeSeed & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}')
    ..writeln('当前接入点：${providerName ?? "未配置"}')
    ..writeln('会话列表（序号从 1 开始）：');
  if (sessions.isEmpty) {
    buf.writeln('（暂无会话）');
  } else {
    for (var i = 0; i < sessions.length; i++) {
      buf.writeln('${i + 1}. ${sessions[i].title}');
    }
  }
  buf
    ..writeln('')
    ..writeln('【执行安全】用户没明确指定某个会话时，不要输出 delete_session；不要一次删除多个会话。');
  return buf.toString();
}

final RegExp _cmdBlock = RegExp(
  r'```ai-cmd\s*([\s\S]*?)```',
  caseSensitive: false,
);

ParsedReply parseReply(String raw) {
  final commands = <AiCommand>[];
  void collect(String body) {
    if (body.isEmpty) return;
    try {
      final decoded = jsonDecode(body);
      final list = decoded is List ? decoded : [decoded];
      for (final item in list) {
        if (item is Map) {
          final c = AiCommand.fromJson(Map<String, dynamic>.from(item));
          if (kCommandDocs.containsKey(c.action)) commands.add(c);
        }
      }
    } catch (_) {
      // 命令块没写完或格式不合法：忽略命令，不把 JSON 展示给用户
    }
  }

  var text = raw.replaceAllMapped(_cmdBlock, (m) {
    collect((m.group(1) ?? '').trim());
    return '';
  });

  // 未闭合的命令块（例如流式输出被截断）：从 ```ai-cmd 开始到结尾整段剥离
  final open = RegExp(r'```ai-cmd\s*', caseSensitive: false).firstMatch(text);
  if (open != null) {
    collect(text.substring(open.end).trim());
    text = text.substring(0, open.start);
  }
  return ParsedReply(text.trim(), commands);
}

/// 颜色名 → ARGB；也接受 #RRGGBB。
int? parseThemeColor(String input) {
  final s = input.trim().toLowerCase();
  const named = {
    '蓝': 0xFF2962FF,
    '蓝色': 0xFF2962FF,
    'blue': 0xFF2962FF,
    '紫': 0xFF5842F2,
    '紫色': 0xFF5842F2,
    'purple': 0xFF5842F2,
    '绿': 0xFF2E7D32,
    '绿色': 0xFF2E7D32,
    'green': 0xFF2E7D32,
    '红': 0xFFC62828,
    '红色': 0xFFC62828,
    'red': 0xFFC62828,
    '橙': 0xFFEF6C00,
    '橙色': 0xFFEF6C00,
    'orange': 0xFFEF6C00,
    '青': 0xFF00838F,
    '青色': 0xFF00838F,
    'cyan': 0xFF00838F,
    '粉': 0xFFD81B60,
    '粉色': 0xFFD81B60,
    'pink': 0xFFD81B60,
    '灰': 0xFF546E7A,
    '灰色': 0xFF546E7A,
    'grey': 0xFF546E7A,
    'gray': 0xFF546E7A,
  };
  if (named.containsKey(s)) return named[s];
  final hex = s.replaceFirst('#', '');
  if (RegExp(r'^[0-9a-f]{6}$').hasMatch(hex)) {
    return 0xFF000000 | int.parse(hex, radix: 16);
  }
  return null;
}

double? numParam(AiCommand c, String key) {
  final v = c.params[key];
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

String? strParam(AiCommand c, String key) {
  final v = c.params[key];
  return v == null ? null : v.toString();
}
