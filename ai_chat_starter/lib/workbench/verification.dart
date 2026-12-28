import 'dart:convert';
import 'package:dio/dio.dart';
import 'ai_patch.dart';
import 'ai_panel.dart';
import 'entities.dart';
import 'usage_ledger.dart';
import 'workbench_store.dart';
import 'longform.dart';

enum VerifyScope { recentChanges, wholeBook }

class VerifyConflict {
  final String level; // high / medium / low
  final String description;
  final String where;
  final String suggestion; // 改角色卡 / 改大纲 / 其它
  final List<WbOp> fixOps;
  bool resolved = false;

  VerifyConflict({
    required this.level,
    required this.description,
    required this.where,
    required this.suggestion,
    List<WbOp>? fixOps,
  }) : fixOps = fixOps ?? <WbOp>[];

  factory VerifyConflict.fromJson(Map<String, dynamic> j) => VerifyConflict(
        level: (j['level'] ?? 'medium').toString(),
        description: (j['description'] ?? '').toString(),
        where: (j['where'] ?? '').toString(),
        suggestion: (j['suggestion'] ?? '').toString(),
        fixOps: (j['ops'] is List)
            ? (j['ops'] as List)
                .whereType<Map>()
                .map((e) => WbOp.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <WbOp>[],
      );
}

/// 核验结果：冲突列表 + 本次核验覆盖的变更 id。
class VerifyReport {
  final VerifyScope scope;
  final List<VerifyConflict> conflicts;
  final List<String> checkedChangeIds;
  final int chunks;
  final bool cancelled; // 中途取消：不标记已核验、不改动任何内容
  final DateTime at;
  VerifyReport({
    required this.scope,
    required this.conflicts,
    required this.checkedChangeIds,
    required this.chunks,
    this.cancelled = false,
    DateTime? at,
  }) : at = at ?? DateTime.now();
}

/// 把整本作品拆成带来源标签的文本块，供 AI 真正通读。
List<String> buildBookChunks(WbWork w,
    {int chunkSize = 6000, Map<String, String> bodies = const <String, String>{}}) {
  final sections = <String>[];
  void push(String label, String text) {
    if (text.trim().isEmpty) return;
    sections.add('【$label】\n$text');
  }

  push('作品信息',
      '作品名：${w.title}\n作家名：${w.author}\n简介：${w.intro}\n预计全本字数：${w.targetWords}\n大纲预计字数：${w.outlineTargetWords}');
  final o = w.singleton('outline');
  push('大纲', jsonEncode(o.data));
  for (final e in w.ofKind('chapter')) {
    push('章节·${e.title}（id=${e.id}）',
        '${jsonEncode(e.data)}\n正文：${bodies[e.id] ?? (e.data['正文'] ?? '').toString()}');
  }
  for (final e in w.ofKind('character')) {
    push('人物卡·${e.title}（id=${e.id}）', jsonEncode(e.data));
  }
  for (final e in w.ofKind('world')) {
    push('世界观·${e.title}（id=${e.id}）', jsonEncode(e.data));
  }
  for (final e in w.ofKind('event')) {
    push('事件·${e.title}（id=${e.id}）', jsonEncode(e.data));
  }

  final chunks = <String>[];
  final buf = StringBuffer();
  for (final s in sections) {
    if (buf.length + s.length > chunkSize && buf.isNotEmpty) {
      chunks.add(buf.toString());
      buf.clear();
    }
    // 单条超长（如长章节正文）再按长度切，保证不丢内容
    if (s.length > chunkSize) {
      for (var i = 0; i < s.length; i += chunkSize) {
        final part = s.substring(i, i + chunkSize > s.length ? s.length : i + chunkSize);
        chunks.add(part);
      }
    } else {
      buf.writeln(s);
    }
  }
  if (buf.isNotEmpty) chunks.add(buf.toString());
  return chunks;
}

/// 本地规则预筛：不替代 AI 通读，只负责抽索引、标出明显可疑处、估算调用量。
class LocalPrecheck {
  final List<String> characterStates = [];
  final List<String> suspicious = [];
  final int totalChars;
  final int chunks;

