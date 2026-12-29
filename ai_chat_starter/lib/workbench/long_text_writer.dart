import 'package:dio/dio.dart';
import '../llm_client.dart';
import 'entities.dart';
import 'context_pack.dart';
import 'library_store.dart';
import 'longform_models.dart';
import 'workbench_store.dart';

/// 长文本纯文本通道。
///
/// 结构化 ops 通道适合「改几条设定」，不适合产出几千字正文/大纲：
/// 模型必须把整段中文塞进 JSON 字符串里，转义、引号、输出上限任何一处出问题都会
/// 整次失败（9B 模型写不出 5000 字大纲，根因就在这里，不是模型能力不够）。
///
/// 这里改成：分块生成纯文本 → 累计达标 → 一次性走统一写入管线落盘，
/// 带 ChangeSet 前后对比与回退。全程可取消、可看进度。
/// 直接用 LlmClient 的流式接口，避免与 ai_panel 形成循环 import。
class LongTextResult {
  final String text;
  /// 本次实际生效的目标字数（超过单次上限时会被截断）。
  final int target;
  /// 使用者指令里写的目标，用于明确提示「请分批」。
  final int requestedTarget;
  final bool reached;
  final ChangeSet? change;
  final String log;
  const LongTextResult(this.text, this.target, this.requestedTarget, this.reached,
      this.change, this.log);

  bool get capped => requestedTarget > target;
}

class LongTextWriter {
  /// 分块参数：每轮 1800～3000 字，最多 12 轮，单次上限 3.6 万字。
  /// 按目标动态分摊每轮字数，避免「目标 20000 字却只写 10800 字还标未达标」。
  static const int _minPerRound = 1800;
  static const int _capPerRound = 3000;
  static const int _maxRounds = 12;
  static const int maxTotal = _capPerRound * _maxRounds;

  static int targetOf(String instruction, {int fallback = 1500}) {
    // 支持「5000 字」「5 万字」「1.5 万字」「3 万 5 千字」。
    // 一条指令里有多个字数（如「把前50万字的大纲细化到5000字」）时取最后一个：
    // 目标字数通常写在「细化到 / 扩写到」后面，前面的「50万字」是在描述现有篇幅。
    // 「万」单位还要求前面带 到/至/成/写/扩/细/续/达/为 语境，避免误把篇幅当目标。
    final re = RegExp(r'(\d+(?:\.\d+)?)\s*(?:(万)\s*(\d)?\s*(千)?)?\s*字');
    final ms = re.allMatches(instruction).toList();
    for (final m in ms.reversed) {
      final base = double.tryParse(m.group(1) ?? '') ?? 0;
      final hasWan = m.group(2) != null;
      final n = hasWan
          ? (base * 10000).round() + (int.tryParse(m.group(3) ?? '') ?? 0) * 1000
          : base.round();
      if (hasWan) {
        final start = m.start;
        final before = instruction.substring(start > 3 ? start - 3 : 0, start);
        if (!RegExp(r'(到|至|成|写|扩|细|续|达|为)').hasMatch(before)) continue;
      }
      if (n >= 10) return n;
    }
    return fallback;
  }

