import '../chinese_text_menu.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../llm_client.dart';
import '../provider_store.dart';
import '../typing_indicator.dart';
import 'ai_patch.dart';
import 'entities.dart';
import 'error_text.dart';
import 'longform_models.dart';
import 'long_text_writer.dart';
import 'outline_sync.dart';
import 'outline_sync_dialog.dart';
import 'library_store.dart';
import 'usage_ledger.dart';
import 'step_progress.dart';
import 'workbench_store.dart';

/// 吃掉 Esc 的空动作：小窗口只有点右上 × 才关。
void _noop() {}

/// 工作台 AI 调用封装：只走使用者自己配置的接入点，软件不提供任何联网服务。
class WbAiService {
  static Future<List<ProviderConfig>> providers() => ProviderStore().load();

  static Future<void> setActive(String id) =>
      ProviderStore().setActiveId(id);

  static Future<ProviderConfig> requireProvider() async {
    final store = ProviderStore();
    final list = await store.load();
    final active = await store.active(list);
    if (active == null) {
      throw LlmException('还没有配置接入点：请先到「接入点」页添加你自己的 OpenAI 兼容服务');
    }
    return active;
  }

  /// 现有调用方（核验 / 想法速成）保持整段返回。
  /// [onMetrics] 无论成功 / 取消 / 失败都会回调一次，供调用方记账，
  /// 保证「记录每次 AI 调用」覆盖核验、想法速成等不走 AI 面板的路径。
  static Future<String> complete(
    String prompt, {
    CancelToken? token,
    void Function(String chunk)? onChunk,
    void Function(String stage)? onStage,
    GenerationSettings? settings,
    bool includeUsage = false,
    ProviderConfig? config,
    Future<void> Function(StreamMetrics metrics, String result, String? error,
            ProviderConfig config)?
        onMetrics,
  }) async {
    final cfg = config ?? await requireProvider();
    final metrics = StreamMetrics();
    final buf = StringBuffer();
    var result = 'ok';
    String? error;
    var events = 0;
    var thinkChars = 0;
    String? lastStage;
    try {
      await for (final e in LlmClient().chatStreamWithMeta(
        config: cfg,
        messages: [
          {'role': 'user', 'content': prompt}
        ],
        cancelToken: token,
        settings: settings,
        includeUsage: includeUsage,
        disableThinking: settings?.disableThinking ?? false,
      )) {
        if (e.usage != null) metrics.applyUsage(e.usage!);
        events++;
        String? stage;
        if (e.connected) {
          stage = '已连接服务端，等待首个事件…';
        } else if (e.reasoning.isNotEmpty) {
          thinkChars += e.reasoning.length;
          stage = '模型思考中… $thinkChars 字 · 已收 $events 个事件';
        } else if (e.rawBytes > 0 && buf.isEmpty) {
          stage = '服务端已开始输出 · 已收 $events 个事件';
        }
        // 阶段变化或每 10 个事件回报一次，避免刷屏
        if (stage != null && (stage != lastStage || events % 10 == 0)) {
          onStage?.call(stage);
        }
        if (stage != null) lastStage = stage;
        if (e.reasoning.isNotEmpty) {
          // 思考 token 也是服务端真实输出，计入速度读数，但不进正文结果
          metrics.firstTokenAt ??= DateTime.now();
          metrics.addContent(e.reasoning);
        }
        if (e.content.isEmpty) continue;
        metrics.firstTokenAt ??= DateTime.now();
        metrics.addContent(e.content);
        buf.write(e.content);
        onChunk?.call(e.content);
      }
    } catch (e) {
      result = token?.isCancelled == true ? 'cancelled' : 'error';
      error = e.toString();
      rethrow;
    } finally {
      metrics.finish();
      if (token?.isCancelled == true) result = 'cancelled';
      await onMetrics?.call(metrics, result, error, cfg);
    }
    return buf.toString();
  }

  /// 带元数据的事件流：AI 面板可逐字显示、实时算 TTFT / tok/s。
  static Future<Stream<LlmStreamEvent>> stream(
    String prompt, {
    CancelToken? token,
    GenerationSettings? settings,
    bool includeUsage = false,
    ProviderConfig? config,
  }) async {
    final cfg = config ?? await requireProvider();
    return LlmClient().chatStreamWithMeta(
      config: cfg,
      messages: [
        {'role': 'user', 'content': prompt}
      ],
      cancelToken: token,
      settings: settings,
      includeUsage: includeUsage,
      disableThinking: settings?.disableThinking ?? false,
    );
  }
}

