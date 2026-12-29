import '../chinese_text_menu.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'entities.dart';
import 'outline_sync.dart';
import 'workbench_store.dart';

/// 复制文本并给统一提示。
Future<void> copyText(BuildContext context, String text, {String label = '已复制'}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(label)));
  }
}

/// 无接入点时的一键引导：不用自己切模式找页面，直接打开配置界面。
Future<void> showNoProviderDialog(
  BuildContext context, {
  required VoidCallback onOpenProviders,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('还没有配置接入点'),
        content: const Text(
            '这个软件本身不提供模型，需要你添加自己的 OpenAI 兼容服务。\n\n'
            '点「去配置」可以直接在这里添加，配完回到原位置继续。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('稍后')),
          FilledButton(
              onPressed: () {
                Navigator.pop(context);
                onOpenProviders();
              },
              child: const Text('去配置')),
        ],
      ),
    );

/// 整本导出 / 整包备份 / 恢复。路径统一显示，可一键复制。
class BackupDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork? work;
  final VoidCallback onChanged;
  const BackupDialog(
      {super.key, required this.store, this.work, required this.onChanged});

  static Future<void> show(BuildContext context,
          {required WorkbenchStore store,
          WbWork? work,
          required VoidCallback onChanged}) =>
      showDialog<void>(
        context: context,
        builder: (_) =>
            BackupDialog(store: store, work: work, onChanged: onChanged),
      );

  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  bool _busy = false;
  String _note = '文件保存在工作台数据目录（文档/AI写作工作台）下。';

  Future<void> _run(String label, Future<String> Function() fn) async {
    setState(() {
      _busy = true;
      _note = '$label…';
    });
    try {
      final p = await fn();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = '$label完成：\n$p';
      });
      widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = '$label失败：$e';
      });
    }
  }

  Future<void> _restore() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      dialogTitle: '选择工作台备份文件',
    );
    final p = (r != null && r.files.isNotEmpty) ? r.files.first.path : null;
    if (p == null) return;
    // 二次确认：恢复会按 id 覆盖同名作品，误选旧备份会静默覆盖正在写的内容
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('确认从备份恢复？'),
        content: Text(
            '备份文件：\n$p\n\n'
            '· 备份里与现有作品同 id 的会整本覆盖，当前未备份的修改会丢失\n'
            '· 备份里没有的作品会新增，现有其它作品不动\n'
            '· 封面图片不在备份 JSON 内，恢复后封面路径回到备份时的值\n\n'
            '建议先点「备份整个工作台」保存当前状态，再恢复。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('仍要恢复')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _busy = true;
      _note = '正在恢复…';
    });
    try {
      final n = await widget.store.restoreBackup(p);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = '已恢复 $n 本作品（同 id 覆盖，其余新增）';
      });
      widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = '恢复失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('导出与备份', style: TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (widget.work != null) ...[
            Row(children: [
              Expanded(
                  child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run('导出整本 TXT',
                        () => widget.store.exportBookText(widget.work!)),
                icon: const Icon(Icons.article_outlined, size: 15),
                label: const Text('导出整本 TXT', style: TextStyle(fontSize: 11.5)),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run('导出整本 Markdown',
                        () => widget.store.exportBookText(widget.work!, markdown: true)),
                icon: const Icon(Icons.notes, size: 15),
                label: const Text('导出整本 MD', style: TextStyle(fontSize: 11.5)),
              )),
            ]),
            const Divider(height: 18),
          ],
          Row(children: [
            Expanded(
                child: FilledButton.tonalIcon(
              onPressed: _busy ? null : () => _run('整包备份', () => widget.store.backupAll()),
              icon: const Icon(Icons.backup_outlined, size: 15),
              label: const Text('备份整个工作台', style: TextStyle(fontSize: 11.5)),
            )),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.restore, size: 15),
              label: const Text('从备份恢复', style: TextStyle(fontSize: 11.5)),
            )),
          ]),
          const SizedBox(height: 10),
          Text(
              '整包备份含全部作品的实体、变更历史、AI 会话、用量、生成设置与章节正文；chapters/ 下的全部历史版本文件也按原文件名打包，恢复后旧变更仍可回退到当时的正文。封面图片是单独文件，不在备份 JSON 内。自动保留最近 5 份备份。',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(_note, contextMenuBuilder: ChineseTextMenu.builder(), style: const TextStyle(fontSize: 11)),
          ),
        ]),
      ),
      actions: [
        TextButton.icon(
            onPressed: () => copyText(context, _note, label: '已复制路径'),
            icon: const Icon(Icons.copy, size: 14),
            label: const Text('复制路径', style: TextStyle(fontSize: 11.5))),
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }
}