  static String buildPrompt({
    required WbWork work,
    required String scope,
    required String instruction,
    required String currentText,
    required int perRound,
    required int round,
    required String already,
    required String style,
    String? outlineId,
    List<LibraryHit> libraryHits = const [],
    int contextBudgetChars = 4000,
  }) {
    final c = WorkConstraints.from(work.constraints);
    final b = StringBuffer()
      ..writeln('你是这款 AI 写作辅助软件内的长文本写作助手。本次要写的是'
          '「${kWbKindNames[scope] ?? scope}」的正文内容。')
      ..writeln('【只输出内容本身】纯文本，不要 JSON、不要 Markdown 代码块、'
          '不要标题包裹、不要解释、不要写「以下是…」之类的话。')
      ..writeln('')
      ..writeln('════ 作品 ════')
      ..writeln('《${work.title}》｜作者：${work.author.isEmpty ? '未填' : work.author}'
          '｜简介：${work.intro.isEmpty ? '未填' : work.intro}')
      ..writeln('')
      ..writeln('════ 整本作品文风 / 硬约束 ════')
      ..write(c.toPromptText());
    if (style.trim().isNotEmpty) b.writeln('整本文风补充：${style.trim()}');
    // M5：大纲长文本此前完全不带人物卡/世界观/事件/术语/伏笔，是「护道者消失、
    // 灵石数量前后不一」的直接原因。统一由 ContextPackBuilder 按预算注入。
    final outId = outlineId ?? work.currentOutlineId;
    // queryHint 带已有内容：大纲扩写指令常是「扩写到 5000 字」这类不含人名的
    // 通用话，只用指令去检索会 0 命中人物卡 / 世界观，等于没注入设定。
    final hint = currentText.trim();
    final pack = ContextPackBuilder.build(
      ContextRequest(
        work: work,
        scope: scope,
        instruction: instruction,
        queryHint: hint.length > 4000 ? hint.substring(0, 4000) : hint,
        outlineId: outId,
        includeLibrary: work.libraryEnabled && libraryHits.isNotEmpty,
        inputBudgetTokens: (contextBudgetChars / 1.6).round(),
      ),
      libraryHits: libraryHits,
      maxSettings: 12,
      maxForeshadows: 8,
    );
    final injected = <String>[];
    var used = 0;
    for (final sec in pack.sections) {
      if (!sec.enabled) continue;
      if (sec.kind == 'outline' && sec.title.contains('已有内容')) continue;
      final piece = '──── ${sec.title} [${tierName(sec.tier)}] ────\n${sec.text}';
      if (used + piece.length > contextBudgetChars) {
        sec.enabled = false;
        continue;
      }
      injected.add(piece);
      used += piece.length;
    }
    if (injected.isNotEmpty) {
      b
        ..writeln('')
        ..writeln('════ 本作品相关设定（与已有内容、大纲、人物卡保持一致） ════');
      if (work.libraryEnabled && libraryHits.isNotEmpty) {
        b.writeln(kLibraryPromptRule);
      }
      b
        ..writeln(injected.join('\n\n'))
        ..writeln('')
        ..writeln('引用大纲：《${pack.outlineName}》；事实优先级：'
            '状态卡 > 大纲节点 > 设定/人物卡 > 引用资料 > 前情片段。');
    }
    b
      ..writeln('')
      ..writeln('════ 使用者指令 ════')
      ..writeln(instruction)
      ..writeln('');
    if (currentText.trim().isNotEmpty) {
      final src = currentText.trim();
      b.writeln('════ 现有内容（可在此基础上细化 / 扩写，保持已有设定与剧情不冲突） ════');
      // 现有几十万字时不能全塞，给开头 + 结尾
      if (src.length > 6000) {
        b.writeln(src.substring(0, 3000));
        b.writeln('\n……（中间省略，以下为结尾）……\n');
        b.writeln(src.substring(src.length - 3000));
      } else {
        b.writeln(src);
      }
      b.writeln('');
    }
    if (round == 1) {
      b.writeln('════ 本次任务 ════');
      b.writeln('请写约 $perRound 字的内容。按上面的文风与硬约束自然展开，'
          '不要靠重复、灌水、拖长对话凑字数。');
    } else {
      final tail = already.length > 1500 ? already.substring(already.length - 1500) : already;
      b.writeln('════ 本次任务（续写第 $round 轮） ════');
      b.writeln('前面已经写了：\n$tail\n\n'
          '请从上面的结尾接着往下写约 $perRound 字，'
          '不要重复已写内容、不要写小结、不要重新开始，只输出续写的内容。');
    }
    return b.toString();
  }

