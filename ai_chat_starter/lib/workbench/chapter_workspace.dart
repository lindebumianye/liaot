import 'dart:async';
import '../chinese_text_menu.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../dev_config.dart';
import '../llm_client.dart';
import 'ai_panel.dart';
import 'basics.dart';
import 'entities.dart';
import 'error_text.dart';
import 'longform.dart';
import 'longform_models.dart';
import 'outline_sync_ui.dart';
import 'library_store.dart';
import 'step_progress.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'usage_ledger.dart';
import 'workbench_store.dart';

/// 工作台字号跟随 UiConfig（与页面主逻辑一致，单独定义避免循环依赖）。
double _cwFont(UiConfig ui, double base) =>
    base * (ui.fontSize / 14.0).clamp(0.78, 1.5);

/// 章节工作台：左侧章节目录，右侧「正文 / 写作包 / 资料表」三视图。
/// 生成走多步流程，全过程由 StepProgressPanel 显示：共几步、第几步、
/// 等待中 / 制作中 / 已完成打勾。
class ChapterWorkspacePage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final ValueNotifier<int>? saveSignal;
  /// 离开本页前的未保存守卫（由外壳按页面作用域登记）。
  final void Function(String, Future<bool> Function()?, {bool? unregister})? registerGuard;
  final UiConfig ui;
  const ChapterWorkspacePage({
    super.key,
    required this.store,
    required this.work,
    required this.onChanged,
    required this.ui,
    this.saveSignal,
    this.registerGuard,
  });

  @override
  State<ChapterWorkspacePage> createState() => _ChapterWorkspacePageState();
}

class _ChapterWorkspacePageState extends State<ChapterWorkspacePage> {
  int _selected = 0;
  int _view = 0; // 0 正文 / 1 写作包 / 2 资料表
  final _bodyC = TextEditingController();
  final TextUndoStack _undo = TextUndoStack('');
  final StepRunner _runner = StepRunner();
  ChapterPacket? _packet;
  List<String> _buildLog = <String>[];
  String _genResult = '';
  bool _busy = false;
  CancelToken? _token;
  bool _dirty = false;
  String _instruction = '';
  String _style = '';
  String _saveHint = '';
  bool _altCount = false; // 正文标题点一下切到「含标点字符数」辅助口径
  int _liveWords = 0; // 生成中的实时累计字数（折叠条显示，不依赖编辑框）
  bool _externalChange = false; // AI / 其它页在编辑期间改过本章
  bool _syncing = false; // 程序改输入框时屏蔽监听
  bool _selfWrite = false; // 本页自己落盘时不让 store 通知误判为外部修改
  String _bodySig = ''; // 当前章节正文指纹：只有正文真的变了才刷新/报冲突
  double _listWidth = 210; // 章节目录宽度，可拖拽并记忆

  /// 本章有效目标字数：指令里写了「N 字」优先，否则用作品设置。
  /// 写作包、生成流程、目录显示、校验、状态卡全部取这个值，不再各算各的。
  int get _effectiveTarget {
    final m = RegExp(r'(\d{2,7})\s*字').firstMatch(_instruction);
    final asked = m == null ? null : int.tryParse(m.group(1)!);
    if (asked != null && asked > 0) return asked;
    return widget.work.chapterWordTarget > 0 ? widget.work.chapterWordTarget : 3500;
  }

  List<WbEntity> get _chapters => widget.work.ofKind('chapter');
  WbEntity? get _current =>
      _selected >= 0 && _selected < _chapters.length ? _chapters[_selected] : null;

  @override
  void initState() {
    super.initState();
    _bodyC.addListener(() {
      if (!mounted || _syncing) return;
      // 只和「上次加载/保存的正文」比：敲字再撤销回原文算未修改，不会误留「未保存」
      final d = _bodyC.text != _loaded;
      if (d != _dirty) setState(() => _dirty = d);
      _undo.onChanged(_bodyC.text);
    });
    widget.saveSignal?.addListener(_onSaveSignal);
    widget.store.addListener(_onStoreChanged);
    widget.registerGuard?.call('chapter', _leaveGuard);
    SharedPreferences.getInstance().then((sp) {
      if (!mounted) return;
      final v = sp.getDouble('cw_list_width');
      if (v != null) setState(() => _listWidth = v.clamp(160.0, 420.0));
    });
    _loadBody();
  }

  String _loaded = '';