/// 轻量文本撤销栈：记录编辑快照，支持撤销/重做。
/// ChangeSet 是「记录级」回退，这里补的是输入框内的「打字级」撤销。
class TextUndoStack {
  final List<String> _undo = [];
  final List<String> _redo = [];
  String _last = '';
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  TextUndoStack(String initial) : _last = initial;

  /// 采用 AI 版本 / 程序同步输入框时清掉打字撤销栈，避免撤回成旧文本。
  void reset(String value) {
    _undo.clear();
    _redo.clear();
    _last = value;
    _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// 每次文本变化调用；300ms 内的连续打字合并成一个快照。
  void onChanged(String value) {
    final now = DateTime.now();
    if (now.difference(_lastAt).inMilliseconds > 300) {
      _undo.add(_last);
      if (_undo.length > 200) _undo.removeAt(0);
      _redo.clear();
    }
    _last = value;
    _lastAt = now;
  }

  String? undo(String current) {
    if (_undo.isEmpty) return null;
    _redo.add(current);
    final v = _undo.removeLast();
    _last = v;
    _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
    return v;
  }

  String? redo(String current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    final v = _redo.removeLast();
    _last = v;
    _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
    return v;
  }
}

// ---------------------------------------------------------------- AI 对话历史

/// AI 面板每次对话都存成 AiSession；关掉面板后从这里重看、复制或继续。
class AiSessionHistoryDialog extends StatefulWidget {
  final WbWork work;
  final ValueChanged<AiSession> onResume;
  /// 打开时默认只看这个作用域的对话，避免别的功能的消息混进来；仍可切「全部」。
  final String? initialScope;
  const AiSessionHistoryDialog(
      {super.key, required this.work, required this.onResume, this.initialScope});

  static Future<void> show(BuildContext context,
          {required WbWork work,
          required ValueChanged<AiSession> onResume,
          String? initialScope}) =>
      showDialog<void>(
        context: context,
        builder: (_) => AiSessionHistoryDialog(
            work: work, onResume: onResume, initialScope: initialScope),
      );

  @override
  State<AiSessionHistoryDialog> createState() =>
      _AiSessionHistoryDialogState();
}

class _AiSessionHistoryDialogState extends State<AiSessionHistoryDialog> {
  late String _scope;

  static String _t(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _scope = widget.initialScope ?? '全部';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scopes = <String>{'全部'};
    for (final s in widget.work.aiSessions) {
      scopes.add(s.scope);
    }
    final list = widget.work.aiSessions.reversed
        .where((s) => _scope == '全部' || s.scope == _scope)
        .where((s) => s.messages.isNotEmpty)
        .toList();
    return AlertDialog(
      title: Text('AI 对话历史 · ${widget.work.title}',
          style: const TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 600,
        height: 500,
        child: Column(children: [
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: scopes
                  .map((k) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(k == '全部'
                              ? '全部'
                              : (kWbKindNames[k] ?? k),
                              style: const TextStyle(fontSize: 11)),
                          selected: _scope == k,
                          onSelected: (_) => setState(() => _scope = k),
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text('还没有 AI 对话记录',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: theme.colorScheme.onSurfaceVariant)))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final s = list[i];
                      final firsts = s.messages
                          .where((m) => m['role'] == 'user')
                          .map((m) => m['content'] ?? '')
                          .where((t) => t.isNotEmpty)
                          .toList();
                      final first = firsts.isEmpty ? '（空对话）' : firsts.first;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ExpansionTile(
                          leading: const Icon(Icons.auto_awesome, size: 17),
                          title: Text(first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                          subtitle: Text(
                              '${_t(s.at)} · ${kWbKindNames[s.scope] ?? s.scope} · '
                              '${s.messages.length} 条消息 · ${s.changeIds.length} 处修改',
                              style: const TextStyle(fontSize: 10.5)),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    for (final m in s.messages)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 6),
                                        child: SelectableText(
                                          '${m['role'] == 'user' ? '你' : 'AI'}：'
                                          '${(m['content'] ?? '').length > 600 ? '${(m['content'] ?? '').substring(0, 600)}…' : (m['content'] ?? '')}',
                                          contextMenuBuilder: ChineseTextMenu.builder(),
                                          style: const TextStyle(
                                              fontSize: 11, height: 1.45),
                                        ),
                                      ),
                                    OverflowBar(
                                      alignment: MainAxisAlignment.end,
                                      children: [
                                        TextButton.icon(
                                          onPressed: () => copyText(
                                              context,
                                              s.messages
                                                  .map((m) =>
                                                      '${m['role']}: ${m['content']}')
                                                  .join('\n\n'),
                                              label: '已复制整段对话'),
                                          icon: const Icon(Icons.copy, size: 14),
                                          label: const Text('复制对话',
                                              style: TextStyle(fontSize: 11.5)),
                                        ),
                                        FilledButton.tonalIcon(
                                          onPressed: () {
                                            Navigator.pop(context);
                                            widget.onResume(s);
                                          },
                                          icon: const Icon(Icons.play_arrow,
                                              size: 14),
                                          label: const Text('继续这段对话',
                                              style: TextStyle(fontSize: 11.5)),
                                        ),
                                      ],
                                    ),
                                  ]),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }
}

// ---------------------------------------------------------------- 工作台帮助

class WorkbenchHelpDialog extends StatefulWidget {
  const WorkbenchHelpDialog({super.key});