  static Future<LongTextResult> run({
    required WorkbenchStore store,
    required WbWork work,
    required String scope,
    required String instruction,
    required String currentText,
    required int target,
    required GenerationSettings settings,
    required ProviderConfig config,
    required CancelToken token,
    required String style,
    String? outlineId,
    List<LibraryHit> libraryHits = const [],
    /// 外层传入同一个 StreamMetrics：usage / 输出字数 / 首字时间统一记账。
    required StreamMetrics metrics,
    /// 中断后接着上次继续时，已生成的内容从这里带进来，不重头生成。
    String initialText = '',
    required void Function(String stage) onStage,
    required void Function(int words, int charCount, String tail) onProgress,
    /// 模型只输出思考、还没写正文时回调（累计思考字符数），避免界面长时间空白。
    void Function(int thinkingChars)? onThinking,
    required Future<ChangeSet?> Function(String text) commit,
  }) async {
    final requested = target;
    final effective = target > maxTotal ? maxTotal : target;
    final int per = (effective <= _minPerRound
        ? effective
        : ((effective / _maxRounds).ceil()).clamp(_minPerRound, _capPerRound))
        .toInt();
    // 轮数按「还差多少字」算，并多给 25% 余量：模型每轮常比要求略短，
    // 刚好 3 轮只写 4000 字就会「未达标但已写入」；多备一轮，达标即提前停。
    final alreadyWords = WordCount.words(initialText);
    final remaining = effective - alreadyWords > 0 ? effective - alreadyWords : 0;
    final planned = remaining <= 0 ? 1 : (remaining / per).ceil();
    final int rounds = ((planned * 5 + 3) ~/ 4).clamp(1, _maxRounds).toInt();
    final minOk = (effective * 0.9).ceil();
    if (work.libraryEnabled && libraryHits.isNotEmpty) {
      onStage('已带入 ${libraryHits.length} 段引用资料与相关设定');
    }
    final window = work.contextWindowTokens > 0 ? work.contextWindowTokens : 32000;
    final buf = StringBuffer()..write(initialText.trim());
    final log = <String>[];
    if (effective != requested) {
      final msg = '单次最多约 ${maxTotal ~/ 10000}.${(maxTotal % 10000) ~/ 1000} 万字，'
          '本次按 $effective 字生成；更多请分批发指令';
      log.add(msg);
      onStage('⚠️ 目标 $requested 字超过单次上限：$msg');
    }
    onStage('分块计划：共 $rounds 轮 · 每轮约 $per 字 · 目标 $effective 字（下限 $minOk 字）');
    if (initialText.trim().isNotEmpty) {
      log.add('沿用上次已生成 ${WordCount.words(initialText)} 字');
      onStage('已接回上次生成的 ${WordCount.words(initialText)} 字，继续往下写');
    }

    for (var round = 1; round <= rounds; round++) {
      if (token.isCancelled) throw '已停止';
      onStage('第 $round / $rounds 轮 · 目标 $effective 字（下限 $minOk 字）· 每轮约 $per 字');
      var maxTokens = (per * 1.6).ceil() + 800;
      final cap = (window * 0.4).ceil();
      if (maxTokens > cap) maxTokens = cap;

      final prompt = buildPrompt(
        work: work,
        scope: scope,
        instruction: instruction,
        currentText: currentText,
        perRound: per,
        round: initialText.trim().isEmpty ? round : round + 1,
        already: buf.toString(),
        style: style,
        outlineId: outlineId,
        libraryHits: libraryHits,
      );

      Future<({String text, int thinkingChars})> streamOnce(
          GenerationSettings s2) async {
        final partBuf = StringBuffer();
        var thinking = 0;
        var stageSent = false;
        await for (final e in LlmClient().chatStreamWithMeta(
          config: config,
          messages: [
            {'role': 'user', 'content': prompt}
          ],
          cancelToken: token,
          settings: GenerationSettings(
            temperature: s2.temperature,
            topP: s2.topP,
            maxTokens: maxTokens,
            presencePenalty: s2.presencePenalty,
            frequencyPenalty: s2.frequencyPenalty,
            seed: s2.seed,
            disableThinking: s2.disableThinking,
            includeUsage: s2.includeUsage,
          ),
          includeUsage: s2.includeUsage,
          disableThinking: s2.disableThinking,
        )) {
          if (token.isCancelled) throw '已停止';
          if (e.usage != null) metrics.applyUsage(e.usage!);
          if (e.connected && !stageSent) {
            stageSent = true;
            onStage('第 $round / $rounds 轮 · 已连接服务端，等待输出…');
          }
          if (e.reasoning.isNotEmpty) {
            thinking += e.reasoning.length;
            onThinking?.call(thinking);
          }
          if (e.content.isNotEmpty) {
            partBuf.write(e.content);
            final soFar = '${buf.toString()}${buf.isEmpty ? '' : '\n\n'}$partBuf';
            onProgress(WordCount.words(soFar), soFar.length,
                soFar.length > 240 ? soFar.substring(soFar.length - 240) : soFar);
          }
          if (e.done) break;
        }
        return (text: partBuf.toString(), thinkingChars: thinking);
      }

      var res = await streamOnce(settings);
      var part = res.text.trim();
      // 思考模型（如 qwen3.5-9b）常把 max_tokens 全花在思考上，正文 0 字。
      // 若当前没勾「关闭思考」，自动用 reasoning_effort:'none' 重试本轮一次。
      if (part.isEmpty &&
          res.thinkingChars > 0 &&
          !settings.disableThinking &&
          !token.isCancelled) {
        log.add('第 $round 轮模型只输出思考（${res.thinkingChars} 字）没有正文，已自动关闭思考重试');
        onStage('第 $round / $rounds 轮 · 只输出了思考，自动关闭思考重试…');
        res = await streamOnce(settings.copyWith(disableThinking: true));
        part = res.text.trim();
      }
      if (token.isCancelled) throw '已停止';
      if (part.isEmpty) {
        if (res.thinkingChars > 0) {
          throw LlmException(
              '模型把输出额度都用在了思考上（只输出思考、没有写正文）。'
              '请在 LM Studio 里关闭该模型的思考开关，或勾选生成设置里的「尝试关闭模型思考」后重试');
        }
        log.add('第 $round 轮没有返回内容');
        break;
      }
      if (buf.isNotEmpty) buf.write('\n\n');
      buf.write(part);
      final text = buf.toString();
      final words = WordCount.words(text);
      onStage('已完成 $round / $rounds 轮 · 累计 $words / $effective 字');
      log.add('第 $round 轮：$words 字');
      if (words >= minOk) break;
    }

    final text = buf.toString().trim();
    final words = WordCount.words(text);
    final reached = words >= minOk;
    // 取消严格不落盘
    if (token.isCancelled) throw '已停止';
    if (text.isEmpty) {
      throw LlmException(
          '模型没有返回任何正文内容（可能服务端空响应），本次未写入；请重试或换一个模型');
    }
    final change = await commit(text);
    return LongTextResult(text, effective, requested, reached, change, log.join('；'));
  }
}