  @override
  void didUpdateWidget(covariant ChapterWorkspacePage old) {
    super.didUpdateWidget(old);
    if (old.saveSignal != widget.saveSignal) {
      old.saveSignal?.removeListener(_onSaveSignal);
      widget.saveSignal?.addListener(_onSaveSignal);
    }
    if (old.store != widget.store) {
      old.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
    if (old.work.id != widget.work.id) {
      _externalChange = false;
      _loadBody();
    }
  }

  void _onSaveSignal() => _saveBody();

  void _snack(String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    if (m == null) return;
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  /// 从 AI 小窗口自动转来的「扩写/续写」指令：落到已验证的 8 步生成通道，
  /// 先自动提炼写作包（含必读清单），再分步生成并写独立正文文件。
  Future<void> _goChapterFlow(String instruction) async {
    if (!mounted) return;
    setState(() => _instruction = instruction);
    final m = RegExp(r'(\d{2,7})\s*字').firstMatch(instruction);
    _snack('已转到分步生成：${m == null ? '按写作包必读清单写本章正文' : '目标 ${m.group(1)} 字'}，'
        '共 8 步，进度在上方进度条，可随时停止');
    if (_packet == null) await _preparePacket();
    if (!mounted || _packet == null || _busy) return;
    await _generate();
  }


  @override
  void dispose() {
    _token?.cancel();
    _runner.dispose();
    widget.saveSignal?.removeListener(_onSaveSignal);
    widget.store.removeListener(_onStoreChanged);
    widget.registerGuard?.call('chapter', _leaveGuard, unregister: true);
    _bodyC.dispose();
    super.dispose();
  }

  /// 本章正文指纹：写盘每次换新文件名；还没落过盘的实体按「正文」文本算。
  static String _sigOf(WbEntity? e) {
    if (e == null) return '';
    final f = (e.data['正文文件'] ?? '').toString();
    if (f.isNotEmpty) return 'f:$f';
    final t = (e.data['正文'] ?? '').toString();
    return 't:${t.length}:${t.hashCode}';
  }

  Future<void> _loadBody() async {
    final e = _current;
    if (e == null) return;
    final text = await widget.store.readBody(widget.work, e);
    if (!mounted) return;
    _syncing = true;
    _loaded = text;
    _bodyC.text = text;
    _undo.reset(text);
    _syncing = false;
    _dirty = false;
    _externalChange = false;
    _bodySig = _sigOf(e);
    setState(() {});
  }

  /// Store 一有写入就刷新：AI 面板改完内容，不用切走再切回。
  /// 只有「本章正文真的变了」才处理：
  /// - 用量记录 / 别的实体 / 别的作品 / 本页自己落盘都不该触发刷新或冲突条；
  /// - 正在生成时由生成流程自己同步结果，绝不标「AI 改了你正在编辑的内容」。
  void _onStoreChanged() {
    if (!mounted || _selfWrite) return;
    final sig = _sigOf(_current);
    if (sig == _bodySig) return;
    if (_busy) return;
    if (_dirty) {
      // 真正有外部新正文 + 本地有未保存修改：只标冲突条，绝不静默覆盖
      _bodySig = sig;
      if (!_externalChange) setState(() => _externalChange = true);
      return;
    }
    _bodySig = sig;
    _loadBody();
  }

  Future<void> _adoptAiVersion() async {
    final e = _current;
    if (e == null) return;
    final text = await widget.store.readBody(widget.work, e);
    if (!mounted) return;
    _syncing = true;
    _loaded = text;
    _bodyC.text = text;
    _undo.reset(text);
    _syncing = false;
    setState(() {
      _dirty = false;
      _externalChange = false;
      _bodySig = _sigOf(_current);
    });
  }

  /// 切页 / 切作品时若正文未保存，给「保存 / 放弃 / 留在这里」三选一。
  Future<bool> _leaveGuard() async {
    if (!_dirty || !mounted) return true;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('本章正文尚未保存', style: TextStyle(fontSize: 15)),
        content: const Text('离开后未保存的修改会丢失。要怎么处理？',
            style: TextStyle(fontSize: 12)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'stay'),
              child: const Text('留在这里')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: const Text('放弃修改', style: TextStyle(color: Colors.red))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('保存并离开')),
        ],
      ),
    );
    if (choice == 'save') {
      await _saveBody();
      return true;
    }
    if (choice == 'discard') {
      _bodyC.text = _loaded;
      if (mounted) setState(() => _dirty = false);
      return true;
    }
    return false; // stay / 点外部
  }

  Future<void> _select(int i) async {
    if (_dirty) await _saveBody();
    if (!mounted) return;
    setState(() {
      _selected = i;
      _packet = null;
      _buildLog = <String>[];
    });
    await _loadBody();
  }

  Future<void> _saveBody() async {
    final e = _current;
    if (e == null) return;
    _selfWrite = true;
    try {
      await widget.store.writeChapterBody(widget.work, e, _bodyC.text,
          summary: '手动编辑章节正文');
    } finally {
      _selfWrite = false;
    }
    if (!mounted) return;
    _loaded = _bodyC.text;
    setState(() {
      _dirty = false;
      _externalChange = false;
      _saveHint = '已保存';
      _bodySig = _sigOf(_current);
    });
    widget.onChanged();
  }

  /// 选中段落改写：只把「选中段 + 本章写作包缩略版」发出去，回来只替换选中部分。
  Future<void> _rewriteSelected() async {
    final sel = _bodyC.selection;
    final selected = sel.textInside(_bodyC.text);
    if (selected.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('先在正文里选中一段文字')));
      }
      return;
    }
    final c = TextEditingController();
    final instruction = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('AI 改写选中段落', style: TextStyle(fontSize: 14)),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('已选中 ${WordCount.words(selected)} 字，只改这一段，不影响其它正文。',
                style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 8),
            TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: c,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '续写 / 润色 / 重写 / 扩写 / 换个风格…',
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('发送')),
        ],
      ),
    );
    c.dispose();
    if (instruction == null || instruction.isEmpty) return;
    final token = CancelToken();
    _token = token;
    setState(() => _busy = true);
    // 改写是短流程，用独立的 3 步计划，不复用「分步生成」的 8 步
    _runner.setup([
      StepItem(id: 'packet', title: '组装本章写作包缩略版', hint: '本地提炼，不调用模型'),
      StepItem(id: 'rewrite', title: 'AI 改写选中段落', hint: '只返回这一段的正文，可随时停止'),
      StepItem(id: 'replace', title: '替换选中段落（待手动保存）', hint: '不改动其它正文'),
    ]);
    try {
      _runner.next();
      final bodies = await widget.store.bodyMap(widget.work);
      final built = ChapterPacketBuilder.build(
        w: widget.work,
        chapterOrder: _selected + 1,
        instruction: instruction,
        bodies: bodies,
        contextWindowTokens: widget.work.contextWindowTokens,
        chapterWordTarget: widget.work.chapterWordTarget,
        libraryHits: await _libraryHits(instruction),
      );
      _runner.detail('写作包已就绪（${built.packet.enabled.length} 节）');
      _runner.next();
      final prompt = '${built.packet.toPrompt()}\n\n'
          '【附加任务】下面是从本章正文中选中的一段，请只按指令改写这一段，'
          '输出改写后的纯文本，不要输出标题、说明、前后引号或 JSON。\n'
          '指令：$instruction\n\n【选中段落】\n$selected';
      final out = (await _ai(prompt,
              settings: GenerationSettings(maxTokens: (selected.length * 2.2).ceil() + 1200)))
          .trim();
      if (token.isCancelled) throw '已停止';
      _runner.detail('已返回 ${countWords(out)} 字');
      _runner.next();
      final start = sel.start, end = sel.end;
      if (mounted) {
        _bodyC.text = _bodyC.text.replaceRange(start, end, out);
        _bodyC.selection = TextSelection.collapsed(offset: start + out.length);
      }
      _runner.detail('只替换了选中段落，点「保存（Ctrl+S）」落盘');
      _runner.finish();
      if (mounted) setState(() => _dirty = true);
    } catch (e) {
      _runner.fail(token.isCancelled
          ? '已停止，未修改任何内容'
          : friendlyError(e).short);
    } finally {
      _token = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _undoStep() {
    final v = _undo.undo(_bodyC.text);
    if (v != null) _bodyC.text = v;
  }

  void _redoStep() {
    final v = _undo.redo(_bodyC.text);
    if (v != null) _bodyC.text = v;
  }

  // ---------------- 步骤流程

  static List<StepItem> get _plan => [
        StepItem(id: 'locate', title: '定位进度与本章章纲', hint: '按章序找到对应大纲节点'),
        StepItem(id: 'retrieve', title: '检索相关设定与生效范围过滤', hint: '本地倒排索引，不调用模型'),
        StepItem(id: 'context', title: '读取前情状态卡与上章结尾', hint: '只带相邻资料，不读全书'),
        StepItem(id: 'packet', title: '组装写作包并做预算裁剪', hint: '预留输出空间，超预算显式提示'),
        StepItem(id: 'beats', title: '展开场景 / 节拍细纲', hint: 'AI 生成，可人工改'),
        StepItem(id: 'sections', title: '分节生成正文', hint: '逐节写，每节可停可改'),
        StepItem(id: 'check', title: '合并成章与一致性校验', hint: '术语、剧透边界、篇幅'),
        StepItem(id: 'commit', title: '落盘、状态卡与索引更新', hint: '事务式，可回退'),
      ];

  void _resetSteps() {
    _runner.setup(_plan);
  }

  /// 前 4 步：纯本地确定性完成，先把写作包做出来让人验收提炼得对不对。
  Future<void> _preparePacket() async {
    if (_busy) return;
    setState(() => _busy = true);
    _resetSteps();
    try {
      _runner.next();
      final order = _selected + 1;
      _runner.detail('第 $order 章 · ${_current?.title ?? '（未选中章节）'}');
      final bodies = await widget.store.bodyMap(widget.work);
      _runner.next(detail: '已读取 ${bodies.length} 个章节正文文件');
      _runner.next();
      final res = ChapterPacketBuilder.build(
        w: widget.work,
        chapterOrder: order,
        instruction: _instruction,
        style: _style,
        bodies: bodies,
        contextWindowTokens: widget.work.contextWindowTokens,
        chapterWordTarget: _effectiveTarget,
        libraryHits: await _libraryHits(_instruction),
      );
      _runner.detail(res.log.isNotEmpty ? res.log.first : '');
      _runner.next(detail: res.log.length > 1 ? res.log.last : '');
      _packet = res.packet;
      _buildLog = res.log;
      _runner.finish();
      if (mounted) setState(() => _view = 1);
    } catch (e) {
      _runner.fail(friendlyError(e).short);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 章节生成统一调用：沿用本作品保存的生成设置（温度等），并固定关闭思考。
  /// qwen3.5-9b 等 thinking 模型开着思考时会把 max_tokens 全花在推理上：
  /// 分节只写一半、补写直接 0 字，于是永远补不到目标字数；状态卡也要多等几分钟。
  /// 客户端对不认 `reasoning_effort` 的网关会自动降级重试，不会因此报错。
  Future<String> _ai(String prompt, {GenerationSettings? settings}) async {
    final scoped = await widget.store.activeProviderConfig(scope: 'chapter_generate');
    final savedMap = widget.work.settingsByScope['chapter_generate'] ??
        widget.work.settingsByScope['chapter'];
    final saved = savedMap == null
        ? GenerationSettings.empty
        : GenerationSettings.fromJson(Map<String, dynamic>.from(savedMap));
    final s = settings ??
        GenerationSettings(maxTokens: _packet?.outputBudgetTokens ?? 6000);
    final merged = GenerationSettings(
      temperature: s.temperature ?? saved.temperature,
      topP: s.topP ?? saved.topP,
      maxTokens: s.maxTokens ?? saved.maxTokens,
      presencePenalty: s.presencePenalty ?? saved.presencePenalty,
      frequencyPenalty: s.frequencyPenalty ?? saved.frequencyPenalty,
      seed: s.seed ?? saved.seed,
      includeUsage: s.includeUsage || saved.includeUsage,
      disableThinking: true,
    );
    final includeUsage = merged.includeUsage || await widget.store.includeUsage();
    final out = await WbAiService.complete(
      prompt,
      token: _token,
      config: scoped,
      onStage: (t) {
        if (mounted && _runner.currentIndex >= 0) _runner.detail(t);
      },
      settings: merged,
      includeUsage: includeUsage,
      onMetrics: (m, result, error, c) => UsageLedger.log(
        store: widget.store,
        work: widget.work,
        scope: 'chapter_generate',
        config: c,
        metrics: m,
        prompt: prompt,
        result: result,
        error: error,
      ),
    );
    if (out.trim().isEmpty && _token?.isCancelled != true) {
      throw LlmException(
          '模型没有返回正文（可能把输出额度都用在了思考上）。请重试；若仍为空，换一个非思考模型或在 AI 助手生成设置里勾选「尝试关闭模型思考」后再试');
    }
    return out;
  }

  /// 单次输出上限不超过上下文窗口留给输出的空间，避免「写 8000 字」这类目标把
  /// max_tokens 撑爆窗口被服务端拒绝。
  int _capOut(int want, String prompt) {
    final win = widget.work.contextWindowTokens;
    if (win <= 0) return want;
    final room = win - (prompt.length / 1.6).ceil() - 300;
    if (room < 512) return 512;
    return want > room ? room : want;
  }

  /// 本章指令：可写「写 3000 字」「侧重某某冲突」等，生成与写作包提炼都会带上。
  Future<void> _editInstruction() async {
    final c = TextEditingController(text: _instruction);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('本章指令', style: TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('这一章想让 AI 特别处理什么？写「写 3000 字」可临时指定本章目标字数；'
                '留空则用设置里的单章目标。',
                style: TextStyle(fontSize: 11.5, height: 1.5)),
            const SizedBox(height: 10),
            TextField(
              contextMenuBuilder: ChineseTextMenu.builder(),
              controller: c,
              autofocus: true,
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: '例如：写 3000 字，重点写主角第一次动用危险预知，节奏压慢…',
                border: OutlineInputBorder(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('保存指令')),
        ],
      ),
    );
    c.dispose();
    if (v == null || !mounted) return;
    setState(() => _instruction = v);
    // 指令里可能改了目标字数，已有写作包必须重建，否则会用旧硬约束生成
    if (_packet != null) await _preparePacket();
  }

  /// 后 4 步：多步生成（慢可以，设定不能乱）。
  /// 目标字数真正落地：写进硬约束 → 按节拍分摊 → 每节校验补写 → 合并总校验 → 未达标询问。
  /// 资料库片段：作品开启引用时，按「本章指令 + 当前章节点」本地检索，不联网。
  Future<List<LibraryHit>> _libraryHits(String instruction) async {
    final w = widget.work;
    if (!w.libraryEnabled || w.libraryIds.isEmpty) return <LibraryHit>[];
    try {
      final lib = LibraryStore();
      await lib.init();
      final order = _selected + 1;
      final q = StringBuffer()..write(instruction);
      for (final n in w.outlineNodes) {
        if (n.covers(order) && (n.outlineId.isEmpty ||
            n.outlineId == w.outlineForChapter(order, chapter: _current).id)) {
          q.write(' ${n.title} ${n.body}');
        }
      }
      return await lib.search(q.toString(), w.libraryIds,
          maxBlocks: 6, maxChars: 2500);
    } catch (_) {
      return <LibraryHit>[];
    }
  }

  /// 章节落盘之后的串行流程：T5 联动 → 状态卡伏笔确认。
  /// 两者都会弹 Dialog，必须一个 await 完再弹下一个；失败也不影响已落盘正文。
  Future<void> _afterGenerateFlow(String cardText, String body) async {
    try {
      await OutlineSyncUi.proposeAndConfirm(
        context,
        store: widget.store,
        work: widget.work,
        beforeText: '',
        afterText: body,
        label: '章节正文',
        onChanged: widget.onChanged,
      );
    } catch (_) {
      // 联动失败不阻塞后面伏笔确认
    }
    if (!mounted || cardText.trim().isEmpty) return;
    await _confirmForeshadowFromCard(cardText);
  }

  /// 状态卡文本里提到的伏笔变动：弹勾选确认框，确认后一次批量写入（带 batchId）。
  Future<void> _confirmForeshadowFromCard(String cardText) async {
    if (cardText.trim().isEmpty || !mounted) return;
    final order = _selected + 1;
    final added = <String>[];
    final resolved = <String>[];
    for (final raw in cardText.split(RegExp(r'\n|[；;]'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final isAdd = line.contains('新增伏笔') || line.contains('新伏笔') || line.contains('埋下');
      final isDone = line.contains('回收') || line.contains('已回收');
      if (!isAdd && !isDone) continue;
      var title = line
          .replaceAll(RegExp(r'^[-·•\d.、\s]*'), '')
          .replaceAll(RegExp(r'^(新增伏笔|新伏笔|埋下|已回收|回收)[:：]?\s*'), '')
          .replaceAll(RegExp(r'^(新增伏笔|新伏笔|埋下|已回收|回收)[:：]?\s*'), '')
          .split(RegExp(r'[:：（(，,。]'))
          .first
          .trim();
      if (title.length > 24) title = title.substring(0, 24);
      if (title.isEmpty) continue;
      if (isAdd) added.add(title);
      if (isDone) resolved.add(title);
    }
    // 去重；回收项只匹配现有未回收伏笔
    final addSet = <String>{...added};
    final resSet = <String>{...resolved};
    final candidates = <Map<String, dynamic>>[];
    for (final t in addSet) {
      if (widget.work.foreshadows.any((f) => f.title == t)) continue;
      candidates.add(<String, dynamic>{'kind': '新增', 'title': t, 'on': true});
    }
    for (final f in widget.work.foreshadows) {
      if (f.status == '已回收' || f.status == '已废弃') continue;
      if (!resSet.any((t) => t == f.title || f.title.contains(t) || t.contains(f.title))) continue;
      candidates.add(<String, dynamic>{
        'kind': '回收',
        'title': f.title,
        'id': f.id,
        'on': true,
      });
    }
    if (candidates.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
        title: const Text('状态卡提到的伏笔变动', style: TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('章节正文已保存。下面是从状态卡里读出的伏笔变动，'
                '勾选后才会写入，可在变更历史里整批撤销。',
                style: TextStyle(fontSize: 11.5)),
            const SizedBox(height: 8),
            ...candidates.map((c) => CheckboxListTile(
                  dense: true,
                  value: c['on'] as bool,
                  onChanged: (v) => setLocal(() => c['on'] = v ?? false),
                  title: Text('${c['kind']}：${c['title']}',
                      style: const TextStyle(fontSize: 11.5)),
                )),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('不写入')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('写入所选')),
        ],
      )),
    );
    if (ok != true) return;
    final picked = candidates.where((c) => c['on'] == true).toList();
    if (picked.isEmpty) return;
    final list = <Foreshadow>[];
    final map = <String, String>{};
    for (final c in picked) {
      if (c['kind'] == '新增') {
        list.add(Foreshadow(
            id: 'fs_${DateTime.now().microsecondsSinceEpoch}_${list.length}',
            title: c['title'] as String,
            plantedChapter: chapterLabel(order)));
      } else {
        map[c['id'] as String] = chapterLabel(order);
      }
    }
    await widget.store.applyForeshadowBatch(widget.work,
        added: list,
        resolved: map,
        summary: '章节生成后确认 ${picked.length} 项伏笔变动');
    widget.onChanged();
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('已写入 ${picked.length} 项伏笔变动，可在变更历史整批撤销')));
    }
  }

  Future<void> _generate() async {
    if (_busy) return;
    if (_current == null) {
      _snack('先在左侧「章节目录」点 + 新建一章，再点分步生成');
      return;
    }
    if (_packet == null) {
      // 以前这里直接 return，点了像没反应；现在自动把写作包做出来再往下走
      _snack('正在自动提炼写作包（必读清单 / 章纲 / 状态卡）…');
      await _preparePacket();
      if (!mounted) return;
      if (_packet == null) {
        _snack('写作包提炼失败，可展开上方步骤看原因');
        return;
      }
    }
    final packet = _packet!;
    final target = _effectiveTarget;
    final asked = RegExp(r'(\d{2,7})\s*字').firstMatch(_instruction) == null
        ? null
        : target;
    final minOk = (target * 0.9).ceil();
    String tail(String t, [int n = 600]) =>
        t.length > n ? t.substring(t.length - n) : t;
    setState(() {
      _busy = true;
      _genResult = '';
      _liveWords = 0;
    });
    _resetSteps();
    _token = CancelToken();
    final token = _token!;
    try {
      // 前 4 步标记为已完成（本地阶段已跑过）
      for (var i = 0; i < 4; i++) {
        _runner.next();
        _runner.detail('本地阶段已完成');
      }
      _runner.next(); // 第 5 步 细纲
      final beatPrompt = '${packet.toPrompt()}\n\n'
          '【附加任务】请先把本章展开成 3-5 个「场景/节拍」列表，每个节拍只用一句话（30 字以内）'
          '说明发生了什么、出场人物、需要遵守的设定约束。只输出编号列表，不要写正文、不要展开描写、不要写小结。';
      // 节拍只是大纲式清单：给 800 token 上限足够，防止模型借机把整章正文写在这里（曾出现
      // 一次节拍请求吐 5000+ token、白等两分钟的情况）；截断也仍能按行取出前 5 条。
      var beats = (await _ai(beatPrompt,
              settings: GenerationSettings(maxTokens: _capOut(800, beatPrompt))))
          .trim();
      if (token.isCancelled) throw '已停止';
      final beatLines = beats
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && l.length > 4)
          .take(5)
          .toList();
      if (beatLines.isEmpty) beatLines.add('按本章章纲完成一个完整场景');
      _runner.detail('已展开 ${beatLines.length} 个节拍 · 本章目标 $target 字'
          '${asked != null ? '（来自本章指令）' : '（来自设置）'}');

      _runner.next(); // 第 6 步 分节生成（每节有字数下限 + 最多 2 轮补写）
      final n = beatLines.length;
      final per = (target / n).ceil();
      final perFloor = (per * 0.85).ceil();
      final parts = <String>[];
      for (var i = 0; i < n; i++) {
        if (token.isCancelled) throw '已停止';
        _runner.detail('正在写第 ${i + 1} / $n 节（目标 $per 字）…');
        final p = '${packet.toPrompt()}\n\n'
            '【附加任务】本章共 $n 个节拍，现在只写第 ${i + 1} 个：\n${beatLines[i]}\n'
            '已写内容结尾（用于衔接，不要重复）：${parts.isEmpty ? '（本章开头）' : tail(parts.last, 300)}\n'
            '本节写约 $per 字，不得少于 $perFloor 字；只写这一节拍的正文，不要写标题、不要写小结。';
        var part = (await _ai(p,
                settings: GenerationSettings(
                    maxTokens: _capOut((per * 1.6).ceil() + 600, p))))
            .trim();
        if (token.isCancelled) throw '已停止';
        // 补写轮：只追加、不重复，最多 2 轮；过程始终可取消
        for (var round = 1;
            round <= 2 && WordCount.words(part) < perFloor;
            round++) {
          if (token.isCancelled) throw '已停止';
          final have = WordCount.words(part);
          _runner.detail('第 ${i + 1}/$n 节 · 已写 $have/$per 字 · 补写第 $round 轮');
          final p2 = '${packet.toPrompt()}\n\n【附加任务】下面是一节正文，目前 $have 字，'
              '需补足到约 $per 字。请接着结尾继续写同一步情节，补足约 ${per - have} 字，'
              '不要重复已写内容、不要写标题、不要总结。\n\n【这一节已写内容】\n${tail(part, 1200)}';
          final more = (await _ai(p2,
                  settings: GenerationSettings(
                      maxTokens: _capOut(((per - have) * 1.6).ceil() + 600, p2))))
              .trim();
          if (token.isCancelled) throw '已停止';
          if (more.isEmpty) break;
          part = '${part.trim()}\n\n$more';
        }
        parts.add(part.trim());
        _liveWords = parts.fold<int>(0, (v, t) => v + WordCount.words(t));
        if (mounted) setState(() {});
        _runner.detail('第 ${i + 1}/$n 节完成 · 累计 $_liveWords/$target 字');
      }

      _runner.next(); // 第 7 步 合并校验 + 整体补写
      var body = parts.join('\n\n').trim();
      var total = WordCount.words(body);
      _liveWords = total;
      if (mounted) setState(() {});
      _runner.detail('合并共 $total 字 · 目标 $target 字（下限 $minOk 字）');

      // 整体补写闭环：不足就补，之后仍不足则弹「接受 / 继续补写 / 放弃」
      var asks = 0;
      while (total < minOk) {
        if (token.isCancelled) throw '已停止';
        _runner.detail('全章 $total/$target 字未达标 · 整体补写第 ${asks + 1} 轮…');
        final p3 = '${packet.toPrompt()}\n\n【附加任务】本章正文目前 $total 字，目标 $target 字。'
            '请接着下面结尾继续写后续情节，补足约 ${target - total} 字，'
            '不要重复已写内容、不要写标题、不要总结，只输出续写的正文。\n\n'
            '【已写正文结尾】\n${tail(body, 1500)}';
        final more = (await _ai(p3,
                settings: GenerationSettings(
                    maxTokens: _capOut(((target - total) * 1.6).ceil() + 800, p3))))
            .trim();
        if (token.isCancelled) throw '已停止';
        if (more.isNotEmpty) {
          body = '${body.trim()}\n\n$more';
          total = WordCount.words(body);
          _liveWords = total;
          if (mounted) setState(() {});
        }
        if (total >= minOk) break;
        final choice = await _askUnderTarget(total, target);
        if (choice == 'giveup') {
          _runner.skip('已放弃本次生成，未改动任何内容');
          _runner.finish();
          _genResult = '已放弃本次生成，未改动任何内容（生成了 $total 字，未达标）。';
          if (mounted) setState(() => _busy = false);
          return;
        }
        if (choice == 'accept') break;
        asks++;
        if (asks >= 3 && mounted) {
          final c2 = await _askUnderTarget(total, target, force: true);
          if (c2 == 'giveup') {
            _runner.skip('已放弃本次生成，未改动任何内容');
            _runner.finish();
            _genResult = '已放弃本次生成，未改动任何内容（生成了 $total 字，未达标）。';
            if (mounted) setState(() => _busy = false);
            return;
          }
          if (c2 == 'accept') break;
          asks = 0;
        }
      }

      final issues = ChapterConsistency.check(
          w: widget.work, packet: packet, body: body, wordTarget: target);
      final reached = total >= minOk;
      _runner.detail('共 $total 字（目标 $target）· ${reached ? '已达标' : '未达标，经使用者确认接受'}'
          ' · 本地规则发现 ${issues.length} 条提醒');

      _runner.next(); // 第 8 步 落盘
      if (token.isCancelled) throw '已停止';
      // 先把整章正文落盘：以前先花两分钟生成状态卡再落盘，用户等不及点「停止生成」
      // 会把已经写好的整章正文一起丢掉（界面还提示未改动任何内容）。
      _runner.detail('正在保存本章正文…');
      _selfWrite = true;
      try {
        await widget.store.writeChapterBody(widget.work, _current!, body,
            summary: 'AI 生成第 ${_selected + 1} 章（多步生成，$total/$target 字）',
            source: 'ai');
      } finally {
        _selfWrite = false;
      }
      _syncing = true;
      _loaded = body;
      _bodyC.text = body;
      _undo.reset(body);
      _syncing = false;
      _dirty = false;
      _externalChange = false;
      _bodySig = _sigOf(_current);
      if (mounted) setState(() => _view = 0);
      try {
        await widget.store.savePacketRecord(widget.work, packet);
      } catch (_) {
        // 写作包留档失败不影响已落盘正文
      }
      // 状态卡是增强项：正文已经安全落盘，这里失败或被「停止生成」都不影响正文
      _runner.detail('正文已保存（$total 字）；正在生成章末状态快照…');
      var cardText = '';
      var cardSkipped = false;
      try {
        cardText = (await _ai('请为下面这一章生成「章末状态快照」，约 300-600 字，'
              '分点列出：当前时间/地点/视角人物、本章出场人物及其状态变化（存活/伤势/能力/关系）、'
              '本章发生的事件、世界状态变化、新增或已回收的伏笔、下一章必须接续的约束。'
              '只依据给出的正文与写作包，不要编造。\n\n${packet.toPrompt()}\n\n【本章正文】\n$body',
              settings: const GenerationSettings(maxTokens: 1600)))
            .trim();
      } catch (_) {
        cardSkipped = true;
        _runner.detail(token.isCancelled
            ? '状态卡已跳过（已停止），正文已保存'
            : '状态卡生成失败（不影响正文）：已跳过，稍后可重新生成');
      }
      if (!cardSkipped && !token.isCancelled) {
        try {
          await widget.store.rebuildStateCard(widget.work, _current!, body,
              aiText: cardText.isEmpty
                  ? null
                  : '$cardText'
                      '${issues.isEmpty ? '' : '\n\n本地校验提醒：${issues.map((e) => e.message).join('；')}'}');
        } catch (_) {
          cardSkipped = true;
          _runner.detail('状态卡保存失败（不影响正文）：已跳过');
        }
      }
      _bodySig = _sigOf(_current);
      _runner.detail(cardSkipped ? '正文与写作包已保存，状态卡已跳过' : '已落盘并生成状态卡，写作包已留档');
      _runner.finish();
      _genResult = '${reached ? '生成完成，已达标' : '生成完成，未达标（经确认接受）'}：'
          '共 $total 字 / 目标 $target 字'
          '${issues.isEmpty ? '，未发现设定冲突。' : '；${issues.length} 条提醒：\n' +
              issues.map((e) => '· [${issueLevelName(e.level)}] ${e.message}').join('\n')}'
          '${cardSkipped ? '\n状态卡未生成（不影响已保存的正文）。' : ''}';
      if (mounted) setState(() => _view = 0);
      _snack('${reached ? '生成完成，已达标' : '生成完成，未达标（已按你的选择处理）'}：'
          '$total / $target 字，已写入本章正文${cardSkipped ? '（状态卡已跳过）' : ''}');
      // 生成后两个确认框严格串行：先 T5 大纲联动（抽取+确认+写入），
      // 再弹状态卡伏笔确认，避免两层 Dialog 互相盖住、也不共享 epoch/token。
      // 用户主动按了停止：不再弹确认框打扰。
      if (!token.isCancelled) unawaited(_afterGenerateFlow(cardText, body));
      widget.onChanged();
    } catch (e) {
      final fe = friendlyError(e);
      _runner.fail(token.isCancelled ? '已停止，未改动任何内容' : fe.short);
      _genResult = token.isCancelled
          ? '已停止，未改动任何内容'
          : '⚠️ ${fe.short}（详情：${fe.detail}）';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 未达标询问：接受当前字数 / 继续补写 / 放弃本次生成（放弃不落盘）。
  Future<String> _askUnderTarget(int total, int target,
      {bool force = false}) async {
    if (!mounted) return 'accept';
    final v = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('章节字数未达标', style: TextStyle(fontSize: 15)),
        content: Text(
            '目前 $total 字，目标 $target 字（下限 ${(target * 0.9).ceil()} 字）。'
            '${force ? '\n\n已补写多轮仍未达标，建议检查模型或调低单章目标字数。' : ''}'
            '\n\n· 接受：按当前字数落盘，并在结果里标注未达标'
            '\n· 继续补写：再补一轮（可随时点「停止生成」）'
            '\n· 放弃：不保存、不写状态卡，正文保持原样',
            style: const TextStyle(fontSize: 12, height: 1.6)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'giveup'),
              child: const Text('放弃本次生成', style: TextStyle(color: Colors.red))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'more'),
              child: const Text('继续补写')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'accept'),
              child: const Text('接受当前字数')),
        ],
      ),
    );
    return v ?? 'accept';
  }

  // ---------------- UI

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      _header(theme),
      if (_externalChange)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          color: theme.colorScheme.errorContainer,
          child: Row(children: [
            const Icon(Icons.info_outline, size: 14),
            const SizedBox(width: 8),
            const Expanded(
                child: Text('AI 已改动本章正文；编辑框里还是你的内容，未覆盖你的输入。',
                    style: TextStyle(fontSize: 11))),
            TextButton(
              onPressed: _adoptAiVersion,
              child: const Text('采用 AI 版本', style: TextStyle(fontSize: 11)),
            ),
          ]),
        ),
      if (_busy || _runner.finished || _runner.currentIndex >= 0)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          color: theme.colorScheme.surfaceContainerLow,
          child: StepProgressPanel(
            runner: _runner,
            compact: true,
            extraInfo: '已写 ${_busy ? _liveWords : WordCount.words(_bodyC.text)} / $_effectiveTarget 字',
          ),
        ),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          // 章节目录最多占可用宽度的 42%，窗口缩小时优先保证编辑区可读
          final cap = (box.maxWidth * 0.42).clamp(140.0, 420.0);
          final listW = _listWidth > cap ? cap : _listWidth;
          return Row(children: [
            SizedBox(width: listW, child: _chapterList(theme)),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => setState(() =>
                  _listWidth = (_listWidth + d.delta.dx).clamp(160.0, 420.0)),
              onHorizontalDragEnd: (_) async {
                final sp = await SharedPreferences.getInstance();
                await sp.setDouble('cw_list_width', _listWidth);
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: Container(
                  width: 5,
                  color: theme.dividerColor.withValues(alpha: 0.35),
                  alignment: Alignment.center,
                  child: Icon(Icons.drag_indicator, size: 11,
                      color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ),
            Expanded(child: _rightPane(theme)),
          ]);
        }),
      ),
    ]);
  }

  Widget _metaChip(ThemeData theme, IconData icon, String text) {
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 11.5, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(text,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant)),
      ]),
    );
  }

  Widget _toolChip(ThemeData theme,
      {required IconData icon,
      required String label,
      required String tip,
      required VoidCallback? onTap,
      bool active = false}) {
    final scheme = theme.colorScheme;
    final fg = active ? scheme.onPrimaryContainer : scheme.onSurface;
    return Tooltip(
      message: tip,
      child: Material(
        color: active
            ? scheme.primaryContainer.withValues(alpha: 0.75)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                  color: active
                      ? Colors.transparent
                      : scheme.outlineVariant.withValues(alpha: 0.45)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon,
                  size: 14,
                  color: active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(label,
                  style: TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w600, color: fg)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    final scheme = theme.colorScheme;
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.article_outlined,
                size: 17, color: scheme.onPrimaryContainer),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: Tooltip(
              message: '当前作品：${widget.work.title}',
              child: const Text('章节工作台',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 5, runSpacing: 4, children: [
          _metaChip(theme, Icons.memory_outlined,
              '窗口 ${widget.work.contextWindowTokens} tok'),
          _metaChip(theme, Icons.flag_outlined, '本章目标 $_effectiveTarget 字'),
        ]),
      ],
    );

    final primary = Row(mainAxisSize: MainAxisSize.min, children: [
      OutlinedButton.icon(
        onPressed: _busy ? null : _preparePacket,
        icon: const Icon(Icons.layers_outlined, size: 15),
        label: const Text('提炼写作包', style: TextStyle(fontSize: 11.5)),
      ),
      const SizedBox(width: 8),
      Tooltip(
        message: '按当前写作包分 8 步真正写入本章正文：展开节拍 → 分节生成 → '
            '补写达标 → 合并校验 → 状态卡 → 落盘。没有写作包会自动先提炼；'
            '生成中上方进度条显示第几步，右边「停止生成」可随时停。',
        child: FilledButton.icon(
          onPressed: _busy ? null : _generate,
          icon: const Icon(Icons.auto_awesome, size: 15),
          label: Text(_busy ? '生成中…' : '分步生成',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
        ),
      ),
      if (_busy) ...[
        const SizedBox(width: 6),
        IconButton(
          onPressed: () => _token?.cancel(),
          icon: const Icon(Icons.stop_circle_outlined, size: 18),
          tooltip: '停止生成',
          style: IconButton.styleFrom(foregroundColor: scheme.error),
        ),
      ],
    ]);

    final secondary = Row(mainAxisSize: MainAxisSize.min, children: [
      _toolChip(theme,
          icon: Icons.auto_awesome_outlined,
          label: 'AI 助手',
          tip: '打开本章 AI 对话小窗口（改写 / 续写 / 扩写；长指令自动转分步生成）',
          onTap: _busy
              ? null
              : () => AiPanel.show(context,
                  store: widget.store,
                  work: widget.work,
                  scope: 'chapter',
                  onChanged: widget.onChanged,
                  onGoChapter: (t) => _goChapterFlow(t))),
      const SizedBox(width: 6),
      _toolChip(theme,
          icon: _instruction.isEmpty
              ? Icons.notes_outlined
              : Icons.edit_note_outlined,
          label: _instruction.isEmpty ? '本章指令' : '本章指令 ✓',
          tip: '写「写 3000 字」临时指定目标字数，或补充本章侧重（生成与提炼都会带上）',
          active: _instruction.isNotEmpty,
          onTap: _busy ? null : _editInstruction),
      const SizedBox(width: 6),
      _toolChip(theme,
          icon: Icons.edit_note,
          label: '选中改写',
          tip: '先在正文里选中一段，再让 AI 续写 / 润色 / 重写 / 扩写（只改这一段）',
          onTap: _busy ? null : _rewriteSelected),
      const SizedBox(width: 6),
      _toolChip(theme,
          icon: Icons.tune,
          label: '写作设置',
          tip: '大纲节点 / 伏笔 / 术语 / 约束 / 上下文窗口设置',
          onTap: () => LongformDataDialog.show(context,
              store: widget.store, work: widget.work, onChanged: widget.onChanged)),
    ]);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
            bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.45))),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < 820;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (narrow) ...[
              titleBlock,
              const SizedBox(height: 8),
              // 极窄时主操作可横向滚动，绝不挤压或被裁掉
              SingleChildScrollView(
                  scrollDirection: Axis.horizontal, child: primary),
            ] else
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(child: titleBlock),
                const SizedBox(width: 12),
                primary,
              ]),
            const SizedBox(height: 8),
            SingleChildScrollView(
                scrollDirection: Axis.horizontal, child: secondary),
          ],
        );
      }),
    );
  }

  Widget _chapterList(ThemeData theme) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Expanded(
                child: Text('章节目录（${_chapters.length}）',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
            IconButton(
              onPressed: () => _addChapter(),
              icon: const Icon(Icons.add, size: 16),
              tooltip: '新建章节',
            ),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: _chapters.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('还没有章节\n点右上 + 新建一章，或让 AI 生成',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.5,
                            color: theme.colorScheme.onSurfaceVariant)),
                  ),
                )
              : ListView.builder(
                  itemCount: _chapters.length,
                  itemBuilder: (_, i) {
                    final e = _chapters[i];
                    // 当前选中章用编辑框实时值，其余用真实正文统计（不采信 AI 自报字数）
                    final words = i == _selected
                        ? WordCount.words(_bodyC.text)
                        : e.chapterWords;
                    final target = _effectiveTarget;
                    final status = WordCount.status(words, target);
                    final unsaved = i == _selected && _dirty ? ' · 未保存' : '';
                    final sel = i == _selected;
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      child: Material(
                        color: sel
                            ? theme.colorScheme.primaryContainer
                                .withValues(alpha: 0.7)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        child: ListTile(
                          dense: true,
                          selected: sel,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 0),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9)),
                          title: Text('${i + 1}. ${e.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight:
                                      sel ? FontWeight.w700 : FontWeight.w500)),
                          subtitle: Text('$words / $target 字 · $status$unsaved',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10,
                                  color: status == '已完成'
                                      ? Colors.green
                                      : status == '未达标'
                                          ? theme.colorScheme.error
                                          : theme.colorScheme.onSurfaceVariant)),
                          onTap: () => _select(i),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ]);

  Widget _rightPane(ThemeData theme) => Column(children: [
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLowest,
            border: Border(
                bottom: BorderSide(
                    color: theme.colorScheme.outlineVariant
                        .withValues(alpha: 0.45))),
          ),
          child: LayoutBuilder(builder: (context, box) {
            // 面板窄时标签去掉图标，保证三个视图名都完整可见（仍可横向滚动兜底）
            final compactTabs = box.maxWidth < 360;
            return Row(children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    _tabBtn(theme, 0, '正文编辑', Icons.article_outlined,
                        showIcon: !compactTabs),
                    _tabBtn(theme, 1, '写作包预览', Icons.layers_outlined,
                        showIcon: !compactTabs),
                    _tabBtn(theme, 2, '资料与索引', Icons.storage_outlined,
                        showIcon: !compactTabs),
                  ]),
                ),
              ),
              if (_saveHint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(_saveHint,
                      style: const TextStyle(fontSize: 10.5, color: Colors.green)),
                ),
            ]);
          }),
        ),
        Expanded(
          // 三个视图常驻，切回来时正文光标与滚动位置不丢
          child: IndexedStack(index: _view, children: [
            _editorPane(theme),
            _packetPane(theme),
            _dataPane(theme),
          ]),
        ),
      ]);

  Widget _tabBtn(ThemeData theme, int i, String label, IconData icon,
      {bool showIcon = true}) {
    final scheme = theme.colorScheme;
    final active = _view == i;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Material(
        color: active
            ? scheme.primaryContainer.withValues(alpha: 0.85)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _view = i),
          child: Container(
            height: 28,
            padding: EdgeInsets.symmetric(horizontal: showIcon ? 9 : 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (showIcon) ...[
                Icon(icon,
                    size: 14,
                    color: active
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant),
                const SizedBox(width: 5),
              ],
              Text(label,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _editorPane(ThemeData theme) {
    if (_current == null) {
      return const Center(child: Text('还没有章节，先在左侧新建一章'));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: LayoutBuilder(builder: (context, box) {
          // 窄面板：标题省略、保存按钮收短，保证撤销/重做/复制/保存都可见
          final compact = box.maxWidth < 380;
          return Row(children: [
            Expanded(
              child: Tooltip(
                message: _altCount
                    ? '当前显示：含标点字符数。点一下切回「字数（不含标点空白）」'
                    : '当前显示：字数（不含标点空白）。点一下切换「含标点字符数」',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => setState(() => _altCount = !_altCount),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Text(
                        '${_current!.title} · '
                        '${_altCount ? WordCount.chars(_bodyC.text) : WordCount.words(_bodyC.text)}'
                        '${_altCount ? ' 字符' : ' 字'}'
                        '${_dirty ? ' · 未保存' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
                onPressed: _undoStep,
                icon: const Icon(Icons.undo, size: 15),
                tooltip: '撤销（Ctrl+Z）',
                style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    maximumSize: const Size(30, 30),
                    padding: EdgeInsets.zero)),
            IconButton(
                onPressed: _redoStep,
                icon: const Icon(Icons.redo, size: 15),
                tooltip: '重做（Ctrl+Y）',
                style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    maximumSize: const Size(30, 30),
                    padding: EdgeInsets.zero)),
            IconButton(
                onPressed: () => copyText(context, _bodyC.text, label: '已复制本章正文'),
                icon: const Icon(Icons.copy, size: 15),
                tooltip: '复制本章',
                style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    maximumSize: const Size(30, 30),
                    padding: EdgeInsets.zero)),
            const SizedBox(width: 2),
            FilledButton.tonalIcon(
                onPressed: _saveBody,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 32)),
                icon: const Icon(Icons.save_outlined, size: 14),
                label: Text(compact ? '保存' : '保存（Ctrl+S）',
                    style: const TextStyle(fontSize: 11))),
          ]);
        }),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undoStep,
              const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redoStep,
            },
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(
              extra: [
                ChineseTextMenu.action('AI 改写选中段落', () => _rewriteSelected()),
              ],
            ),
              controller: _bodyC,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(fontSize: _cwFont(widget.ui, 13.5), height: 1.8),
              decoration: const InputDecoration(
                hintText: '在这里写正文，或点右上「提炼写作包」→「分步生成」让 AI 按本章上下文来写…',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
          ),
        ),
      ),
      if (_genResult.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          color: theme.colorScheme.surfaceContainerHighest,
          child: SelectableText(_genResult, contextMenuBuilder: ChineseTextMenu.builder(), style: const TextStyle(fontSize: 11)),
        ),
    ]);
  }

  Widget _packetPane(ThemeData theme) {
    final p = _packet;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('写作包预览 · 第 ${_selected + 1} 章',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('软件层决定 AI 必读哪些资料；每一节都可勾选/取消，改完立即影响下一次生成。',
            style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        if (p == null)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(30),
              child: Column(children: [
                Icon(Icons.layers_outlined, size: 40, color: theme.colorScheme.outlineVariant),
                const SizedBox(height: 8),
                const Text('还没有写作包', style: TextStyle(fontSize: 12.5)),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _preparePacket,
                  icon: const Icon(Icons.auto_awesome, size: 15),
                  label: const Text('提炼写作包', style: TextStyle(fontSize: 11.5)),
                ),
              ]),
            ),
          )
        else ...[
          Wrap(spacing: 8, runSpacing: 6, children: [
            _chip(theme, '预计输入', '${p.estimatedInputTokens} tok'),
            _chip(theme, '输入预算', '${p.inputBudgetTokens} tok'),
            _chip(theme, '输出预留', '${p.outputBudgetTokens} tok'),
            _chip(theme, '分节', '${p.enabled.length} 节'),
            _chip(theme, '本章目标', '$_effectiveTarget 字'),
            _chip(theme, '必读引用', '${p.enabled.expand((s) => s.refIds).length} 条'),
          ]),
          if (p.droppedTitles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('⚠️ 预算裁剪未带入：${p.droppedTitles.join('、')}（可手动勾回来或增大窗口）',
                  style: TextStyle(fontSize: 10.5, color: theme.colorScheme.error)),
            ),
          if (p.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('⚠️ ${p.note}',
                  style: TextStyle(fontSize: 10.5, color: theme.colorScheme.error)),
            ),
          const SizedBox(height: 8),
          const Text('本地提炼日志',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          ..._buildLog.map((l) => Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text('· $l',
                    style: TextStyle(fontSize: 10.5,
                        color: theme.colorScheme.onSurfaceVariant)),
              )),
          const SizedBox(height: 10),
          const Text('必读分节（可勾选）',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ...p.sections.map((s) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: CheckboxListTile(
                  dense: true,
                  value: s.enabled,
                  onChanged: (v) => setState(() {
                    s.enabled = v ?? false;
                    p.estimatedInputTokens = ChapterPacketBuilder.estimateTokens(p.toPrompt());
                  }),
                  title: Text('${s.title}  [${packetTierName(s.tier)}]',
                      style: const TextStyle(fontSize: 11.5)),
                  subtitle: Text(
                      '${ChapterPacketBuilder.estimateTokens(s.text)} tok'
                      '${s.refIds.isEmpty ? '' : ' · 引用 ${s.refIds.length} 条'}'
                      '\n${s.text.trim().isEmpty ? '（无内容）' : (s.text.trim().length > 160 ? '${s.text.trim().substring(0, 160)}…' : s.text.trim())}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10)),
                ),
              )),
          const SizedBox(height: 8),
          OverflowBar(spacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => copyText(context, p.toPrompt(), label: '已复制完整写作包'),
              icon: const Icon(Icons.copy, size: 14),
              label: const Text('复制完整写作包（prompt）', style: TextStyle(fontSize: 11)),
            ),
            OutlinedButton.icon(
              onPressed: () => widget.store.savePacketTemplate(widget.work, p),
              icon: const Icon(Icons.bookmark_add_outlined, size: 14),
              label: const Text('另存为模板', style: TextStyle(fontSize: 11)),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _chip(ThemeData theme, String k, String v) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text('$k：$v', style: const TextStyle(fontSize: 10.5)),
      );

  Widget _dataPane(ThemeData theme) {
    final w = widget.work;
    final idx = LocalIndex.rebuild(w);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('资料与本地索引', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          _chip(theme, '大纲节点', '${w.outlineNodes.length}'),
          _chip(theme, '状态卡', '${w.stateCards.length}'),
          _chip(theme, '伏笔', '${w.foreshadows.length}'),
          _chip(theme, '术语', '${w.glossary.length}'),
          _chip(theme, '索引文档', '${idx.size}'),
          _chip(theme, '写作包记录', '${w.packetRecords.length}'),
        ]),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: () => LongformDataDialog.show(context,
              store: widget.store, work: widget.work, onChanged: widget.onChanged),
          icon: const Icon(Icons.edit_outlined, size: 15),
          label: const Text('编辑大纲节点 / 伏笔 / 术语 / 约束 / 窗口',
              style: TextStyle(fontSize: 11.5)),
        ),
        const SizedBox(height: 12),
        Text(LongformMigration.describe(w, w.chapterCount),
            style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Text('生效范围约定：在人物卡 / 世界观 / 事件里加「生效起始章」「生效结束章」两个字段，'
            '检索与剧透检查会自动按章序过滤；不填则视为全书生效。字段本身仍是自由字段，可任意增删。',
            style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        const Text('最近写作包留档（能回答「这章当时 AI 读了什么」）',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        ...w.packetRecords.reversed.take(8).map((r) => ListTile(
              dense: true,
              leading: const Icon(Icons.layers_outlined, size: 15),
              title: Text('第 ${r['chapterOrder']} 章 · ${(r['sections'] as List? ?? []).length} 节',
                  style: const TextStyle(fontSize: 11)),
              subtitle: Text('${r['estimatedInputTokens']} tok · ${_shortAt(r['at'])}',
                  style: const TextStyle(fontSize: 10)),
            )),
      ]),
    );
  }

  static String _shortAt(dynamic v) {
    final t = v.toString();
    return t.length > 19 ? t.substring(0, 19) : t;
  }

  Future<void> _addChapter() async {
    final c = TextEditingController(text: '第 ${_chapters.length + 1} 章');
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('新建章节', style: TextStyle(fontSize: 14)),
        content: TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: c, decoration: const InputDecoration(labelText: '章节名')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('创建')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.isEmpty) return;
    final id = 'ch_${DateTime.now().microsecondsSinceEpoch}';
    final e = WbEntity(
        id: id,
        kind: 'chapter',
        order: _chapters.length,
        data: {'章节名': name, '正文': '', '字数': '0', '状态': '草稿'});
    await widget.store.applyEntityChange(widget.work,
        scope: 'chapter', entityId: id, after: e.toJson(), summary: '新建章节「$name」');
    if (!mounted) return;
    setState(() => _selected = _chapters.length - 1);
    widget.onChanged();
    await _loadBody();
  }
}