  @override
  State<WorkbenchHelpDialog> createState() => _WorkbenchHelpDialogState();

  static Future<void> show(BuildContext context) => showDialog<void>(
        context: context,
        builder: (_) => const WorkbenchHelpDialog(),
      );
}

class _WorkbenchHelpDialogState extends State<WorkbenchHelpDialog> {
  bool _syncEnabled = true;

  @override
  void initState() {
    super.initState();
    OutlineSyncEngine.enabled().then((v) {
      if (mounted) setState(() => _syncEnabled = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const items = [
      ['两种模式', '日常聊天与写作工作台一键切换，重启回到上次模式。聊天模式只保留聊天、接入点、使用帮助、开发者模式；作品、大纲、章节、人物卡、世界观、事件都在工作台。'],
      ['作品数据', '每本作品是「文档/AI写作工作台」下的一个目录，work.json 存全部实体、变更历史、AI 会话、用量与生成设置，封面图片单独存放。软件本身不联网、不做云同步，只有你配的 OpenAI 兼容 API 会出网。'],
      ['左侧栏', '放入作品后自动展开：上半是八个功能页，下半是作品快捷切换。点「导入旧作品数据」可把旧三页的作品/大纲/章节单向转进工作台，旧数据保持不变。置顶的作品排在最前。'],
      ['AI 改任何东西', '六页右上角都有 AI 按钮，小窗口里直接说想改哪里、加什么信息或决定文风。AI 返回结构化修改，应用前会校验，之后给出前后对比，可在气泡里或顶栏「变更历史」逐条回退。大纲停手 1.5 秒自动保存。'],
      ['核验', '右上角核验可选「核验修改内容」或「核验整本作品」。整本会分块真读全文、人物卡与事件，有费用与耗时提示、可随时取消；取消不改动任何内容。冲突项点一下可跳到相关页面。'],
      ['想法速成', '创建作品弹窗里点「想法速成」，只给一个想法，AI 全自动生成作品名、简介、大纲、章节、人物卡、世界观、事件和字数设定；生成后所有内容都能自己改，也能中途停止。'],
      ['字体与显示清晰度', '顶栏的「Aa / 文字」图标打开字体设置：可选微软雅黑 UI（推荐）、微软雅黑、等线、黑体、宋体或系统默认；还能调全局文字缩放（85%–150%）与「清晰字重」。改动两种模式立即生效、重启保留。字体都取自 Windows 自带字体，绿色包不需额外字体文件；选了系统没有的字体会自动用回退列表。开发者模式的「界面字体与清晰度设置…」也是同一处。'],
      ['长文本指令（细化大纲 / 扩写简介）', '在「大纲」或「详情」的 AI 小窗口发「把前 50 万字的大纲细化到 5000 字」这类指令，不再走结构化 JSON 通道：软件会分块让模型只输出纯文本，累计到达标字数后一次写入，给前后对比与回退，全程有 6 步进度、可随时停止。9B 小模型分块写 5000 字完全可行；以前写不出来是因为被要求把整段中文塞进 JSON 字符串。人物卡/世界观/事件等条目型页面仍只适合改几条设定，长文本会提示去大纲或章节工作台。'],
      ['整本作品文风', '顶栏「整本文风 ✓」按钮、每个页面头部常驻的「整本文风：…」一行、详情页「整本文风」卡片、AI 小窗口顶部的「整本作品文风」输入框，四处都是同一份设定。设定一次就全书生效：每次打开小窗口自动带出，写章节时也会写进写作包硬约束。输入框改动自动保存，变更历史里可回退。'],
      ['报错与中断', '报错一律先给一句简短中文（如「连不上模型服务」「模型返回格式不对」），点「查看详情」才看技术原文；点「重试这条指令」重来。若窗口切走/最小化后生成中断，会显示已输出字数并保留已生成内容，点「接着上次继续」不必重头生成。'],
      ['模型与参数', '顶栏或 AI 面板头部可直接切接入点/模型，不用回聊天模式。AI 面板里的「生成设置」可调温度（发散度）、top_p（候选范围）、max_tokens（单次输出上限）、presence/frequency（抑制重复）、seed（固定随机种子）等，按作品+作用域记忆，不写回接入点配置。精确用量勾选需要网关支持，失败自动回退估算。'],
      ['速度与用量', '聊天与 AI 面板都显示 TTFT、tok/s、输出字数。token 统一标「预计/估算」，仅当网关返回 usage 时为精确值。顶栏仪表盘看请求诊断，详情页看本作品累计 tok。'],
      ['快捷键', 'Ctrl+F 全书搜索 · Ctrl+S 保存 · Ctrl+K 快速切作品 · Esc 关弹窗 · Ctrl+Enter 在 AI 面板发送 · Ctrl+Z / Ctrl+Y 在大纲和章节正文里撤销/重做。'],
      ['长正文指令与分步生成', '在章节 AI 小窗口发「扩写到 3000 字」这类长文本指令，会自动转到「章节工作台 → 分步生成」纯文本通道，不再让模型把几千字正文塞进 JSON：先自动提炼写作包（必读清单 / 章纲 / 状态卡），再按 8 步写入 chapters/ 独立文件。分步生成按钮点了没写作包会自己先提炼，全程有进度条、可停止，完成会提示达标字数。失败气泡里也有「转到分步生成写正文」入口。'],
      ['实时刷新', 'AI 改完内容后，详情页、大纲页、章节正文页、人物卡 / 世界观 / 事件列表都会立刻刷新，不用切走再切回；正在手动编辑时不覆盖，给「采用 AI 版本」冲突条。'],
      ['章节生成达标', '「本章指令」里可写「写 3000 字」临时指定目标，否则用设置里的单章目标。目标会同时写进写作包硬约束：按节拍分摊每节字数、每节不足自动补写最多 2 轮、合并后整体补写并校验；仍不足会弹「接受当前字数 / 继续补写 / 放弃本次生成」，放弃不落盘，绝不静默当成成功。整个过程可随时点「停止生成」。'],
      ['文本菜单与字数', '正文、大纲、AI 面板等处右键（或长按）是中文菜单：剪切 / 复制 / 粘贴 / 全选；在章节正文选中一段，右键可直接「AI 改写选中段落」。全软件字数统一为「中文每字 1 词、英文连续单词 1 词、标点与空白不计」，章节编辑页点标题可切换查看「含标点字符数」，目录项随编辑实时刷新并显示「已写 / 目标」与达标状态。'],
      ['面板与步骤', 'AI 对话小窗口可拖右下角改大小、拖标题栏改位置、双击标题栏最大化，尺寸位置重启后保留；点空白、按 Esc 都不会关闭，只有点右上 × 才关。生成时步骤默认只占一行进度条，点「展开步骤」走浮层查看完整列表，不遮挡正文。'],
      ['章节工作台细节', '章节目录宽度可拖拽并记忆；正文 / 写作包 / 资料三视图切换后光标与滚动位置保留；切页或切作品时若有未保存正文会弹「保存并离开 / 放弃修改 / 留在这里」。顶栏显示当前模式标识，作品全名放在副标题与 tooltip 里。'],
      ['备份', '顶栏备份按钮可导出整本 TXT/MD、备份整个工作台成单个 JSON、从备份恢复。自动保留最近 5 份备份；封面图片是独立文件，不在备份 JSON 内。'],
      ['大纲与设定联动', '大纲被 AI 改写或长文本扩写后，软件会自动算出新增/改动的段落，'
          '分块让模型只抽取「新实体 / 状态变化清单」，再由 Dart 校验证据、去重、保护手写字段，'
          '弹出可勾选的确认框；点「写入所选」才落盘，同一批变更可在 SnackBar 里「撤销本次」。'
          '只增改、不自动删，联动失败不影响已保存的大纲。'],
      ['与大纲同步 / 设置', '顶栏「与大纲同步」按钮可全量扫描整篇大纲补漏（手动保存大纲后也会在提示条里给「同步新设定」）。'
          '本帮助底部的开关可关闭「大纲改完自动提示同步」；关闭后手动按钮仍可用。'
          '章节正文生成后也会按同样流程提示新设定。联动调用记在请求诊断的「大纲联动」作用域里。'],
      ['多本大纲（分卷）', '大纲页顶部是切换条：总纲 / 第一卷大纲 / …，点 ＋ 可新建（空白、复制当前、AI 生成），也能改名、设覆盖章节与状态、删除（至少留一本）。写作时按「章节手动绑定 > 覆盖章节命中 > 当前大纲 > 第一本」只取该本，其它大纲不进提示词。旧作品打开只有一本「总大纲」，数据不变；每本大纲的 AI 改写、长文本扩写、手动保存、联动与回退都只作用于当前选中的那本。'],
      ['伏笔页', '左侧栏「伏笔」页（也叫坑 / 线索）一屏看完所有伏笔：状态筛选、搜索、排序、统计条、可能超期提醒（只提示，不改状态）。可新增、编辑、填实际回收章、标记已回收、废弃或删除，每步都能在变更历史撤销。写作包只带与本章相关 / 临近 / 超期的少量伏笔；章节生成后状态卡提到伏笔变动会弹勾选确认框，不静默改数据。'],
      ['资料库与作品引用', '左侧栏「资料库」是全局页：导入 UTF-8 的 txt/md，自动分块、可预览 / 改名 / 标签 / 搜索 / 删除，不联网也不调模型。在作品详情页的「引用资料库」卡片打开开关并勾选资料后，生成时软件只本地检索出最相关的几段注入，并在写作包预览里可见；关掉开关就完全不注入。资料正文放在「文档/AI写作工作台/_library/」，work.json 只存引用配置；整包备份会带上资料，换机可恢复。GBK / docx / pdf 暂不支持，导入会给中文提示。'],
      ['人物关系视图', '人物卡展开后有一行关系摘要和「关系视图」按钮：以该人物为中心环形展示一级关系，不同关系类型不同颜色 / 线型，有向关系画箭头；点周围角色即以他为中心继续逛，「上一个人物」可回退。右侧列表能添加 / 编辑 / 删除关系（固定 8 类 + 自由称谓与备注）。关系不写进人物卡字段，删除人物时会同步清理，写入可在变更历史撤销。'],
      ['上下文注入与预算', '章节写作包、大纲长文本、AI 小窗口三处统一按预算注入：状态卡 > 大纲节点 > 设定 / 人物卡 > 引用资料 > 前情片段。写大纲时现在也会带相关人物卡、世界观、术语与伏笔，减少前后矛盾。资料片段只作参考，明确禁止照抄与覆盖本作品设定；预算紧张时先裁资料，写作包预览里可看可手动取消。'],
      ['密钥边界', 'API Key 只存在本机，App 直连你自己的服务。若要对外分发且由你统一提供额度，需要补一层后端代理把额度 Key 放服务端。'],
    ];
    return AlertDialog(
      title: const Text('工作台使用帮助', style: TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 600,
        height: 500,
        child: Column(children: [
          Expanded(
            child: ListView.builder(
              itemCount: items.length,
              itemBuilder: (_, i) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(items[i][0],
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary)),
                        const SizedBox(height: 5),
                        Text(items[i][1],
                            style: const TextStyle(fontSize: 11.5, height: 1.55)),
                      ]),
                ),
              ),
            ),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('大纲改完自动提示同步设定',
                style: TextStyle(fontSize: 11.5)),
            subtitle: const Text('关闭后仍可用顶栏「与大纲同步」手动触发',
                style: TextStyle(fontSize: 10.5)),
            value: _syncEnabled,
            onChanged: (v) async {
              setState(() => _syncEnabled = v);
              await OutlineSyncEngine.setEnabled(v);
            },
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }
}