  LocalPrecheck(WbWork w, [Map<String, String> bodies = const <String, String>{}])
      : totalChars = buildBookChunks(w, bodies: bodies)
            .fold<int>(0, (n, s) => n + s.length),
        chunks = buildBookChunks(w, bodies: bodies).length {
    for (final e in w.ofKind('character')) {
      final state =
          '${e.title}｜身份=${e.field('身份')}｜出场=${e.field('是否出场')}｜存活=${e.field('是否存活')}｜状态=${e.field('目前状态')}';
      characterStates.add(state);
    }
    final aliveWords = ['未出场', '已出场', '存活', '死亡', '阵亡', '受伤', '失踪'];
    for (final s in characterStates) {
      if (!aliveWords.any((k) => s.contains(k))) {
        suspicious.add('人物卡状态未填写标准值，AI 核验时按语义判断：$s');
      }
    }
  }
}

const String _verifyPrompt = '''
你是这款 AI 写作辅助软件的「一致性核验员」。你会读到作品的一部分内容，任务是找出设定 / 人物状态 / 大纲 / 章节 / 事件之间的自相矛盾。
典型冲突：大纲里某人物还活着，角色卡却写成死亡；事件时间与章节顺序冲突；世界观规则与正文描写矛盾；人物能力/实力前后不一致。
只输出一个 JSON 对象，不要输出其它文字：
{"conflicts":[{"level":"high|medium|low","description":"冲突描述","where":"涉及的位置与实体id","suggestion":"改角色卡 / 改大纲 / 其它","ops":[...]}]}
ops 为可选的修复方案，格式与写作通道一致（{"op":"update","kind":"...","id":"...","data":{...}}）。
若没有发现冲突，返回 {"conflicts":[]}。宁可少报也不要编造不存在的冲突。
【作品内容片段】
''';

/// AI 核验：按范围组织上下文，分块真正通读，带进度与可取消。
Future<VerifyReport> runVerification(
  WbWork w,
  VerifyScope scope, {
  WorkbenchStore? store,
  CancelToken? token,
  void Function(int done, int total)? onProgress,
}) async {
  final pending = w.changes.where((c) => !c.verified).toList();
  final checkedIds = pending.map((c) => c.id).toList();
  final chunks = <String>[];

  if (scope == VerifyScope.recentChanges) {
    final buf = StringBuffer()
      ..writeln('【本次待核验的修改（修改前 → 修改后）】');
    for (final c in pending) {
      buf.writeln('变更 ${c.id}｜${c.summary}｜作用域=${kWbKindNames[c.scope] ?? c.scope}');
      buf.writeln('修改前：${jsonEncode(c.before?['data'] ?? {})}');
      buf.writeln('修改后：${jsonEncode(c.after['data'] ?? {})}');
      buf.writeln('逐字段差异：\n${diffOf(c)}');
    }
    buf.writeln('【全书设定索引，用于判断上述修改是否冲突】');
    for (final e in w.ofKind('character')) {
      buf.writeln('人物卡 ${e.title}（id=${e.id}）：${jsonEncode(e.data)}');
    }
    buf.writeln('大纲：${jsonEncode(w.singleton('outline').data)}');
    for (final e in w.ofKind('event')) {
      buf.writeln('事件 ${e.title}（id=${e.id}）：${jsonEncode(e.data)}');
    }
    chunks.add(buf.toString());
  } else {
    // 先取独立正文文件，再分块；整本仍真读，不漏块。
    final bodies = store == null
        ? <String, String>{}
        : await store.bodyMap(w);
    chunks.addAll(buildBookChunks(w, bodies: bodies));
    // 复用上下文编排器的本地索引：先按「本地预检可疑点」把最可能出问题的块排到前面，
    // 让 AI 带着嫌疑点去读，而不是机械顺序通读。
    final pre = LocalPrecheck(w, bodies);
    final idx = LocalIndex.rebuild(w, bodies: bodies);
    final focus = pre.suspicious.join(' ');
    final hits = idx.search(focus, limit: 30);
    final hot = <String>{};
    for (final h in hits) {
      hot.add(h.doc.title);
    }
    final sorted = List<String>.from(chunks);
    sorted.sort((a, b) {
      int score(String x) => hot.where((t) => t.isNotEmpty && x.contains(t)).length;
      return score(b).compareTo(score(a));
    });
    chunks
      ..clear()
      ..addAll(sorted);
    if (pre.suspicious.isNotEmpty) {
      chunks.insert(0, '【本地规则预检发现的可疑点（优先核对）】\n'
          '${pre.suspicious.join('\n')}\n\n'
          '【本地索引命中文档】${hot.take(20).join('、')}');
    }
  }

  final conflicts = <VerifyConflict>[];
  var cancelled = false;
  final wantUsage = (await store?.includeUsage()) ?? false;
  for (var i = 0; i < chunks.length; i++) {
    if (token?.isCancelled == true) {
      cancelled = true;
      break;
    }
    final chunkPrompt = '$_verifyPrompt\n${chunks[i]}';
    final raw = await WbAiService.complete(
      chunkPrompt,
      token: token,
      includeUsage: wantUsage,
      onMetrics: (m, result, error, cfg) => UsageLedger.log(
        store: store,
        work: w,
        scope: 'verify',
        config: cfg,
        metrics: m,
        prompt: chunkPrompt,
        result: result,
        error: error,
      ),
    );
    if (token?.isCancelled == true) {
      cancelled = true;
      break;
    }
    try {
      final text = raw.trim();
      final a = text.indexOf('{');
      final b = text.lastIndexOf('}');
      if (a < 0 || b <= a) continue;
      final j = jsonDecode(text.substring(a, b + 1)) as Map<String, dynamic>;
      final list = j['conflicts'];
      if (list is List) {
        for (final item in list) {
          if (item is Map) {
            conflicts.add(VerifyConflict.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }
    } catch (_) {
      // 单块解析失败不影响其它块
    }
    onProgress?.call(i + 1, chunks.length);
  }

  return VerifyReport(
    scope: scope,
    conflicts: conflicts,
    checkedChangeIds: checkedIds,
    chunks: chunks.length,
    cancelled: cancelled,
  );
}