/// 统一 AI 面板：六页共用，只换 [scope]。
/// 小窗口对话 → AI 返回结构化 ops → 校验后落盘 → 显示已修改内容 + 前后对比 + 回退。
class AiPanel extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final String scope;
  final VoidCallback onChanged;
  final AiSession? resumeSession;
  /// 外壳回调：拖标题栏改位置 / 双击最大化 / 恢复默认大小。
  final ValueChanged<Offset>? onMove;
  final VoidCallback? onToggleMax;
  final VoidCallback? onResetSize;
  /// 由外壳在弹窗层关闭，保证「只有点 × 才关」。
  final VoidCallback? onClose;
  /// 「写/扩写几千字正文」这类指令自动转到章节工作台的分步生成通道。
  final ValueChanged<String>? onGoChapter;

  const AiPanel({
    super.key,
    required this.store,
    required this.work,
    required this.scope,
    required this.onChanged,
    this.resumeSession,
    this.onMove,
    this.onToggleMax,
    this.onResetSize,
    this.onClose,
    this.onGoChapter,
  });

  static const _kW = 'ai_panel_w';
  static const _kH = 'ai_panel_h';
  static const _kDx = 'ai_panel_dx';
  static const _kDy = 'ai_panel_dy';
  static const _kPrevW = 'ai_panel_prev_w'; // 最大化前的尺寸（还原用）
  static const _kPrevH = 'ai_panel_prev_h';
  static const _kMax = 'ai_panel_max'; // 关闭再开是否保持最大化

  static Future<void> _savePanel(SharedPreferences sp,
          {required double w,
          required double h,
          required double dx,
          required double dy}) async {
    await sp.setDouble(_kW, w);
    await sp.setDouble(_kH, h);
    await sp.setDouble(_kDx, dx);
    await sp.setDouble(_kDy, dy);
  }

  /// 以可缩放、可拖动的小窗口形式打开（尺寸与位置全局记忆）。
  static Future<void> show(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required String scope,
    required VoidCallback onChanged,
    AiSession? resumeSession,
    ValueChanged<String>? onGoChapter,
  }) async {
    // 没显式指定续接哪次对话时，自动接回「本作用域」最近一次会话：
    // 大纲 AI 里发的消息只在打开大纲 AI 时出现，切到人物卡 AI 看不到。
    final session = resumeSession ?? store.lastSessionFor(work, scope);
    final sp = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false, // 只有点右上 × 才关闭，点空白不关
      builder: (dialogContext) {
        final screen = MediaQuery.of(dialogContext).size;
        const inset = EdgeInsets.only(right: 24, bottom: 24, top: 48, left: 48);
        final maxW = (screen.width - inset.left - inset.right).clamp(360.0, double.infinity);
        final maxH = (screen.height - inset.top - inset.bottom).clamp(420.0, double.infinity);
        double w = (sp.getDouble(_kW) ?? 460).clamp(360.0, maxW);
        double h = (sp.getDouble(_kH) ?? 560).clamp(420.0, maxH);
        double dx = sp.getDouble(_kDx) ?? 0;
        double dy = sp.getDouble(_kDy) ?? 0;
        // 夹到可视区域内，避免窗口被拖丢
        dx = dx.clamp(-(maxW - w), 0.0);
        dy = dy.clamp(-(maxH - h), 0.0);

        void save() => _savePanel(sp, w: w, h: h, dx: dx, dy: dy);
        Timer? moveTimer;
        // 最大化前的尺寸：内存里先记，异步写盘用单独 key，绝不被 save() 覆盖
        double? prevW, prevH;

        return Dialog(
          insetPadding: inset,
          alignment: Alignment.bottomRight,
          child: StatefulBuilder(builder: (context, setLocal) {
            void apply(void Function() f) => setLocal(f);
            return Transform.translate(
              offset: Offset(dx, dy),
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CallbackShortcuts(
                        // 把 Esc 吃掉（不再触发默认的 DismissAction），
                        // 同时不用 PopScope —— 它会连右上 × 的 Navigator.pop 一起吞掉。
                        bindings: const {
                          SingleActivator(LogicalKeyboardKey.escape): _noop
                        },
                        child: AiPanel(
                        store: store,
                        work: work,
                        scope: scope,
                        onChanged: onChanged,
                        resumeSession: session,
                        onClose: () => Navigator.pop(dialogContext),
                        onGoChapter: (t) {
                          Navigator.pop(dialogContext);
                          onGoChapter?.call(t);
                        },
                        onMove: (d) => apply(() {
                          dx = (dx + d.dx).clamp(-(maxW - w), 0.0);
                          dy = (dy + d.dy).clamp(-(maxH - h), 0.0);
                          moveTimer?.cancel();
                          moveTimer = Timer(const Duration(milliseconds: 300), save);
                        }),
                        onToggleMax: () => apply(() {
                          final wasMax = sp.getBool(_kMax) ??
                              (w >= maxW * 0.78 && h >= maxH * 0.84);
                          if (wasMax) {
                            // 从独立的 prev key 还原，而不是被 save 写成最大化尺寸的 _kW/_kH
                            w = (prevW ?? sp.getDouble(_kPrevW) ?? 460)
                                .clamp(360.0, maxW);
                            h = (prevH ?? sp.getDouble(_kPrevH) ?? 560)
                                .clamp(420.0, maxH);
                          } else {
                            prevW = w;
                            prevH = h;
                            sp.setDouble(_kPrevW, w);
                            sp.setDouble(_kPrevH, h);
                            w = maxW * 0.8;
                            h = maxH * 0.85;
                          }
                          dx = dx.clamp(-(maxW - w), 0.0);
                          dy = dy.clamp(-(maxH - h), 0.0);
                          save(); // 当前形态（含最大化尺寸）写进 _kW/_kH
                          sp.setBool(_kMax, !wasMax);
                        }),
                        onResetSize: () => apply(() {
                          w = 460.0.clamp(360.0, maxW);
                          h = 560.0.clamp(420.0, maxH);
                          dx = 0;
                          dy = 0;
                          prevW = null;
                          prevH = null;
                          sp.remove(_kPrevW);
                          sp.remove(_kPrevH);
                          sp.setBool(_kMax, false);
                          save();
                        }),
                      ),
                      ),
                    ),
                  ),
                  // 右下角拖拽把手：改宽高
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => apply(() {
                        w = (w + d.delta.dx).clamp(360.0, maxW);
                        h = (h + d.delta.dy).clamp(420.0, maxH);
                        dx = dx.clamp(-(maxW - w), 0.0);
                        dy = dy.clamp(-(maxH - h), 0.0);
                      }),
                      onPanEnd: (_) => save(),
                      onDoubleTap: () => apply(() {
                        w = 460.0.clamp(360.0, maxW);
                        h = 560.0.clamp(420.0, maxH);
                        save();
                      }),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.open_in_full, size: 14),
                      ),
                    ),
                  ),
                ]),
              ),
            );
          }),
        );
      },
    );
  }

  @override
  State<AiPanel> createState() => _AiPanelState();
}