// ---------------------------------------------------------------- 长篇资料管理

class LongformDataDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  const LongformDataDialog(
      {super.key, required this.store, required this.work, required this.onChanged});

  static Future<void> show(BuildContext context,
          {required WorkbenchStore store,
          required WbWork work,
          required VoidCallback onChanged}) =>
      showDialog<void>(
        context: context,
        builder: (_) => LongformDataDialog(store: store, work: work, onChanged: onChanged),
      );

  @override
  State<LongformDataDialog> createState() => _LongformDataDialogState();
}

class _LongformDataDialogState extends State<LongformDataDialog> {
  int _tab = 0;
  late final TextEditingController _style;
  late final TextEditingController _taboos;
  late final TextEditingController _structure;
  late final TextEditingController _window;
  late final TextEditingController _target;

  @override
  void initState() {
    super.initState();
    final c = WorkConstraints.from(widget.work.constraints);
    _style = TextEditingController(text: c.style);
    _taboos = TextEditingController(text: c.taboos);
    _structure = TextEditingController(text: c.structureHint);
    _window = TextEditingController(text: '${widget.work.contextWindowTokens}');
    _target = TextEditingController(text: '${widget.work.chapterWordTarget}');
  }

  @override
  void dispose() {
    _style.dispose();
    _taboos.dispose();
    _structure.dispose();
    _window.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _persist() async {
    final before = WorkbenchStore.longformSnapshot(widget.work);
    final c = WorkConstraints.from(widget.work.constraints)
      ..style = _style.text
      ..taboos = _taboos.text
      ..structureHint = _structure.text;
    widget.work.constraints = c.toJson();
    final win = int.tryParse(_window.text.trim()) ?? 32000;
    final target = int.tryParse(_target.text.trim()) ?? 3500;
    final minWindow = (target * 1.6).ceil() + 2800;
    widget.work.contextWindowTokens = win < minWindow ? minWindow : win;
    widget.work.chapterWordTarget = target;
    await widget.store.persistWorkWithChange(
        widget.work, before, '修改长篇资料与上下文设置');
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('长篇资料与上下文设置', style: TextStyle(fontSize: 15)),
      content: SizedBox(
        width: 680,
        height: 500,
        child: Column(children: [
          SizedBox(
            height: 34,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final t in ['大纲节点', '伏笔', '术语表', '硬约束', '窗口与模型'])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(t, style: const TextStyle(fontSize: 11)),
                    selected: _tab == ['大纲节点', '伏笔', '术语表', '硬约束', '窗口与模型'].indexOf(t),
                    onSelected: (_) => setState(() => _tab = ['大纲节点', '伏笔', '术语表', '硬约束', '窗口与模型'].indexOf(t)),
                  ),
                ),
            ]),
          ),
          const Divider(height: 10),
          Expanded(
            child: _tab == 0
                ? _nodes(theme)
                : _tab == 1
                    ? _foreshadows(theme)
                    : _tab == 2
                        ? _glossary(theme)
                        : _tab == 3
                            ? _constraints(theme)
                            : _windowPane(theme),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
            onPressed: () async {
              await _persist();
              if (mounted) Navigator.pop(context);
            },
            child: const Text('保存')),
      ],
    );
  }

  Widget _nodes(ThemeData theme) {
    final w = widget.work;
    return Column(children: [
      Row(children: [
        Expanded(
            child: Text('${w.outlineNodes.length} 个节点 · 写某一章只带对应节点，几十万字细纲不用全带',
                style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant))),
        TextButton.icon(
          onPressed: () async {
            if (w.outlineNodes.isEmpty) {
              final chosen = w.currentOutline();
              final text = (chosen.data['大纲正文'] ?? '').toString();
              final before = WorkbenchStore.longformSnapshot(w);
              final cut = LongformMigration.splitOutline(text, workId: w.id);
              for (final n in cut) {
                n.outlineId = chosen.id;
              }
              w.outlineNodes.addAll(cut);
              await widget.store.persistWorkWithChange(w, before, '从现有大纲切分节点');
              widget.onChanged();
              if (mounted) setState(() {});
            } else {
              await _editNode(null);
            }
          },
          icon: const Icon(Icons.add, size: 14),
          label: Text(w.outlineNodes.isEmpty ? '从现有大纲一键切分' : '新增节点',
              style: const TextStyle(fontSize: 11)),
        ),
      ]),
      const SizedBox(height: 6),
      Expanded(
        child: w.outlineNodes.isEmpty
            ? const Center(child: Text('还没有大纲节点，点右上从现有大纲一键切分', style: TextStyle(fontSize: 11.5)))
            : ListView.builder(
                itemCount: w.outlineNodes.length,
                itemBuilder: (_, i) {
                  final n = w.outlineNodes[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      title: Text('${outlineKindName(n.kind)}｜${n.title}'
                          '${n.outlineId.isEmpty ? '' : ' · 《${w.outlineName(n.outlineId)}》'}',
                          style: const TextStyle(fontSize: 11.5)),
                      subtitle: Text(
                          '章 ${n.rangeStart}${n.rangeEnd > n.rangeStart ? '-${n.rangeEnd}' : ''} · ${n.status} · '
                          '正文 ${countWords(n.body)} 字 · 摘要 ${countWords(n.summary)} 字',
                          style: const TextStyle(fontSize: 10)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 15),
                          onPressed: () => _editNode(n),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 15, color: Colors.red),
                          tooltip: '删除节点',
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (_) => AlertDialog(
                                    title: const Text('删除大纲节点？', style: TextStyle(fontSize: 14)),
                                    content: Text('「${n.title}」的细纲正文与摘要会一并删除，不可恢复。',
                                        style: const TextStyle(fontSize: 11.5)),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(context, false),
                                          child: const Text('取消')),
                                      FilledButton(
                                          onPressed: () => Navigator.pop(context, true),
                                          child: const Text('删除')),
                                    ],
                                  ),
                                ) ??
                                false;
                            if (!ok) return;
                            final before = WorkbenchStore.longformSnapshot(widget.work);
                            widget.work.outlineNodes.remove(n);
                            await widget.store.persistWorkWithChange(
                                widget.work, before, '删除大纲节点「${n.title}」');
                            widget.onChanged();
                            if (mounted) setState(() {});
                          },
                        ),
                      ]),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Future<void> _editNode(OutlineNode? n) async {
    final node = n ?? OutlineNode(id: 'node_${DateTime.now().microsecondsSinceEpoch}',
        order: widget.work.outlineNodes.length,
        outlineId: widget.work.currentOutline().id);
    final cTitle = TextEditingController(text: node.title);
    final cBody = TextEditingController(text: node.body);
    final cSum = TextEditingController(text: node.summary);
    final cStart = TextEditingController(text: node.rangeStart > 0 ? '${node.rangeStart}' : '');
    final cEnd = TextEditingController(text: node.rangeEnd > 0 ? '${node.rangeEnd}' : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(n == null ? '新增大纲节点' : '编辑大纲节点', style: const TextStyle(fontSize: 14)),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: cTitle, decoration: const InputDecoration(labelText: '标题')),
              Row(children: [
                Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: cStart,
                    decoration: const InputDecoration(labelText: '起始章'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: cEnd,
                    decoration: const InputDecoration(labelText: '结束章'))),
              ]),
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: cSum, decoration: const InputDecoration(labelText: '摘要（缓存，供骨架与相邻节点用）'), maxLines: 2),
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: cBody, decoration: const InputDecoration(labelText: '细纲正文'), maxLines: 6),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: node.kind,
                items: const [
                  DropdownMenuItem(value: 'volume', child: Text('卷/部')),
                  DropdownMenuItem(value: 'arc', child: Text('幕/弧')),
                  DropdownMenuItem(value: 'chapter', child: Text('章纲')),
                  DropdownMenuItem(value: 'scene', child: Text('场景/节拍')),
                ],
                onChanged: (v) => node.kind = v ?? node.kind,
                decoration: const InputDecoration(labelText: '节点类型'),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) {
      cTitle.dispose(); cBody.dispose(); cSum.dispose(); cStart.dispose(); cEnd.dispose();
      return;
    }
    node.title = cTitle.text.trim();
    node.body = cBody.text;
    node.summary = cSum.text.trim().isEmpty
        ? (node.body.length > 200 ? node.body.substring(0, 200) : node.body)
        : cSum.text.trim();
    node.rangeStart = int.tryParse(cStart.text.trim()) ?? 0;
    node.rangeEnd = int.tryParse(cEnd.text.trim()) ?? 0;
    node.status = n?.status ?? '未写';
    final before = WorkbenchStore.longformSnapshot(widget.work);
    if (n == null) widget.work.outlineNodes.add(node);
    cTitle.dispose(); cBody.dispose(); cSum.dispose(); cStart.dispose(); cEnd.dispose();
    await widget.store.persistWorkWithChange(
        widget.work, before, n == null ? '新增大纲节点「${node.title}」' : '编辑大纲节点「${node.title}」');
    widget.onChanged();
    if (mounted) setState(() {});
  }

  Widget _foreshadows(ThemeData theme) {
    final w = widget.work;
    return Column(children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () async {
            final c = TextEditingController();
            final v = await showDialog<String>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('新增伏笔', style: TextStyle(fontSize: 14)),
                content: TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: c, decoration: const InputDecoration(labelText: '伏笔标题')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
                  FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('添加')),
                ],
              ),
            );
            c.dispose();
            if (v == null || v.isEmpty) return;
            final before = WorkbenchStore.longformSnapshot(w);
            w.foreshadows.add(Foreshadow(
                id: 'fs_${DateTime.now().microsecondsSinceEpoch}', title: v));
            await widget.store.persistWorkWithChange(w, before, '新增伏笔「$v」');
            widget.onChanged();
            if (mounted) setState(() {});
          },
          icon: const Icon(Icons.add, size: 14),
          label: const Text('新增伏笔', style: TextStyle(fontSize: 11)),
        ),
      ),
      Expanded(
        child: w.foreshadows.isEmpty
            ? const Center(child: Text('还没有伏笔', style: TextStyle(fontSize: 11.5)))
            : ListView.builder(
                itemCount: w.foreshadows.length,
                itemBuilder: (_, i) {
                  final f = w.foreshadows[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      title: Text(f.title, style: const TextStyle(fontSize: 11.5)),
                      subtitle: Text('埋于 ${f.plantedChapter.isEmpty ? '未填' : f.plantedChapter} · '
                          '预计 ${f.expectRange.isEmpty ? '未填' : f.expectRange} · ${f.status}',
                          style: const TextStyle(fontSize: 10)),
                      trailing: DropdownButton<String>(
                        value: f.status,
                        items: const [
                          DropdownMenuItem(value: '已埋', child: Text('已埋')),
                          DropdownMenuItem(value: '待回收', child: Text('待回收')),
                          DropdownMenuItem(value: '已回收', child: Text('已回收')),
                          DropdownMenuItem(value: '已废弃', child: Text('已废弃')),
                        ],
                        onChanged: (v) async {
                          final before = WorkbenchStore.longformSnapshot(w);
                          f.status = v ?? f.status;
                          await widget.store.persistWorkWithChange(
                              w, before, '更新伏笔「${f.title}」状态');
                          widget.onChanged();
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _glossary(ThemeData theme) {
    final w = widget.work;
    return Column(children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () async {
            final c = TextEditingController();
            final v = await showDialog<String>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('新增术语', style: TextStyle(fontSize: 14)),
                content: TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: c, decoration: const InputDecoration(labelText: '标准名称')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
                  FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('添加')),
                ],
              ),
            );
            c.dispose();
            if (v == null || v.isEmpty) return;
            final before = WorkbenchStore.longformSnapshot(w);
            w.glossary.add(GlossaryEntry(
                id: 'gl_${DateTime.now().microsecondsSinceEpoch}', term: v));
            await widget.store.persistWorkWithChange(w, before, '新增术语「$v」');
            widget.onChanged();
            if (mounted) setState(() {});
          },
          icon: const Icon(Icons.add, size: 14),
          label: const Text('新增术语', style: TextStyle(fontSize: 11)),
        ),
      ),
      Expanded(
        child: w.glossary.isEmpty
            ? const Center(child: Text('还没有术语；建议把人名、功法、等级数值统一登记', style: TextStyle(fontSize: 11.5)))
            : ListView.builder(
                itemCount: w.glossary.length,
                itemBuilder: (_, i) {
                  final g = w.glossary[i];
                  return ListTile(
                    dense: true,
                    title: Text('${g.term}（${g.category}）', style: const TextStyle(fontSize: 11.5)),
                    subtitle: Text(g.meaning.isEmpty ? '（未填释义，别名用逗号分隔）' : g.meaning,
                        style: const TextStyle(fontSize: 10)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 15),
                        tooltip: '编辑释义 / 类别 / 别名',
                        onPressed: () => _editGlossary(g),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 15, color: Colors.red),
                        onPressed: () async {
                          final before = WorkbenchStore.longformSnapshot(w);
                          final name = w.glossary[i].term;
                          w.glossary.removeAt(i);
                          await widget.store.persistWorkWithChange(
                              w, before, '删除术语「$name」');
                          widget.onChanged();
                          if (mounted) setState(() {});
                        },
                      ),
                    ]),
                  );
                },
              ),
      ),
    ]);
  }

  Future<void> _editGlossary(GlossaryEntry g) async {
    final term = TextEditingController(text: g.term);
    final meaning = TextEditingController(text: g.meaning);
    final aliases = TextEditingController(text: g.aliases.join('、'));
    String category = g.category;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(builder: (context, setLocal) => AlertDialog(
        title: const Text('编辑术语', style: TextStyle(fontSize: 14)),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: term, decoration: const InputDecoration(labelText: '标准名称')),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: category,
                items: const [
                  DropdownMenuItem(value: '人名', child: Text('人名')),
                  DropdownMenuItem(value: '地名', child: Text('地名')),
                  DropdownMenuItem(value: '功法', child: Text('功法')),
                  DropdownMenuItem(value: '等级', child: Text('等级')),
                  DropdownMenuItem(value: '组织', child: Text('组织')),
                  DropdownMenuItem(value: '其它', child: Text('其它')),
                ],
                onChanged: (v) => setLocal(() => category = v ?? category),
                decoration: const InputDecoration(labelText: '类别'),
              ),
              const SizedBox(height: 6),
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: meaning,
                  decoration: const InputDecoration(labelText: '释义 / 统一写法'),
                  maxLines: 3),
              const SizedBox(height: 6),
              TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: aliases,
                  decoration: const InputDecoration(
                      labelText: '别名（用、或逗号分隔，校验正文时会检查别名是否统一）')),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      )),
    );
    if (ok != true) {
      term.dispose(); meaning.dispose(); aliases.dispose();
      return;
    }
    final before = WorkbenchStore.longformSnapshot(widget.work);
    g.term = term.text.trim().isEmpty ? g.term : term.text.trim();
    g.category = category;
    g.meaning = meaning.text;
    g.aliases
      ..clear()
      ..addAll(aliases.text
          .split(RegExp(r'[、,，;；\s]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty));
    term.dispose(); meaning.dispose(); aliases.dispose();
    await widget.store.persistWorkWithChange(
        widget.work, before, '编辑术语「${g.term}」');
    widget.onChanged();
    if (mounted) setState(() {});
  }

  Widget _constraints(ThemeData theme) => SingleChildScrollView(
        child: Column(children: [
          Text('这些由软件拼进 prompt，不依赖模型自觉；章节生成和「改设定」共用同一份。',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: _style, decoration: const InputDecoration(labelText: '文风'), maxLines: 2),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: _taboos, decoration: const InputDecoration(labelText: '忌讳 / 禁止内容'), maxLines: 2),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: _structure, decoration: const InputDecoration(labelText: '章节结构习惯'), maxLines: 2),
          const SizedBox(height: 8),
          Text('另有固定约束：事实优先级 状态卡 > 大纲节点 > 设定 > 前情片段；'
              '不得引入未列出设定、不得改大纲/设定、不得剧透后期、必须接上章结尾。',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        ]),
      );

  Widget _windowPane(ThemeData theme) {
    final w = widget.work;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('输入预算 = 上下文窗口 − 输出预留；输出预留按单章目标字数 × 1.6 + 余量自动算，'
            '并据此限制 max_tokens，避免 3–4 千字被截断。',
            style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: _window,
            decoration: const InputDecoration(
                labelText: '模型上下文窗口（tok，如 32000 / 128000 / 200000）',
                helperText: '窗口需大于「单章输出预留 + 最小输入预算」，过小会自动上调并提示')),
        TextField(contextMenuBuilder: ChineseTextMenu.builder(), controller: _target, decoration: const InputDecoration(labelText: '单章目标字数')),
        const SizedBox(height: 12),
        Text('按作用域绑定模型（可选，不填则用当前接入点）。'
            '「章节」改资料与「章节生成」写正文默认同用当前接入点；'
            '若分开绑定，建议两处用同一个模型以免文风与设定不一致。',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
        const SizedBox(height: 6),
        ...['detail', 'outline', 'chapter', 'character', 'world', 'event',
          'verify', 'chapter_generate', 'outline_sync']
            .map((s) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    SizedBox(
                        width: 110,
                        child: Text(
                            s == 'verify'
                                ? '核验'
                                : s == 'chapter_generate'
                                    ? '章节生成'
                                    : s == 'outline_sync'
                                        ? '大纲联动（抽取设定）'
                                        : (kWbKindNames[s] ?? s),
                            style: const TextStyle(fontSize: 10.5))),
                    Expanded(
                      child: Text(w.modelByScope[s] ?? '（跟随当前接入点）',
                          style: const TextStyle(fontSize: 10.5)),
                    ),
                    TextButton(
                      onPressed: () async {
                        final list = await widget.store.providerConfigs();
                        if (!mounted) return;
                        final id = await showDialog<String>(
                          context: context,
                          builder: (_) => SimpleDialog(
                            title: const Text('选择接入点', style: TextStyle(fontSize: 13)),
                            children: [
                              SimpleDialogOption(
                                onPressed: () => Navigator.pop(context, '__clear__'),
                                child: const Text('跟随当前接入点', style: TextStyle(fontSize: 11.5)),
                              ),
                              ...list.map((c) => SimpleDialogOption(
                                    onPressed: () => Navigator.pop(context, c.id),
                                    child: Text('${c.name} · ${c.model}',
                                        style: const TextStyle(fontSize: 11.5)),
                                  )),
                            ],
                          ),
                        );
                        if (id == null) return;
                        final before = WorkbenchStore.longformSnapshot(w);
                        if (id == '__clear__') {
                          w.modelByScope.remove(s);
                        } else {
                          w.modelByScope[s] = id;
                        }
                        await widget.store.persistWorkWithChange(
                            w, before, '设置「$s」作用域模型');
                        widget.onChanged();
                        if (mounted) setState(() {});
                      },
                      child: const Text('设置', style: TextStyle(fontSize: 10.5)),
                    ),
                  ]),
                )),
      ]),
    );
  }
}