class _AiPanelState extends State<AiPanel> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _style = TextEditingController();
  final _scroll = ScrollController();
  final _tempC = TextEditingController();
  final _topPC = TextEditingController();
  final _maxTokC = TextEditingController();
  final _presenceC = TextEditingController();
  final _frequencyC = TextEditingController();
  final _seedC = TextEditingController();
  final List<_PanelMsg> _msgs = [];
  bool _busy = false;
  CancelToken? _token;
  AiSession? _session;

  List<ProviderConfig> _providers = [];
  String? _activeId;
  GenerationSettings _settings = GenerationSettings.empty;
  bool _includeUsage = false; // 尝试让服务端返回精确 usage
  bool _disableThinking = false; // 尝试让 thinking 模型跳过思考阶段
  final StepRunner _steps = StepRunner();
  /// 打开面板时锁定的大纲 id：AI 改写 / 长文本扩写都写回这一本，不受期间切换影响。
  late final String _outlineId;
  bool _settingsOpen = false;
  StreamMetrics? _metrics;
  // 连接 / 思考阶段的实时反馈：服务端在出 tok 但还没有正文时也要动起来
  int _rawEvents = 0;
  int _rawBytes = 0;
  int _thinkingChars = 0;
  String _thinkingText = '';
  String _stage = '';
  ProviderConfig? _requestCfg; // 本条请求实际用的接入点（可能是作用域绑定模型）
  Timer? _styleTimer;
  String _styleSaved = ''; // 「已保存为整本默认」提示

  @override
  void initState() {
    super.initState();
    _outlineId = widget.work.currentOutlineId;
    WidgetsBinding.instance.addObserver(this);
    // 整本作品文风：作品级持久化，每次打开小窗口都自动带出，不再是空框。
    _style.text = WorkConstraints.from(widget.work.constraints).style;
    _style.addListener(_onStyleChanged);
    final resume = widget.resumeSession;
    if (resume != null) {
      _session = resume;
      // 续接历史对话：把之前的消息按顺序还原，供继续交流
      for (var i = 0; i < resume.messages.length; i++) {
        final m = resume.messages[i];
        final role = m['role'] ?? 'assistant';
        final text = m['content'] ?? '';
        if (text.isEmpty) continue;
        // 结构化 ops 原始回复折叠成摘要，避免把 JSON 刷满小窗口
        if (m['failed'] == 'true') {
          final ins = (m['instruction'] ?? '').toString();
          final msg = _PanelMsg('assistant',
              '⚠️ 上次生成失败，已保留 ${WordCount.words(text)} 字；可重试或接着上次继续。');
          msg.retryText = ins;
          msg.partialText = text;
          msg.partialChars = WordCount.words(text);
          msg.continueText = ins;
          _msgs.add(msg);
          continue;
        }
        final folded = role == 'assistant' && text.trimLeft().startsWith('{');
        final msg = _PanelMsg(role,
            folded ? '（已执行那次修改指令，可继续说想改哪里）' : text);
        if (folded) msg.historyHint = '那次改动可在「变更历史」里逐条回退';
        _msgs.add(msg);
      }
      _msgs.add(_PanelMsg('assistant',
          '已接回「${kWbKindNames[widget.scope] ?? widget.scope}」上次的对话（${resume.messages.length} 条消息），'
          '可以继续说你的想法；点右上 + 可新开一段对话。'));
    } else {
      _session = widget.store.newSession(widget.work, widget.scope);
      _msgs.add(_PanelMsg('assistant',
          '这里是「${kWbKindNames[widget.scope] ?? widget.scope}」的 AI 助手。直接说想改哪里、加什么信息、或决定文风就行。改动会逐条给出前后对比，可以随时回退。'));
    }
    // 生成设置按作品 + 作用域记忆，不写回接入点配置
    _settings = GenerationSettings.fromJson(
        widget.store.settingsFor(widget.work, widget.scope));
    _includeUsage = _settings.includeUsage; // 随生成设置一起记忆
    _disableThinking = _settings.disableThinking;
    String v(double? x) => x?.toString() ?? '';
    _tempC.text = v(_settings.temperature);
    _topPC.text = v(_settings.topP);
    _maxTokC.text = _settings.maxTokens?.toString() ?? '';
    _presenceC.text = v(_settings.presencePenalty);
    _frequencyC.text = v(_settings.frequencyPenalty);
    _seedC.text = _settings.seed?.toString() ?? '';
    _loadProviders();
  }

  /// 新开一段对话：只清空当前视图并新建会话，旧会话仍留在历史里可随时接回。
  void _newSession() {
    if (_busy) return;
    setState(() {
      _session = widget.store.newSession(widget.work, widget.scope);
      _msgs.clear();
      _msgs.add(_PanelMsg('assistant',
          '已新开一段「${kWbKindNames[widget.scope] ?? widget.scope}」对话。之前的记录仍在「AI 对话历史」里。'));
      _steps.setup(<StepItem>[]);
      _stage = '';
      _thinkingText = '';
      _thinkingChars = 0;
      _rawEvents = 0;
      _rawBytes = 0;
    });
    _scrollDown();
  }

  Future<void> _loadProviders() async {
    final list = await WbAiService.providers();
    final cfg = list.isEmpty ? null : await ProviderStore().active(list);
    if (!mounted) return;
    setState(() {
      _providers = list;
      _activeId = cfg?.id;
    });
  }

  Future<void> _switchProvider(String? id) async {
    if (id == null) return;
    await WbAiService.setActive(id);
    if (!mounted) return;
    setState(() => _activeId = id);
    widget.onChanged();
  }

  ProviderConfig? get _current {
    for (final c in _providers) {
      if (c.id == _activeId) return c;
    }
    return _providers.isEmpty ? null : _providers.first;
  }

  @override
  void dispose() {
    _token?.cancel();
    _steps.dispose();
    _input.dispose();
    _styleTimer?.cancel();
    _style.removeListener(_onStyleChanged);
    WidgetsBinding.instance.removeObserver(this);
    _style.dispose();
    _scroll.dispose();
    _tempC.dispose();
    _topPC.dispose();
    _maxTokC.dispose();
    _presenceC.dispose();
    _frequencyC.dispose();
    _seedC.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 失焦 / 最小化 / 切到别的窗口时，App 绝不主动 cancel 在途请求。
    // 回到前台只刷新一下界面，让实时读数继续更新。
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
    super.didChangeAppLifecycleState(state);
  }

  /// 文风改动防抖写回作品级约束：一次设置，之后所有对话与章节生成都生效。
  void _onStyleChanged() {
    _styleTimer?.cancel();
    _styleTimer = Timer(const Duration(milliseconds: 700), () async {
      final v = _style.text.trim();
      await widget.store.setWorkStyle(widget.work, v);
      if (!mounted) return;
      setState(() => _styleSaved = '已保存为整本默认');
      widget.onChanged();
    });
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
      }
    });
  }

  static List<StepItem> get _editPlan => [
        StepItem(id: 'collect', title: '收集当前作用域内容', hint: '本地读取，不调用模型'),
        StepItem(id: 'context', title: '整理相关设定与硬约束', hint: '本地确定性完成'),
        StepItem(id: 'model', title: '调用模型生成修改方案', hint: '流式输出，可随时停止'),
        StepItem(id: 'parse', title: '解析并校验修改指令', hint: '非法操作一律丢弃'),
        StepItem(id: 'write', title: '写入并生成变更记录', hint: '只提交校验通过的部分'),
        StepItem(id: 'diff', title: '生成前后对比与回退入口', hint: '可逐条回退'),
      ];

  /// 长文本创作类指令：章节正文走 8 步生成、大纲/简介走纯文本分块通道，
  /// 都不再逼小模型把几千字正文塞进 JSON 字符串里。
  static bool _isLongTextInstruction(String t) {
    final m = RegExp(r'(\d{3,7})\s*字').firstMatch(t);
    final n = m == null ? 0 : (int.tryParse(m.group(1)!) ?? 0);
    // 必须是「写/扩/续一整段正文或大纲」的语境，光出现「600 字」「列个大纲」
    // 不能算长正文创作，否则会误关面板并启动 8 步生成覆盖本章正文。
    const ctx = r'(扩写|续写|改写|重写|细化|写正文|写满|补足|扩到|写到|生成正文|写出正文|正文|本章)';
    if (n >= 500 && RegExp(ctx).hasMatch(t)) return true;
    return RegExp(r'(扩写|续写|改写|重写|细化|写正文|写满|补足|扩到|写到|生成正文|写出正文)')
            .hasMatch(t) &&
        (m != null ||
            t.contains('正文') ||
            t.contains('大纲') ||
            t.contains('本章'));
  }

  /// 大纲 / 作品简介这类「整段文本」作用域，允许走纯文本分块通道。
  bool get _longTextScope =>
      widget.scope == 'outline' || widget.scope == 'detail';

  static List<StepItem> get _longPlan => [
        StepItem(id: 'collect', title: '读取当前内容与整本文风', hint: '本地完成，不调用模型'),
        StepItem(id: 'budget', title: '确定目标字数与分块轮数', hint: '按上下文窗口限制每轮输出'),
        StepItem(id: 'model', title: '分块生成纯文本', hint: '不要求返回 JSON，可随时停止'),
        StepItem(id: 'check', title: '统计字数并校验达标', hint: '下限 0.9 × 目标'),
        StepItem(id: 'write', title: '写入并生成变更记录', hint: '走统一写入管线，可回退'),
        StepItem(id: 'diff', title: '生成前后对比与回退入口', hint: '可逐条回退'),
      ];

  /// 大纲联动触发点：异步、不阻塞主气泡；与手动入口共用引擎的全局 epoch/token。
  /// 联动失败只提示，绝不影响已经写入的大纲、也不写任何设定。
  Future<void> _triggerOutlineSync(
    String beforeText,
    String afterText, {
    required String sessionId,
    String label = '大纲',
    String? outlineId,
  }) async {
    bool autoOn;
    try {
      autoOn = await OutlineSyncEngine.enabled();
    } catch (_) {
      return;
    }
    if (!autoOn) return;
    final token = OutlineSyncEngine.begin();
    final epoch = OutlineSyncEngine.epoch;
    try {
      final plan = await OutlineSyncEngine.propose(
        store: widget.store,
        work: widget.work,
        beforeText: beforeText,
        afterText: afterText,
        token: token,
        sessionId: sessionId,
        sourceLabel: label,
        outlineId: outlineId ?? _outlineId,
        onStage: (t) {
          if (mounted && OutlineSyncEngine.isCurrent(epoch, token)) {
            _steps.detail('大纲联动：$t');
          }
        },
      );
      if (!mounted || !OutlineSyncEngine.isCurrent(epoch, token) ||
          !plan.hasItems) return;
      await _showSyncDialog(plan, sessionId);
    } catch (e) {
      if (!mounted || !OutlineSyncEngine.isCurrent(epoch, token)) return;
      final m = ScaffoldMessenger.maybeOf(context);
      if (m == null) return;
      m.showSnackBar(SnackBar(
          content: Text('本次联动未完成，$label已保存（${friendlyError(e).short}）'),
          duration: const Duration(seconds: 4)));
    }
  }

  /// 确认框 → 一次批量写入（带 batchId）→ SnackBar 整批撤销。
  /// 取消后把清单挂到结果气泡，本次会话不再自动弹（方案 §5.6）。
  Future<void> _showSyncDialog(SyncPlan plan, String sessionId) async {
    final sid = sessionId.isEmpty ? null : sessionId;
    final ok = await OutlineSyncDialog.show(
      context,
      plan: plan,
      onApply: (p) async {
        final batch = p.toBatch(widget.work);
        final changes = await widget.store
            .applySyncBatch(widget.work, batch, aiSessionId: sid);
        widget.onChanged();
        if (mounted) {
          final m = ScaffoldMessenger.maybeOf(context);
          m?.hideCurrentSnackBar();
          m?.showSnackBar(SnackBar(
            content: Text('已同步 ${changes.length} 处设定（${p.selectedCount} 项）'),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: '撤销本次',
              onPressed: () async {
                final n = await widget.store.revertBatch(widget.work, batch.batchId);
                widget.onChanged();
                if (mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(content: Text('已撤销本次联动（$n 条变更）')));
                }
              },
            ),
          ));
        }
      },
    );
    if (!ok && mounted) {
      // 用户点了「不写入」：清单留到气泡按钮，可手动再打开，不自动重复弹
      setState(() {
        if (_msgs.isNotEmpty) _msgs.last.syncPlan = plan;
      });
    }
  }

  /// 资料库片段：作品开启引用且本机资料存在时，本地检索最相关片段（不联网、不调模型）。
  Future<List<LibraryHit>> _libraryHits(String instruction) async {
    final w = widget.work;
    if (!w.libraryEnabled || w.libraryIds.isEmpty) return <LibraryHit>[];
    try {
      final lib = LibraryStore();
      await lib.init();
      // 指令常是「扩写到 5000 字」这类通用话，拼上当前内容（已有大纲等）再检索，
      // 否则 2-gram 重合为 0，资料库永远搜不到片段。
      final scopeText = _currentScopeText().trim();
      final q = instruction.trim().isEmpty
          ? scopeText
          : '${instruction.trim()}\n${scopeText.length > 3000 ? scopeText.substring(0, 3000) : scopeText}';
      return await lib.search(q, w.libraryIds, maxBlocks: 6, maxChars: 2200);
    } catch (_) {
      return <LibraryHit>[];
    }
  }

  String _currentScopeText() {
    if (widget.scope == 'detail') return widget.work.intro;
    return (widget.work.outlineById(_outlineId) ?? widget.work.currentOutline())
        .field('大纲正文');
  }

  Future<ChangeSet?> _commitLongText(String text, String sessionId) async {
    if (widget.scope == 'outline') {
      final o = widget.work.outlineById(_outlineId) ?? widget.work.currentOutline();
      final data = Map<String, dynamic>.from(o.data);
      data['大纲正文'] = text;
      data.putIfAbsent('预计字数', () => widget.work.outlineTargetWords);
      final next = o.copy().toJson();
      next['data'] = data;
      return widget.store.applyEntityChange(
        widget.work,
        scope: 'outline',
        entityId: o.id,
        after: next,
        source: 'ai',
        summary: 'AI 扩写 / 细化大纲《${widget.work.outlineName(_outlineId)}》（${WordCount.words(text)} 字）',
        aiSessionId: sessionId,
      );
    }
    return widget.store.updateWorkMeta(
      widget.work,
      intro: text,
      source: 'ai',
      summary: 'AI 扩写作品简介（${WordCount.words(text)} 字）',
      aiSessionId: sessionId,
    );
  }

  /// 模型吐了「解释 + 半截 JSON + 正文」时，把抽出来的中文正文一键落盘。
  /// 同样走统一写入管线，带前后对比与回退，绝不静默覆盖。
  Future<void> _commitRetainedText(_PanelMsg m) async {
    if (_busy || m.partialText.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('写入留存的正文', style: TextStyle(fontSize: 15)),
        content: Text(
            '将把 ${m.partialChars} 字写入「${kWbKindNames[widget.scope] ?? widget.scope}」，'
            '替换该处现有内容。会产生一条变更记录，可在变更历史里回退。\n\n'
            '建议先点「查看详情」确认这段内容不是 JSON 残渣。',
            style: const TextStyle(fontSize: 12, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认写入')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cs = await _commitLongText(m.partialText, _session?.id ?? '');
    if (!mounted) return;
    setState(() {
      if (cs != null) m.changes.add(cs);
      m.partialText = '';
      m.partialChars = 0;
    });
    widget.onChanged();
  }

  /// 长文本指令走这里：不再逼模型把几千字中文塞进 JSON 字符串。
  Future<void> _longTextFlow(String text, {String? resumeFrom}) async {
    if (_busy) return;
    // 与主线 _send 对齐：作用域绑定为空时回退到当前接入点，仍为空则明确提示并返回，
    // 绝不把可空配置硬传给 required ProviderConfig。
    final scopedCfg = await widget.store.activeProviderConfig(scope: widget.scope);
    final cfg = scopedCfg ?? _current;
    if (cfg == null) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('还没有配置接入点', style: TextStyle(fontSize: 15)),
          content: const Text('请先到「接入点」页添加自己的 OpenAI 兼容服务，'
              '再使用长文本生成。',
              style: TextStyle(fontSize: 12, height: 1.5)),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          ],
        ),
      );
      return;
    }
    final target = LongTextWriter.targetOf(text);
    final effectiveTarget = target > LongTextWriter.maxTotal
        ? LongTextWriter.maxTotal
        : target;
    final beforeText = _currentScopeText();
    _input.clear();
    final live = _PanelMsg('assistant', '', live: true);
    setState(() {
      _msgs.add(_PanelMsg('user', text));
      _msgs.add(live);
      _metrics = StreamMetrics();
      _busy = true;
    });
    _scrollDown();
    final token = CancelToken();
    _token = token;
    final session = _session!;
    session.messages.add({'role': 'user', 'content': text});
    final metrics = _metrics!;
    _requestCfg = cfg;
    final style = WorkConstraints.from(widget.work.constraints).style;

    Future<void> record(String result, {String? error}) => UsageLedger.log(
          store: widget.store,
          work: widget.work,
          scope: widget.scope,
          config: cfg,
          metrics: metrics,
          prompt: '长文本指令：$text',
          result: result,
          error: error,
          sessionId: session.id,
        );

    _steps.setup(_longPlan);
    _steps.next();
    _steps.detail('现有 ${WordCount.words(beforeText)} 字'
        '${style.isEmpty ? ' · 未设整本文风' : ' · 整本文风已带入'}');
    _steps.next();
    _steps.detail('目标 $effectiveTarget 字 · 下限 ${(effectiveTarget * 0.9).ceil()} 字'
        '${target > LongTextWriter.maxTotal ? ' · 原目标 $target 字超过单次上限，将按上限生成并提示分批' : ''}');
    var partial = resumeFrom ?? '';
    var lastThinkShown = 0;
    live.liveText = '准备分块写纯文本（不要求 JSON）…';
    try {
      final res = await LongTextWriter.run(
        store: widget.store,
        work: widget.work,
        scope: widget.scope,
        instruction: text,
        currentText: beforeText,
        target: target,
        settings: _currentSettings(text),
        config: cfg,
        token: token,
        style: style,
        outlineId: _outlineId,
        libraryHits: await _libraryHits(text),
        metrics: metrics,
        initialText: partial,
        onStage: (t) {
          if (mounted) {
            _steps.detail(t);
            setState(() => live.liveText = '$t…');
          }
        },
        onThinking: (chars) {
          // 节流：每累计 80 字才刷新一次，避免每个思维 token 都重建界面。
          if (!mounted || chars - lastThinkShown < 80) return;
          lastThinkShown = chars;
          setState(() => live.liveText =
              '模型正在思考…已输出 $chars 字推理（只思考不写正文时会自动关闭思考重试）');
        },
        onProgress: (words, charCount, tail) {
          partial = tail;
          metrics.outputChars = charCount;
          metrics.firstTokenAt ??= DateTime.now();
          if (mounted) {
            setState(() => live.liveText =
                '正在写纯文本 · 已累计 $words / $effectiveTarget 字\n…$tail');
          }
        },
        commit: (t) => _commitLongText(t, session.id),
      );
      metrics.finish();
      session.messages.add({'role': 'assistant', 'content': res.text});
      await widget.store.saveSession(widget.work, session,
          changeIds: res.change == null
              ? []
              : [res.change!.id]);
      await record('ok');
      _steps.next(detail: '共 ${WordCount.words(res.text)} / ${res.target} 字'
          '${res.capped ? '（原目标 ${res.requestedTarget} 字，已提示分批）' : ''}');
      _steps.next(detail: res.log);
      _steps.next(detail: '已写入并生成变更记录');
      if (!mounted) return;
      setState(() {
        live.live = false;
        live.text = '${res.reached ? '已达标' : '未达标（已按本次结果写入）'}：'
            '共 ${WordCount.words(res.text)} / ${res.target} 字，'
            '已写入「${kWbKindNames[widget.scope] ?? widget.scope}」。'
            '${res.capped ? '\n⚠️ 原目标 ${res.requestedTarget} 字超过单次上限，'
                '本次只写到 ${res.target} 字，请再发一条指令继续。' : ''}'
            '\n这次走的是纯文本分块通道，模型不需要输出 JSON。';
        if (res.change != null) live.changes.add(res.change!);
        _busy = false;
        _token = null;
      });
      _steps.finish();
      if (widget.scope == 'outline') {
        unawaited(_triggerOutlineSync(beforeText, res.text,
            sessionId: session.id,
            outlineId: _outlineId,
            label: '大纲《${widget.work.outlineName(_outlineId)}》'));
      }
      widget.onChanged();
      _scrollDown();
    } catch (e) {
      final fe = friendlyError(e);
      _steps.fail(token.isCancelled ? '已停止，未修改任何内容' : fe.short);
      if (partial.isNotEmpty) {
        session.messages.add({
          'role': 'assistant',
          'content': partial,
          'failed': 'true',
          'instruction': text,
        });
      }
      await widget.store.saveSession(widget.work, session);
      await record('error', error: fe.detail);
      if (!mounted) return;
      setState(() {
        live.live = false;
        live.text = token.isCancelled
            ? '已停止，未修改任何内容'
            : (partial.isNotEmpty
                ? '⚠️ ${fe.short}（已生成部分已保留，可接着上次继续）'
                : '⚠️ ${fe.short}');
        live.errorDetail = token.isCancelled ? '' : fe.detail;
        live.retryText = text;
        live.partialText = partial;
        live.partialChars = WordCount.words(partial);
        live.continueText = text;
        _busy = false;
        _token = null;
      });
      _scrollDown();
    }
  }

  Future<void> _send({String? preset, String? resumeFrom}) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _busy) return;
    if (_isLongTextInstruction(text)) {
      if (widget.scope == 'chapter' && widget.onGoChapter != null) {
        widget.onGoChapter!(text); // 章节正文 → 8 步生成通道
        return;
      }
      if (_longTextScope) {
        await _longTextFlow(text); // 大纲 / 简介 → 纯文本分块通道
        return;
      }
      // 人物卡 / 世界观 / 事件是条目型数据，长文本请到大纲或章节工作台
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('这类长文本请到「大纲」页或「章节工作台」写；'
                '当前页面只适合改几条设定。'),
            duration: Duration(seconds: 4)));
      }
      return;
    }
    _input.clear();
    final live = _PanelMsg('assistant', '', live: true);
    setState(() {
      _msgs.add(_PanelMsg('user', text));
      _msgs.add(live);
      _metrics = StreamMetrics();
      _busy = true;
    });
    _scrollDown();
    final token = CancelToken();
    _token = token;
    final session = _session!;
    session.messages.add({'role': 'user', 'content': text});
    final metrics = _metrics!;
    final cfg = _current;
    final buf = StringBuffer();
    _steps.setup(_editPlan);
    _steps.next();
    _rawEvents = 0;
    _rawBytes = 0;
    _thinkingChars = 0;
    _thinkingText = '';
    _stage = '请求已发出，等待服务端连接…';
    live.liveText = _stage;

    Future<void> recordUsage(String result, {String? error}) =>
        UsageLedger.log(
          store: widget.store,
          work: widget.work,
          scope: widget.scope,
          config: _requestCfg ?? cfg,
          metrics: metrics,
          prompt: _lastPrompt ?? '',
          result: result,
          error: error,
          sessionId: session.id,
        );

    try {
      _lastPrompt = buildWritingPrompt(
        work: widget.work,
        scope: widget.scope,
        userInstruction: text,
        style: _style.text.trim().isEmpty ? null : _style.text.trim(),
        outlineId: _outlineId,
        libraryHits: await _libraryHits(text),
      );
      if (resumeFrom != null && resumeFrom.trim().isNotEmpty) {
        _lastPrompt = '${_lastPrompt!}\n\n【上次中断时已生成的部分，请接着继续输出完整 JSON，'
            '不要重复已生成内容】\n${resumeFrom.length > 6000 ? resumeFrom.substring(resumeFrom.length - 6000) : resumeFrom}';
      }
      _steps.detail('已组装 ${_lastPrompt!.length} 字符的指令');
      _steps.next();
      _steps.detail('按作用域取当前作品约束与设定摘要');
      final scopedCfg = await widget.store.activeProviderConfig(scope: widget.scope);
      _requestCfg = scopedCfg;
      _steps.next();
      final stream = await WbAiService.stream(
        _lastPrompt!,
        token: token,
        settings: _currentSettings(text),
        includeUsage: _includeUsage,
        config: scopedCfg,
      );
      await for (final e in stream) {
        if (e.usage != null) metrics.applyUsage(e.usage!);
        if (e.connected) {
          _stage = '已连接服务端，等待首个事件…';
          _steps.detail('连接已建立，服务端可能在预填充提示词或输出思考内容');
        }
        if (e.rawBytes > 0) {
          _rawEvents++;
          _rawBytes += e.rawBytes;
          if (_stage == '已连接服务端，等待首个事件…') {
            _stage = '服务端已开始输出';
          }
        }
        if (e.reasoning.isNotEmpty) {
          metrics.firstTokenAt ??= DateTime.now();
          metrics.addContent(e.reasoning); // 思考 token 也是真实输出，计入速度
          _thinkingChars += e.reasoning.length;
          if (_thinkingText.length < 6000) _thinkingText += e.reasoning;
          _stage = '模型思考中（thinking 模型会先输出一段推理）';
          _steps.detail('思考中 $_thinkingChars 字 · ${_speedText(metrics)}');
        }
        if (e.content.isNotEmpty) {
          metrics.firstTokenAt ??= DateTime.now();
          metrics.addContent(e.content);
          buf.write(e.content);
          _stage = '正在生成修改方案';
          _steps.detail('已输出 ${metrics.outputChars} 字 · ${_speedText(metrics)}');
        }
        if (e.connected || e.rawBytes > 0 ||
            e.reasoning.isNotEmpty || e.content.isNotEmpty) {
          if (mounted) {
            setState(() => live.liveText = _liveLine(buf, metrics));
          }
        }
        if (e.done) break;
      }
      metrics.finish();
      if (token.isCancelled) {
        await recordUsage('cancelled');
        await widget.store.saveSession(widget.work, session);
        _steps.skip('已停止，未修改任何内容');
        _steps.finish();
        if (!mounted) return;
        setState(() {
          live.live = false;
          live.text = '已停止，未修改任何内容';
          _busy = false;
          _token = null;
        });
        _scrollDown();
        return;
      }
      _steps.next(detail: '共 ${metrics.outputChars} 字（含思考）· 正文 ${WordCount.words(buf.toString())} 字');
      final raw = buf.toString();
      final patch = WbPatch.fromText(raw);
      _steps.detail(patch.repaired
          ? '模型返回的格式不完整，已尽力修复出 ${patch.ops.length} 条操作（残缺部分已丢弃）'
          : '解析出 ${patch.ops.length} 条操作');
      session.messages.add({'role': 'assistant', 'content': raw});
      // 模型没给可应用的修改指令、直接吐了一段正文：留档 + 中文说明，不算崩溃。
      if (patch.ops.isEmpty && patch.plainText.isNotEmpty) {
        await widget.store.saveSession(widget.work, session);
        await recordUsage('ok');
        _steps.skip('模型返回的是一段正文，不是修改指令；已保留原样，未改动作品');
        _steps.finish();
        if (!mounted) return;
        setState(() {
          live.live = false;
          live.text = '⚠️ 模型返回的是一段正文而不是修改指令，本次未改动作品；'
              '已保留 ${WordCount.words(patch.plainText)} 字，可点「查看详情」复制，或重试。';
          live.errorDetail = patch.plainText;
          live.retryText = text;
          live.partialText = patch.plainText;
          live.partialChars = WordCount.words(patch.plainText);
          _busy = false;
          _token = null;
        });
        _scrollDown();
        return;
      }
      if (patch.ops.isEmpty && patch.plainText.isEmpty) {
        await widget.store.saveSession(widget.work, session);
        await recordUsage('ok');
        _steps.skip(patch.repaired
            ? '模型返回的格式不完整且无法修复，本次未改动作品'
            : '模型没给出可应用的修改，本次未改动作品');
        _steps.finish();
        if (!mounted) return;
        setState(() {
          live.live = false;
          final onlyThinking = _thinkingChars > 0 && buf.isEmpty;
          live.text = onlyThinking
              ? '⚠️ 模型把输出额度都用在了思考上（只输出思考、没有写正文），本次未改动作品；'
                  '请在 LM Studio 里关闭该模型的思考开关，或勾选生成设置里的「尝试关闭模型思考」后重试。'
              : '⚠️ 模型没给出可应用的修改（返回的格式不完整），本次未改动作品；可重试、'
                  '换模型，或点「转到分步生成写正文」。';
          live.retryText = text;
          _busy = false;
          _token = null;
        });
        _scrollDown();
        return;
      }
      _steps.next();
      final changes = await applyWbPatch(
        widget.store,
        widget.work,
        patch,
        sessionId: session.id,
      );
      await widget.store.saveSession(widget.work, session,
          changeIds: changes.map((e) => e.id).toList());
      _steps.detail('已写入 ${changes.length} 处修改');
      if (widget.scope == 'outline') {
        for (final c in changes) {
          if (c.scope != 'outline') continue;
          final b = ((c.before?['data'] as Map? ?? {})['大纲正文'] ?? '').toString();
          final a = ((c.after['data'] as Map? ?? {})['大纲正文'] ?? '').toString();
          if (b != a && a.trim().isNotEmpty) {
            unawaited(_triggerOutlineSync(b, a,
                sessionId: session.id,
                outlineId: c.entityId,
                label: c.entityId == null
                    ? '大纲'
                    : '大纲《${widget.work.outlineName(c.entityId!)}》'));
            break;
          }
        }
      }
      await recordUsage('ok');
      _steps.next();
      if (!mounted) return;
      setState(() {
        live.live = false;
        live.text = (patch.reply.isEmpty ? '已按你的要求处理。' : patch.reply) +
            (patch.repaired ? '\n（模型返回的格式不完整，已尽力修复并丢弃残缺部分）' : '');
        live.changes.addAll(changes);
        live.thinkingText = _thinkingText;
        live.thinkingChars = _thinkingChars;
        live.metricsText = _metricsLine(metrics) +
            (_thinkingChars > 0 ? ' · 思考 $_thinkingChars 字' : '');
        _busy = false;
        _token = null;
      });
      _steps.detail('对比与回退入口已就绪');
      _steps.finish();
      widget.onChanged();
      _scrollDown();
    } catch (e) {
      final fe = friendlyError(e);
      _steps.fail(fe.short);
      // 失败那次的原始回复也留进对话历史，关掉面板后仍可重试 / 接着继续
      if (buf.isNotEmpty) {
        session.messages.add({
          'role': 'assistant',
          'content': buf.toString(),
          'failed': 'true',
          'instruction': text,
        });
      }
      await widget.store.saveSession(widget.work, session);
      await recordUsage('error', error: fe.detail);
      if (!mounted) return;
      // 已经吐过内容才断：多半是窗口失焦/最小化导致的连接节流，
      // 明确告诉使用者「生成到哪了、内容没丢、能接着来」。
      final interrupted = !token.isCancelled && metrics.outputChars > 0;
      setState(() {
        live.live = false;
        live.text = token.isCancelled
            ? '已停止，未修改任何内容'
            : (interrupted
                ? '⚠️ 生成中断（已输出 ${metrics.outputChars} 字，内容已保留，可接着上次继续）'
                : '⚠️ ${fe.short}');
        live.errorDetail = token.isCancelled ? '' : fe.detail;
        if (!token.isCancelled) {
          live.retryText = text;
          // 中断（含失焦/最小化导致的断流）时已生成的部分不丢，可接着继续
          live.partialText = buf.toString();
          live.partialChars = metrics.outputChars;
          live.continueText = text;
        }
        _busy = false;
        _token = null;
      });
      _scrollDown();
    }
  }

  /// 从「上次中断时已生成的内容」继续，不重头再来。
  Future<void> _continueFrom(String continueText, String partial) {
    if (continueText.trim().isEmpty || _busy) return Future.value();
    _input.clear();
    if (_isLongTextInstruction(continueText) && _longTextScope) {
      return _longTextFlow(continueText, resumeFrom: partial);
    }
    return _send(preset: continueText, resumeFrom: partial);
  }

  /// 等待/生成阶段的实时文案：即使模型只在思考、没有正文，界面也会动。
  String _liveLine(StringBuffer buf, StreamMetrics m) {
    final parts = <String>[_stage.isEmpty ? '准备中…' : _stage];
    if (_rawEvents > 0) {
      parts.add('已收 $_rawEvents 个事件 / 约 $_rawBytes 字节');
    }
    if (_thinkingChars > 0) parts.add('思考 $_thinkingChars 字');
    parts.add('${m.outputChars} 字 · ${_speedText(m)} · TTFT ${m.ttftMs ?? 0}ms');
    final raw = buf.toString();
    final tail = raw.length > 160 ? '…${raw.substring(raw.length - 160)}' : raw;
    return '${parts.join(' · ')}${tail.isEmpty ? '' : '\n$tail'}';
  }

  /// 当前表单里的生成设置（未点「记住设置」也生效于本次请求）。
  GenerationSettings _currentSettings([String instruction = '']) {
    double? d(String s) => double.tryParse(s.trim());
    int? i(String s) => int.tryParse(s.trim());
    // 指令里写了「N 字」而生成设置留空时，自动给足输出上限，
    // 否则服务端默认 max_tokens 会把长 JSON / 长正文截断。
    var maxTokens = i(_maxTokC.text);
    if (maxTokens == null) {
      final m = RegExp(r'(\d{2,7})\s*字').firstMatch(instruction);
      final n = m == null ? 0 : (int.tryParse(m.group(1)!) ?? 0);
      if (n > 0) {
        maxTokens = (n * 1.6).ceil() + 800;
        final window = widget.work.contextWindowTokens;
        if (window > 0) maxTokens = maxTokens.clamp(1, (window * 0.4).ceil());
      }
    }
    return GenerationSettings(
      temperature: d(_tempC.text),
      topP: d(_topPC.text),
      maxTokens: maxTokens,
      presencePenalty: d(_presenceC.text),
      frequencyPenalty: d(_frequencyC.text),
      seed: i(_seedC.text),
      includeUsage: _includeUsage,
      disableThinking: _disableThinking,
    );
  }

  String? _lastPrompt;

  String _speedText(StreamMetrics m) {
    final now = DateTime.now();
    final from = m.firstTokenAt ?? m.startedAt;
    final ms = now.difference(from).inMilliseconds;
    if (ms <= 0) return '— tok/s';
    return '${(m.estimatedOutputTokens * 1000.0 / ms).toStringAsFixed(1)} tok/s';
  }

  String _metricsLine(StreamMetrics m) =>
      'TTFT ${m.ttftMs ?? 0}ms · 耗时 ${m.elapsedMs ?? 0}ms · '
      '${m.tokensPerSecond?.toStringAsFixed(1) ?? '—'} tok/s · '
      '${m.hasExactUsage ? '' : '预计 '}输出 ${m.outputTokens} tok';

  /// 生成设置：按作品 + 作用域记忆，只覆盖本次请求，不写回接入点配置。
  Widget _generationSettings(ThemeData theme) {
    final temp = _tempC, topP = _topPC, maxTok = _maxTokC;
    final presence = _presenceC, frequency = _frequencyC, seed = _seedC;

    return StatefulBuilder(builder: (context, setLocal) {
      Widget field(String label, TextEditingController c, String hint) => Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 6, bottom: 6),
              child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                controller: c,
                keyboardType: TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(fontSize: 11),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: label,
                  hintText: hint,
                  labelStyle: const TextStyle(fontSize: 10),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setLocal(() {}),
              ),
            ),
          );

      Future<void> save() async {
        final s = _currentSettings();
        setState(() => _settings = s);
        await widget.store.saveSettings(
            widget.work, widget.scope, s.toJson());
        await widget.store.setIncludeUsage(s.includeUsage);
      }

      return Container(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        padding: const EdgeInsets.fromLTRB(10, 8, 4, 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('生成设置 · 只对「${kWbKindNames[widget.scope] ?? widget.scope}」生效',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Row(children: [
            field('温度', temp, '默认 ${_current?.temperature ?? 0.7}'),
            field('核采样', topP, 'top_p，留空不发送'),
            field('最大输出', maxTok, 'max_tokens，留空不限'),
          ]),
          Row(children: [
            field('话题重复', presence, 'presence，留空不发送'),
            field('词频重复', frequency, 'frequency，留空不发送'),
            field('随机种子', seed, 'seed，留空不发送'),
          ]),
          Row(children: [
            Expanded(
              child: CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('尝试关闭模型思考', style: TextStyle(fontSize: 10.5)),
                value: _disableThinking,
                onChanged: (v) async {
                  final on = v ?? false;
                  setState(() {
                    _disableThinking = on;
                    _settings = _settings.copyWith(disableThinking: on);
                  });
                  await widget.store.saveSettings(
                      widget.work, widget.scope, _settings.toJson());
                },
              ),
            ),
            Expanded(
              child: CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('尝试获取精确用量', style: TextStyle(fontSize: 10.5)),
                value: _includeUsage,
                onChanged: (v) async {
                  final on = v ?? false;
                  setState(() {
                    _includeUsage = on;
                    _settings = _settings.copyWith(includeUsage: on);
                  });
                  await widget.store.saveSettings(
                      widget.work, widget.scope, _settings.toJson());
                  await widget.store.setIncludeUsage(on);
                },
              ),
            ),
            TextButton(
                onPressed: () async {
                  await save();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('已记住本作品该页面的生成设置')));
                },
                child: const Text('记住设置', style: TextStyle(fontSize: 11))),
          ]),
          Text('温度控制发散度；top_p 控制候选范围；max_tokens 限制单次输出；'
              'presence/frequency 抑制重复；seed 固定随机数种子（部分服务支持）。'
              '留空即不发送该参数；未点「记住设置」时仅本次生效。'
              'thinking 模型会先输出一大段推理（服务端在出 tok、界面看着像没反应），'
              '勾上「尝试关闭模型思考」可跳过；网关不认该参数会自动降级。',
              style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant)),
          Text('精确用量需网关支持，失败自动回退估算。',
              style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant)),
        ]),
      );
    });
  }

  Future<void> _revert(ChangeSet c, _PanelMsg msg) async {
    final ok = await widget.store.revert(widget.work, c.id);
    if (!mounted) return;
    if (ok) {
      setState(() => msg.reverted.addAll([c.id]));
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.deferToChild,
          onPanUpdate: (d) => widget.onMove?.call(d.delta),
          onDoubleTap: widget.onToggleMax,
          child: Row(children: [
          Icon(Icons.auto_awesome, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: '当前作品：${widget.work.title}｜'
                  '${widget.store.sessionCountFor(widget.work, widget.scope)} 段本页对话历史',
              child: Text(
                  'AI · ${kWbKindNames[widget.scope] ?? widget.scope}'
                  '${widget.store.sessionCountFor(widget.work, widget.scope) > 0 ? ' · 本页历史 ${widget.store.sessionCountFor(widget.work, widget.scope)} 段' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          IconButton(
            onPressed: _busy ? null : _newSession,
            icon: const Icon(Icons.add_comment_outlined, size: 17),
            tooltip: '新开一段对话（历史仍保留在「AI 对话历史」）',
          ),
          IconButton(
            onPressed: widget.onResetSize,
            icon: const Icon(Icons.fit_screen, size: 17),
            tooltip: '恢复默认大小（拖右下角改尺寸、拖标题栏改位置、双击标题栏最大化）',
          ),
          IconButton(
            onPressed: widget.onClose ?? () => Navigator.pop(context),
            icon: const Icon(Icons.close, size: 18),
            tooltip: '关闭对话（只有点这里才会关）',
          ),
        ]),
        ),
      ),
      // 接入点快切：工作台里换模型不必回聊天模式
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              isDense: true,
              initialValue: _providers.any((c) => c.id == _activeId)
                  ? _activeId
                  : null,
              decoration: const InputDecoration(
                isDense: true,
                labelText: '当前接入点',
                labelStyle: TextStyle(fontSize: 11),
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontSize: 11.5),
              items: _providers
                  .map((c) => DropdownMenuItem<String>(
                        value: c.id,
                        child: Text('${c.name} · ${c.model}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: _switchProvider,
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            onPressed: () => setState(() => _settingsOpen = !_settingsOpen),
            icon: Icon(_settingsOpen ? Icons.tune : Icons.tune_outlined, size: 18),
            tooltip: '生成设置',
          ),
        ]),
      ),
      if (_settingsOpen) _generationSettings(theme),
      if (_busy || _steps.finished)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: StepProgressPanel(runner: _steps, compact: true),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: _style,
          decoration: InputDecoration(
            isDense: true,
            labelText: '整本作品文风（自动保存，全书生效）',
            helperText: _styleSaved.isEmpty
                ? '设定一次，每次对话与章节生成都生效；详情页/顶栏也能改'
                : _styleSaved,
            border: const OutlineInputBorder(),
          ),
          style: const TextStyle(fontSize: 12),
        ),
      ),
      Expanded(
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.all(12),
          itemCount: _msgs.length,
          itemBuilder: (_, i) => _bubble(theme, _msgs[i]),
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Row(children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter, control: true):
                      () => _send(),
                },
                child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                  controller: _input,
                  minLines: 1,
                  maxLines: 3,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '想改哪里 / 加什么信息 / 决定风格…（发送：Ctrl+Enter）',
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _busy ? () => _token?.cancel() : () => _send(),
              icon: Icon(_busy ? Icons.stop : Icons.send, size: 18),
              tooltip: _busy ? '停止' : '发送',
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _bubble(ThemeData theme, _PanelMsg m) {
    final isUser = m.role == 'user';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 410),
        decoration: BoxDecoration(
          color: isUser
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.live)
              Row(children: [
                const TypingDots(dotSize: 5),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    m.liveText.isEmpty ? '等待首个字…' : m.liveText,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, height: 1.4),
                  ),
                ),
              ])
            else
              SelectableText(m.text, contextMenuBuilder: ChineseTextMenu.builder(), style: const TextStyle(fontSize: 12.5)),
            if (m.historyHint.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(m.historyHint,
                    style: TextStyle(fontSize: 10,
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
            if (m.metricsText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(m.metricsText,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
            if (m.thinkingText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('本次模型的思考内容', style: TextStyle(fontSize: 14)),
                      content: SizedBox(
                        width: 520,
                        child: SingleChildScrollView(
                          child: SelectableText(m.thinkingText, contextMenuBuilder: ChineseTextMenu.builder(),
                              style: const TextStyle(fontSize: 11.5, height: 1.5)),
                        ),
                      ),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('关闭')),
                      ],
                    ),
                  ),
                  icon: const Icon(Icons.psychology_outlined, size: 13),
                  label: Text('查看思考内容（${m.thinkingChars} 字）',
                      style: const TextStyle(fontSize: 10.5)),
                ),
              ),
            if (m.errorDetail.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('错误详情（技术原文）', style: TextStyle(fontSize: 14)),
                      content: SizedBox(
                        width: 520,
                        child: SingleChildScrollView(
                          child: SelectableText(m.errorDetail,
                              contextMenuBuilder: ChineseTextMenu.builder(),
                              style: const TextStyle(fontSize: 11, height: 1.5)),
                        ),
                      ),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('关闭')),
                      ],
                    ),
                  ),
                  icon: const Icon(Icons.info_outline, size: 13),
                  label: const Text('查看详情', style: TextStyle(fontSize: 10.5)),
                ),
              ),
            if (m.partialChars > 0 && m.partialText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('已生成 ${m.partialChars} 字（未应用任何修改，内容已保留）',
                    style: TextStyle(fontSize: 10.5,
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
            if (m.retryText.isNotEmpty || m.continueText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OverflowBar(spacing: 8, children: [
                  if (m.retryText.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => _send(preset: m.retryText),
                      icon: const Icon(Icons.refresh, size: 13),
                      label: const Text('重试这条指令', style: TextStyle(fontSize: 11)),
                    ),
                  if (_longTextScope &&
                      m.partialText.isNotEmpty &&
                      m.retryText.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => _commitRetainedText(m),
                      icon: const Icon(Icons.save_outlined, size: 13),
                      label: Text(
                          '把留存的正文写入${kWbKindNames[widget.scope] ?? widget.scope}',
                          style: const TextStyle(fontSize: 11)),
                    ),
                  if (m.partialText.isNotEmpty && m.continueText.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => _continueFrom(m.continueText, m.partialText),
                      icon: const Icon(Icons.play_arrow, size: 13),
                      label: const Text('接着上次继续', style: TextStyle(fontSize: 11)),
                    ),
                  if (m.syncPlan != null && m.syncPlan!.hasItems)
                    OutlinedButton.icon(
                      onPressed: () => _showSyncDialog(
                          m.syncPlan!, _session?.id ?? ''),
                      icon: const Icon(Icons.account_tree_outlined, size: 13),
                      label: Text(
                          '${m.syncPlan!.items.length} 项新设定 → 确认同步',
                          style: const TextStyle(fontSize: 11)),
                    ),
                  if (widget.scope == 'chapter' &&
                      widget.onGoChapter != null &&
                      m.retryText.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => widget.onGoChapter!(m.retryText),
                      icon: const Icon(Icons.auto_awesome, size: 13),
                      label: const Text('转到分步生成写正文',
                          style: TextStyle(fontSize: 11)),
                    ),
                ]),
              ),
            if (m.changes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('已修改 ${m.changes.length} 处：',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.primary)),
              for (final c in m.changes) _changeCard(theme, c, m),
            ],
          ],
        ),
      ),
    );
  }

  Widget _changeCard(ThemeData theme, ChangeSet c, _PanelMsg m) {
    final reverted = m.reverted.contains(c.id);
    return Card(
      margin: const EdgeInsets.only(top: 6),
      child: ExpansionTile(
        title: Text(c.summary, style: const TextStyle(fontSize: 11.5)),
        subtitle: Text('修改前后对比', style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SelectableText(diffOf(c), contextMenuBuilder: ChineseTextMenu.builder(),
                style: const TextStyle(fontSize: 11, height: 1.5)),
          ),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: reverted ? null : () => _revert(c, m),
                icon: const Icon(Icons.undo, size: 14),
                label: Text(reverted ? '已回退' : '回退这一处',
                    style: const TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PanelMsg {
  final String role;
  String text;
  bool live;
  String liveText = '';
  String metricsText = '';
  String retryText = '';
  String errorDetail = ''; // 报错技术原文，点「查看详情」才展开
  String partialText = ''; // 中断时已生成但未应用的内容
  int partialChars = 0;
  String continueText = ''; // 「接着上次继续」要重发的指令
  final List<ChangeSet> changes;
  final Set<String> reverted = <String>{};
  String historyHint = '';
  String thinkingText = '';
  int thinkingChars = 0;
  SyncPlan? syncPlan; // 大纲联动确认清单（取消后可在气泡里重新打开）
  _PanelMsg(this.role, this.text,
      {List<ChangeSet>? changes, this.live = false})
      : changes = changes ?? <ChangeSet>[];
}

/// 想法速成：只给一个想法，剩下全部交给 AI（作品名/简介/大纲/角色卡/世界观/事件等），
/// 创建完成后随时可自定义修改。
Future<WbWork?> quickCreateFromIdea(
  WorkbenchStore store,
  String idea, {
  CancelToken? token,
  void Function(String)? onProgress,
}) async {
  final prompt = StringBuffer()
    ..writeln('你是这款 AI 写作辅助软件的作品初始化助手。使用者只会给一个想法，请你全自动设定整部作品的初始资料。')
    ..writeln('只输出一个 JSON 对象，格式：{"reply":"一句话说明","ops":[...]}，不要输出其它文字。')
    ..writeln('ops 可用：')
    ..writeln('- {"op":"set_work","data":{"作品名":"...","作家名":"...","简介":"...","预计全本字数":"...","大纲预计字数":"..."}}')
    ..writeln('- {"op":"set","kind":"outline","id":"outline_main","data":{"大纲正文":"完整大纲","预计字数":"..."}}')
    ..writeln('- {"op":"add","kind":"chapter","data":{"章节名":"...","正文":"...","字数":"...","状态":"..."}}')
    ..writeln('- {"op":"add","kind":"character","data":{"姓名":"...","身份":"主角/配角/路人","设定":"...","目前状态":"...","拥有能力/功法":"...","实力":"...","是否出场":"...","是否存活":"..."}}')
    ..writeln('- {"op":"add","kind":"world","data":{"设定名称":"...","类别":"...","内容":"..."}}')
    ..writeln('- {"op":"add","kind":"event","data":{"事件名称":"...","时间":"...","地点":"...","内容":"...","影响":"..."}}')
    ..writeln('请自行决定合适的预计全本字数、大纲预计字数、章节数量、角色卡数量、世界观条目与事件数量，尽量生成一整套可直接开工的资料。字段可自由增加。')
    ..writeln('【使用者的想法】$idea')
    ..writeln('')
    ..writeln('注意：作品名要有辨识度；大纲要有起承转合；人物卡覆盖主角与主要配角；世界观与事件要与大纲自洽。');

  StreamMetrics? genMetrics;
  String genResult = 'ok';
  String? genError;
  ProviderConfig? genCfg;
  WbWork? created;
  var logged = false;

  Future<void> logGen() async {
    if (logged || genMetrics == null) return;
    logged = true;
    await UsageLedger.log(
      store: created == null ? null : store,
      work: created,
      scope: 'quick_create',
      config: genCfg,
      metrics: genMetrics!,
      prompt: prompt.toString(),
      result: genResult,
      error: genError,
    );
  }

  try {
    final raw = await WbAiService.complete(
      prompt.toString(),
      token: token,
      onChunk: onProgress,
      onStage: onProgress,
      includeUsage: await store.includeUsage(),
      onMetrics: (m, result, error, cfg) async {
        genMetrics = m;
        genResult = result;
        genError = error;
        genCfg = cfg;
      },
    );
    if (token?.isCancelled == true || raw.trim().isEmpty) return null;
    final WbPatch patch;
    try {
      patch = WbPatch.fromText(raw);
    } catch (_) {
      return null; // 没解析出结构化 ops：不落盘半成品，由界面提示重试
    }
    if (patch.ops.isEmpty) return null;
    Map<String, dynamic> d = <String, dynamic>{};
    for (final o in patch.ops) {
      if (o.op == 'set_work') {
        d = o.data;
        break;
      }
    }
    final w = await store.createWork(
      title: (d['作品名'] ?? '未命名作品').toString(),
      author: (d['作家名'] ?? '').toString(),
      intro: (d['简介'] ?? '').toString(),
      targetWords: (d['预计全本字数'] ?? '').toString(),
      outlineTargetWords: (d['大纲预计字数'] ?? '').toString(),
    );
    created = w;
    await applyWbPatch(store, w, patch);
    await logGen();
    return w;
  } finally {
    // 取消 / 解析失败 / 网络异常：即使没创建作品，也把这次调用记进全局账本
    await logGen();
  }
}
