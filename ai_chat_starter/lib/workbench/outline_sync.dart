import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../llm_client.dart';
import 'entities.dart';
import 'usage_ledger.dart';
import 'workbench_store.dart';

/// 大纲 ↔ 设定板块联动。
///
/// 分工（方案 §3）：软件做 diff / 切批 / 名册命中 / 证据校验 / 去重 / 落盘 / 批量回退；
/// 模型只做「从一段中文里认出新设定」这一件语义活（每批 ≤6000 字、温度 0.2、关思考）；
/// 人只对「是否写入、非空字段是否采用大纲」拍板。
///
/// 单向：只写 character / world / event / glossary / foreshadow，绝不回头改大纲，天然无循环。
/// 只增改、不自动删；联动失败不影响已写入的大纲；所有写入带同一 batchId，可整批撤销。

enum SyncItemType { create, update, conflict }

/// 确认框里的一项。payload 是已经映射成软件标准键的字段数据。
class SyncItem {
  final String id;
  final SyncItemType type;
  final String kind; // character / world / event / glossary / foreshadow
  final String group; // 中文分组名
  final String title;
  final String detail;
  final String evidence;
  final String confidence; // high / medium / low
  bool selected;

  /// create：完整 data（实体）或术语/伏笔字段；update/conflict：见下面三个字段。
  final Map<String, dynamic> payload;
  final String? entityId;
  final String? field;
  final String? value;
  final String? existingValue;

  SyncItem({
    required this.id,
    required this.type,
    required this.kind,
    required this.group,
    required this.title,
    required this.detail,
    required this.evidence,
    required this.confidence,
    required this.selected,
    this.payload = const {},
    this.entityId,
    this.field,
    this.value,
    this.existingValue,
  });

  bool get isLow => confidence == 'low';
}

/// 名册：现有角色 / 世界观 / 事件 / 术语 / 大纲节点标题。
class SyncRoster {
  final Map<String, String> names = {}; // 归一化名 -> 原始名
  final Map<String, String> kinds = {}; // 归一化名 -> 类型
  final List<String> aliases = [];
  final List<String> nodeTitles = [];
  final String? protagonistName;

  SyncRoster(this.protagonistName);

  bool has(String name) => names.containsKey(_norm(name));

  String display() {
    final a = names.values.toList();
    return [
      if (a.isNotEmpty) '已有名字：${a.take(120).join('、')}',
      if (aliases.isNotEmpty) '术语别名：${aliases.take(60).join('、')}',
      if (protagonistName != null) '主角姓名：$protagonistName',
    ].join('\n');
  }
}

String _norm(String s) => s
    .trim()
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll(RegExp(r'[「」『』“”"《》〈〉【】\[\]（）()]'), '')
    .replaceAllMapped(RegExp(r'[\uFF01-\uFF5E]'),
        (m) => String.fromCharCode(m.group(0)!.codeUnitAt(0) - 0xFEE0));

/// 一次联动的完整结果：确认框显示它，写入时由它生成 SyncBatch。
class SyncPlan {
  final String workId;
  final String sourceLabel;
  final String changedText; // 所有批次拼接，用于 evidence 校验展示
  final List<String> batches;
  final List<SyncItem> items;
  final DateTime at;
  final List<String> notes;

  SyncPlan({
    required this.workId,
    required this.sourceLabel,
    required this.changedText,
    required this.batches,
    required this.items,
    required this.notes,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  int get selectedCount => items.where((e) => e.selected).length;
  bool get hasItems => items.isNotEmpty;

  List<SyncItem> group(String g) => items.where((e) => e.group == g).toList();

  /// 把勾选结果转成批量写入目标状态。
  /// 每个实体每批最多一条 ChangeSet：更新类按 entityId 合并成最终 after。
  SyncBatch toBatch(WbWork w) {
    final batchId = 'sync_${DateTime.now().microsecondsSinceEpoch}';
    final entityAfter = <String, Map<String, dynamic>>{};
    final summaries = <String, String>{};
    final longform = WorkbenchStore.longformSnapshot(w);
    final glossary = (longform['glossary'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final foreshadows = (longform['foreshadows'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final glossTerms = glossary
        .map((e) => _norm((e['term'] ?? '').toString()))
        .toSet();
    final fsTitles = foreshadows
        .map((e) => _norm((e['title'] ?? '').toString()))
        .toSet();
    var seq = 0;
    var longformTouched = false;
    final longformParts = <String>[];

    void writeEntity(String kind, String eid, Map<String, dynamic> data,
        String summary) {
      final base = entityAfter[eid] ??
          (w.entities[eid]?.copy().toJson() ??
              <String, dynamic>{
                'id': eid,
                'kind': kind,
                'data': <String, dynamic>{},
                'order': w.ofKind(kind).length,
                'updatedAt': DateTime.now().toIso8601String(),
              });
      final next = Map<String, dynamic>.from(base);
      final merged = Map<String, dynamic>.from(next['data'] as Map? ?? {});
      merged.addAll(data);
      next['data'] = merged;
      entityAfter[eid] = next;
      summaries[eid] = summary;
    }

    for (final it in items.where((e) => e.selected)) {
      seq++;
      if (it.type == SyncItemType.create) {
        switch (it.kind) {
          case 'character':
          case 'world':
          case 'event':
            final eid = '${it.kind}_${batchId}_$seq';
            writeEntity(it.kind, eid,
                Map<String, dynamic>.from(it.payload)..['来源'] = 'AI 大纲联动',
                '大纲联动：新增${kWbKindNames[it.kind] ?? it.kind}「${it.title}」');
            break;
          case 'glossary':
            final t = _norm((it.payload['term'] ?? '').toString());
            if (t.isEmpty || glossTerms.contains(t)) break;
            glossTerms.add(t);
            glossary.add({
              'id': 'gl_${batchId}_$seq',
              ...it.payload,
            });
            longformTouched = true;
            longformParts.add('术语「${it.title}」');
            break;
          case 'foreshadow':
            final t = _norm((it.payload['title'] ?? '').toString());
            if (t.isEmpty || fsTitles.contains(t)) break;
            fsTitles.add(t);
            foreshadows.add({
              'id': 'fs_${batchId}_$seq',
              'status': '已埋',
              ...it.payload,
            });
            longformTouched = true;
            longformParts.add('伏笔「${it.title}」');
            break;
        }
      } else {
        // update / conflict 选中 = 采用大纲值
        final eid = it.entityId;
        final f = it.field;
        if (eid == null || f == null || w.entities[eid] == null) continue;
        writeEntity(w.entities[eid]!.kind, eid, {f: it.value ?? ''},
            '大纲联动：更新「${it.title}」·$f');
      }
    }

    if (longformTouched) {
      longform['glossary'] = glossary;
      longform['foreshadows'] = foreshadows;
    }
    return SyncBatch(
      batchId: batchId,
      entityAfter: entityAfter,
      summaries: summaries,
      longformAfter: longformTouched ? longform : null,
      longformSummary: longformParts.isEmpty
          ? ''
          : '大纲联动：新增 ${longformParts.join('、')}',
    );
  }
}

/// 解析模型返回的 JSON，三级降级：正常解析 → 截取首尾大括号 → 逐对象捞完整条目重组。
class SyncJson {
  static Map<String, dynamic> parse(String raw) {
    var text = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fence != null) text = fence.group(1)!.trim();
    try {
      final d = jsonDecode(text);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final d = jsonDecode(text.substring(start, end + 1));
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return _repair(text);
  }

  static Map<String, dynamic> _repair(String s) {
    final out = <String, List<Map<String, dynamic>>>{};
    for (final key in const [
      'characters', 'worlds', 'events', 'glossary', 'foreshadows',
      'updates', 'conflicts'
    ]) {
      final idx = s.indexOf('"$key"');
      if (idx < 0) continue;
      final arr = s.indexOf('[', idx);
      if (arr < 0) continue;
      final items = <Map<String, dynamic>>[];
      var i = arr + 1;
      while (i < s.length) {
        while (i < s.length && (s.codeUnitAt(i) <= 32 || s[i] == ',')) i++;
        if (i >= s.length || s[i] == ']') break;
        if (s[i] != '{') break;
        final close = _balancedEnd(s, i);
        if (close == null) break; // 最后一条残缺对象直接丢掉
        try {
          final d = jsonDecode(s.substring(i, close + 1));
          if (d is Map) items.add(Map<String, dynamic>.from(d));
        } catch (_) {
          break;
        }
        i = close + 1;
      }
      if (items.isNotEmpty) out[key] = items;
    }
    if (out.isEmpty) throw const FormatException('模型返回的格式不完整，无法修复');
    return out.map((k, v) => MapEntry(k, v));
  }

  static int? _balancedEnd(String s, int start) {
    var depth = 0, inStr = false, esc = false;
    for (var i = start; i < s.length; i++) {
      final c = s[i];
      if (inStr) {
        if (esc) { esc = false; continue; }
        if (c == '\\') { esc = true; continue; }
        if (c == '"') inStr = false;
        continue;
      }
      if (c == '"') inStr = true;
      else if (c == '{') depth++;
      else if (c == '}') { depth--; if (depth == 0) return i; }
    }
    return null;
  }
}

class OutlineSyncEngine {
  /// 全局联动轮次：所有入口（面板自动触发 / 手动保存 / 全量按钮 / 章节生成）共用，
  /// 新开一轮会取消上一轮，保证同一时刻最多一个联动在跑、一个确认框弹出。
  static int _epoch = 0;
  static CancelToken? _token;
  static int get epoch => _epoch;
  static CancelToken begin() {
    _epoch++;
    _token?.cancel();
    return _token = CancelToken();
  }
  static bool isCurrent(int epoch, CancelToken token) =>
      epoch == _epoch && !token.isCancelled;

  static const _kEnabled = 'wb_outline_sync_enabled';
  static const int batchChars = 6000;
  static const int maxBatches = 12;
  static const _generic = [
    '主角', '他', '她', '它', '长老', '掌门', '弟子', '师父', '师尊',
    '众人', '老者', '少女', '少年', '男子', '女子', '父亲', '母亲',
    '敌人', '朋友', '手下', '大家', '对方', '此人', '某人', '无人',
  ];

  static Future<bool> enabled() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kEnabled) ?? true;
  }

  static Future<void> setEnabled(bool v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kEnabled, v);
  }

  /// 段落级 LCS：保留公共段，其余 after 段落视为「新增 / 修改」。
  /// 规模过大时退回最长公共前缀/后缀。
  static List<String> splitParagraphs(String t) => t
      .split(RegExp(r'\n\s*\n|\n'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  static List<String> changedBlocks(String before, String after) {
    final a = splitParagraphs(before);
    final b = splitParagraphs(after);
    if (b.isEmpty) return [];
    if (a.length * b.length > 160000) {
      var pre = 0;
      while (pre < a.length && pre < b.length && a[pre] == b[pre]) pre++;
      var suf = 0;
      while (suf < a.length - pre &&
          suf < b.length - pre &&
          a[a.length - 1 - suf] == b[b.length - 1 - suf]) suf++;
      return b.sublist(pre, b.length - suf);
    }
    // LCS DP（段落数一般几百，160000 上限内可接受）
    final dp = List.generate(a.length + 1,
        (_) => List<int>.filled(b.length + 1, 0, growable: false));
    for (var i = a.length - 1; i >= 0; i--) {
      for (var j = b.length - 1; j >= 0; j--) {
        dp[i][j] = a[i] == b[j]
            ? dp[i + 1][j + 1] + 1
            : (dp[i + 1][j] > dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
      }
    }
    final out = <String>[];
    var i = 0, j = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) {
        i++; j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        out.add(b[j]); // after 里的新增/改动段
        j++;
      }
    }
    while (j < b.length) { out.add(b[j]); j++; }
    return out;
  }

  /// 无论 diff 结果都按 6000 字切批、串行抽取；绝不用「全文截断」丢掉后半段。
  static List<String> splitBatches(Iterable<String> blocks) {
    final out = <String>[];
    final cur = StringBuffer();
    for (final p in blocks) {
      if (cur.length + p.length > batchChars && cur.isNotEmpty) {
        out.add(cur.toString());
        cur.clear();
      }
      if (p.length > batchChars) {
        // 单段超长：按句号/换行切
        for (final part in p.split(RegExp(r'[。！？\n]'))) {
          if (cur.length + part.length > batchChars && cur.isNotEmpty) {
            out.add(cur.toString());
            cur.clear();
          }
          cur.writeln(part);
        }
      } else {
        cur.writeln(p);
      }
      if (out.length >= maxBatches) break;
    }
    if (cur.isNotEmpty && out.length < maxBatches) out.add(cur.toString());
    return out;
  }

  static SyncRoster rosterOf(WbWork w) {
    String? protagonist;
    final r = SyncRoster(null);
    for (final e in w.entities.values) {
      final name = e.title;
      if (name.isEmpty) continue;
      r.names[_norm(name)] = name;
      r.kinds[_norm(name)] = e.kind;
      if (e.kind == 'character' &&
          (e.data['身份'] ?? '').toString().contains('主角')) {
        protagonist = name;
      }
    }
    for (final g in w.glossary) {
      r.names[_norm(g.term)] = g.term;
      r.kinds[_norm(g.term)] = 'glossary';
      r.aliases.addAll(g.aliases);
    }
    for (final n in w.outlineNodes) {
      r.nodeTitles.add(n.title);
    }
    return SyncRoster(protagonist)
      ..names.addAll(r.names)
      ..kinds.addAll(r.kinds)
      ..aliases.addAll(r.aliases)
      ..nodeTitles.addAll(r.nodeTitles);
  }

  /// 候选新专名：只作 prompt 提示，绝不作为直接建卡依据。
  static List<String> candidateNames(String text, SyncRoster roster) {
    final found = <String>{};
    for (final m in RegExp(r'[「“"《【]([^」”"》】]{2,8})[」”"》】]').allMatches(text)) {
      found.add(m.group(1)!);
    }
    for (final m in RegExp(r'(?:名叫|叫作|唤作|号称|称为|叫做)\s*([\u3400-\u9fff]{2,6})')
        .allMatches(text)) {
      found.add(m.group(1)!);
    }
    for (final m in RegExp(r'([\u3400-\u9fff]{2,6})(?:宗|门|派|教|府|城|山|海|谷|阁|殿|丹|诀|功|咒|阵|塔|盟)')
        .allMatches(text)) {
      found.add(m.group(0)!);
    }
    return found
        .where((s) =>
            s.length >= 2 && s.length <= 8 &&
            !_generic.contains(s) &&
            !roster.has(s) &&
            !roster.aliases.any((a) => _norm(a) == _norm(s)))
        .take(30)
        .toList();
  }

  static String buildPrompt({
    required WbWork work,
    required String batch,
    required SyncRoster roster,
    required List<String> candidates,
    required int batchIndex,
    required int batchCount,
    required String sourceLabel,
  }) {
    final b = StringBuffer()
      ..writeln('你是 AI 写作辅助软件里的「设定抽取器」。下面是《${work.title}》'
          '$sourceLabel的一段文本（第 $batchIndex / $batchCount 批）。')
      ..writeln('任务：只汇报这段文本里**新出现的或发生变化的**设定，供软件生成人物卡 / '
          '世界观 / 事件 / 术语 / 伏笔。')
      ..writeln('')
      ..writeln('【输出】只输出一个 JSON 对象，不要寒暄、不要 Markdown 代码块：')
      ..writeln('{"characters":[{"name":"","identity":"","setting":"","status":"",'
          '"abilities":"","evidence":"","confidence":"high|medium|low"}],'
          '"worlds":[{"name":"","category":"","content":"","evidence":"","confidence":""}],'
          '"events":[{"name":"","time":"","place":"","content":"","impact":"","evidence":"","confidence":""}],'
          '"glossary":[{"term":"","category":"人名|地名|功法|等级|组织|其它",'
          '"meaning":"","aliases":[],"evidence":"","confidence":""}],'
          '"foreshadows":[{"title":"","plantedChapter":"","expectRange":"",'
          '"note":"","evidence":"","confidence":""}],'
          '"updates":[{"kind":"character","name":"","field":"","value":"","evidence":"","confidence":""}],'
          '"conflicts":[{"kind":"","name":"","field":"","existing":"","suggested":"","evidence":""}]}')
      ..writeln('没有的项给空数组。')
      ..writeln('')
      ..writeln('════ 硬约束 ════')
      ..writeln('1. 只汇报新增/变化：下面【名册】里已有的名字不要重复建新卡；'
          '已有角色出现新事实才放进 updates / conflicts。')
      ..writeln('2. 不编造：所有描述必须能对应 evidence 原句；evidence 必须在这段文本里'
          '逐字出现（20–60 字），不许改写、不许拼接。')
      ..writeln('3. 宁缺毋滥：「长老/掌门/弟子/主角/他/众人」等泛称与代词不是人名；'
          '只出现一次且无描述的名字不建卡（放 confidence:"low" 或不写）；'
          '正文里的「主角」与已有主角姓名是同一人时不要建两张卡。')
      ..writeln('${roster.protagonistName == null ? "" : "主角姓名是「${roster.protagonistName}」；不要把「主角」当成一个人名。"}')
      ..writeln('4. 数量上限：新角色 ≤5、世界观 ≤6、事件 ≤5、术语 ≤8、伏笔 ≤3；'
          '超出的只保留 confidence=high 的。')
      ..writeln('5. 新角色字段按软件人物卡标准键：姓名 / 身份 / 设定 / 目前状态 / '
          '拥有能力/功法 / 实力 / 是否出场 / 是否存活；未知的留空字符串。')
      ..writeln('6. updates 只允许状态类字段：目前状态、实力、是否出场、是否存活、'
          '身份、拥有能力/功法；其它字段一律放 conflicts 让人决定。')
      ..writeln('7. 只基于这段文本，不要推测后文、不要补全书常识。')
      ..writeln('')
      ..writeln('════ 名册（已有名字，命中即不新建） ════')
      ..writeln(roster.display().isEmpty ? '（暂无）' : roster.display())
      ..writeln('')
      ..writeln('════ 候选新专名（仅提示，需结合上下文确认，宁缺毋滥） ════')
      ..writeln(candidates.isEmpty ? '（无）' : candidates.join('、'))
      ..writeln('')
      ..writeln('════ 待抽取文本 ════')
      ..writeln(batch);
    return b.toString();
  }

  /// 一次完整的联动：本地 diff/切批 → 逐批模型抽取 → 本地校验/去重 → SyncPlan。
  /// 模型失败直接抛出，由调用方提示「本次联动未完成，大纲已保存」并且不写入任何设定。
  static Future<SyncPlan> propose({
    required WorkbenchStore store,
    required WbWork work,
    required String beforeText,
    required String afterText,
    required CancelToken token,
    String? sessionId,
    String sourceLabel = '大纲',
    String? outlineId,
    bool scanAll = false,
    void Function(String stage)? onStage,
  }) async {
    final roster = rosterOf(work);
    // 调用方（大纲页 / AI 面板）通常已把大纲名写进 sourceLabel，避免重复拼两遍
    final name = outlineId == null ? '' : work.outlineName(outlineId);
    final label = (name.isEmpty || sourceLabel.contains('《$name》'))
        ? sourceLabel
        : '$sourceLabel《$name》';
    final blocks = scanAll
        ? splitParagraphs(afterText)
        : changedBlocks(beforeText, afterText);
    final batches = splitBatches(blocks);
    if (batches.isEmpty || batches.join().trim().length < 30) {
      return SyncPlan(
          workId: work.id,
          sourceLabel: label,
          changedText: '',
          batches: const [],
          items: const [],
          notes: const ['本次没有足够的新内容，跳过联动']);
    }
    final cfg = await store.activeProviderConfig(scope: 'outline_sync');
    if (cfg == null) throw StateError('还没有配置接入点');
    final includeUsage = await store.includeUsage();
    final proposals = <Map<String, dynamic>>[];
    final notes = <String>[];

    for (var i = 0; i < batches.length; i++) {
      if (token.isCancelled) throw '已停止';
      final batch = batches[i];
      onStage?.call('正在抽取第 ${i + 1} / ${batches.length} 批的设定…');
      final prompt = buildPrompt(
        work: work,
        batch: batch,
        roster: roster,
        candidates: candidateNames(batch, roster),
        batchIndex: i + 1,
        batchCount: batches.length,
        sourceLabel: label,
      );
      final metrics = StreamMetrics();
      var result = 'ok';
      String? error;
      try {
        final raw = await _complete(prompt,
            cfg: cfg, token: token, includeUsage: includeUsage, metrics: metrics);
        proposals.add(SyncJson.parse(raw));
      } catch (e) {
        result = token.isCancelled ? 'cancelled' : 'error';
        error = e.toString();
        await UsageLedger.log(
            store: store,
            work: work,
            scope: 'outline_sync',
            config: cfg,
            metrics: metrics,
            prompt: prompt,
            result: result,
            error: error,
            sessionId: sessionId);
        if (token.isCancelled) throw '已停止';
        // 单批 JSON 坏掉不拖垮整次联动：记一笔继续下一批
        notes.add('第 ${i + 1} 批抽取失败，已跳过');
        continue;
      }
      await UsageLedger.log(
          store: store,
          work: work,
          scope: 'outline_sync',
          config: cfg,
          metrics: metrics,
          prompt: prompt,
          result: result,
          error: error,
          sessionId: sessionId);
    }
    if (token.isCancelled) throw '已停止';
    onStage?.call('正在校验证据、去重并整理确认清单…');
    final merged = <String, List<Map<String, dynamic>>>{};
    for (final p in proposals) {
      p.forEach((k, v) {
        if (v is List) {
          (merged[k] ??= <Map<String, dynamic>>[])
              .addAll(v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
        }
      });
    }
    final items = buildPlan(
        work: work,
        proposal: merged,
        sourceText: batches.join('\n'),
        roster: roster,
        notes: notes);
    return SyncPlan(
      workId: work.id,
      sourceLabel: label,
      changedText: batches.join('\n'),
      batches: batches,
      items: items,
      notes: notes,
    );
  }

  /// 证据校验 + 去重 + 只补空 + 冲突分级 + 字段映射（纯 Dart）。
  static List<SyncItem> buildPlan({
    required WbWork work,
    required Map<String, List<Map<String, dynamic>>> proposal,
    required String sourceText,
    required SyncRoster roster,
    required List<String> notes,
  }) {
    final flat = _norm(sourceText);
    final items = <SyncItem>[];
    final seen = <String>{};
    var seq = 0;

    bool evidenceOk(String e) {
      final n = _norm(e);
      return n.length >= 8 && flat.contains(n);
    }

    String conf(Map j) {
      final c = (j['confidence'] ?? '').toString().toLowerCase();
      return ['high', 'medium', 'low'].contains(c) ? c : 'medium';
    }

    void addCreate(String key, String kind, String group,
        Map<String, dynamic> j, Map<String, dynamic> payload,
        {required String name, required String detail, required int limit}) {
      final name0 = name.trim();
      final c = conf(j);
      if (name0.isEmpty || _generic.contains(name0)) return;
      if (!evidenceOk((j['evidence'] ?? '').toString())) {
        notes.add('「$name0」证据不在原文里，已丢弃');
        return;
      }
      final nk = _norm(name0);
      if (roster.has(name0) ||
          roster.aliases.any((a) => _norm(a) == nk)) {
        notes.add('「$name0」已存在，未重复创建');
        return;
      }
      if (seen.contains('$kind:$nk')) return;
      final cnt = items.where((e) => e.type == SyncItemType.create && e.kind == kind).length;
      if (cnt >= limit && c != 'high') return;
      if (cnt >= limit + 2) return;
      seen.add('$kind:$nk');
      seq++;
      items.add(SyncItem(
        id: 'si_$seq',
        type: SyncItemType.create,
        kind: kind,
        group: c == 'low' ? '低置信建议（默认不勾）' : group,
        title: name0,
        detail: detail,
        evidence: (j['evidence'] ?? '').toString(),
        confidence: c,
        selected: c != 'low',
        payload: payload,
      ));
    }

    for (final j in proposal['characters'] ?? []) {
      final name = (j['name'] ?? '').toString();
      addCreate('characters', 'character', '新增人物', j, {
        '姓名': name,
        '身份': (j['identity'] ?? '').toString(),
        '设定': (j['setting'] ?? '').toString(),
        '目前状态': (j['status'] ?? '').toString(),
        '拥有能力/功法': (j['abilities'] ?? '').toString(),
        '实力': '',
        '是否出场': '',
        '是否存活': '',
      }, name: name, detail: [(j['identity'] ?? ''), (j['setting'] ?? '')]
          .where((e) => e.toString().trim().isNotEmpty)
          .join('；'), limit: 5);
    }
    for (final j in proposal['worlds'] ?? []) {
      final name = (j['name'] ?? '').toString();
      addCreate('worlds', 'world', '新增世界观', j, {
        '设定名称': name,
        '类别': (j['category'] ?? '').toString(),
        '内容': (j['content'] ?? '').toString(),
      }, name: name, detail: (j['content'] ?? '').toString(), limit: 6);
    }
    for (final j in proposal['events'] ?? []) {
      final name = (j['name'] ?? '').toString();
      addCreate('events', 'event', '新增事件', j, {
        '事件名称': name,
        '时间': (j['time'] ?? '').toString(),
        '地点': (j['place'] ?? '').toString(),
        '内容': (j['content'] ?? '').toString(),
        '影响': (j['impact'] ?? '').toString(),
      }, name: name, detail: [(j['time'] ?? ''), (j['content'] ?? '')]
          .where((e) => e.toString().trim().isNotEmpty)
          .join('；'), limit: 5);
    }
    for (final j in proposal['glossary'] ?? []) {
      final name = (j['term'] ?? '').toString();
      final cat = (j['category'] ?? '其它').toString();
      addCreate('glossary', 'glossary', '新增术语', j, {
        'term': name,
        'category': ['人名', '地名', '功法', '等级', '组织', '其它'].contains(cat)
            ? cat
            : '其它',
        'meaning': (j['meaning'] ?? '').toString(),
        'aliases': (j['aliases'] is List)
            ? (j['aliases'] as List).map((e) => e.toString()).toList()
            : <String>[],
      }, name: name, detail: (j['meaning'] ?? '').toString(), limit: 8);
    }
    for (final j in proposal['foreshadows'] ?? []) {
      final name = (j['title'] ?? '').toString();
      addCreate('foreshadows', 'foreshadow', '新增伏笔', j, {
        'title': name,
        'plantedChapter': (j['plantedChapter'] ?? '').toString(),
        'expectRange': (j['expectRange'] ?? '').toString(),
        'note': (j['note'] ?? '').toString(),
        'nodeIds': <String>[],
      }, name: name, detail: (j['note'] ?? '').toString(), limit: 3);
    }

    // 已有实体的字段更新 / 冲突
    const updatable = ['目前状态', '实力', '是否出场', '是否存活', '身份', '拥有能力/功法'];
    for (final entry in [
      ...(proposal['updates'] ?? []).map((e) => MapEntry('update', e)),
      ...(proposal['conflicts'] ?? []).map((e) => MapEntry('conflict', e)),
    ]) {
      final isConflict = entry.key == 'conflict';
      final j = entry.value;
      if (!evidenceOk((j['evidence'] ?? '').toString())) continue;
      final name = (j['name'] ?? '').toString().trim();
      final field = (j['field'] ?? '').toString().trim();
      final value = (isConflict
              ? (j['suggested'] ?? '')
              : (j['value'] ?? ''))
          .toString();
      if (name.isEmpty || field.isEmpty || value.trim().isEmpty) continue;
      final kind = (j['kind'] ?? 'character').toString();
      WbEntity? target;
      for (final e in work.entities.values) {
        if (_norm(e.title) == _norm(name) &&
            (kind.isEmpty || e.kind == kind)) {
          target = e;
          break;
        }
      }
      if (target == null) continue; // 不给新名字乱改别人
      final existing = (target.data[field] ?? '').toString();
      final isState = updatable.contains(field);
      if (existing.trim().isNotEmpty && existing.trim() == value.trim()) continue;
      // 状态类字段且现有为空 → 更新（默认勾选）；其余 / 非空 → 冲突（默认保留现有）
      final type = (!isConflict && isState && existing.trim().isEmpty)
          ? SyncItemType.update
          : SyncItemType.conflict;
      seq++;
      items.add(SyncItem(
        id: 'si_$seq',
        type: type,
        kind: target.kind,
        group: type == SyncItemType.update
            ? '更新现有（默认勾选）'
            : '冲突 / 待定（默认保留现有）',
        title: '$name · $field',
        detail: existing.trim().isEmpty
            ? '补空：$value'
            : '现有「$existing」 → 大纲「$value」',
        evidence: (j['evidence'] ?? '').toString(),
        confidence: isConflict ? 'medium' : conf(j),
        selected: type == SyncItemType.update,
        entityId: target.id,
        field: field,
        value: value,
        existingValue: existing,
      ));
    }
    return items;
  }

  /// 单独的小请求：只走使用者配置的接入点；温度 0.2、关思考、maxTokens 2000。
  static Future<String> _complete(
    String prompt, {
    required ProviderConfig cfg,
    required CancelToken token,
    required bool includeUsage,
    required StreamMetrics metrics,
  }) async {
    final buf = StringBuffer();
    await for (final e in LlmClient().chatStreamWithMeta(
      config: cfg,
      messages: [
        {'role': 'user', 'content': prompt}
      ],
      cancelToken: token,
      settings: const GenerationSettings(
        temperature: 0.2,
        maxTokens: 2000,
        disableThinking: true,
      ),
      includeUsage: includeUsage,
      disableThinking: true,
    )) {
      if (token.isCancelled) throw '已停止';
      if (e.usage != null) metrics.applyUsage(e.usage!);
      if (e.content.isNotEmpty) {
        metrics.firstTokenAt ??= DateTime.now();
        metrics.addContent(e.content);
        buf.write(e.content);
      }
      if (e.done) break;
    }
    return buf.toString();
  }
}

/// 大纲全文来源：兼容单例「大纲正文」与 outlineNodes[].body（方案 §5.11）。
String outlineSourceText(WbWork w, {String? outlineId}) {
  // migrateLongform 不清空「大纲正文」，已迁移作品里它与 outlineNodes[].body
  // 是同一份内容；段落级去重，避免 T4 全量扫描重复抽取、白烧 token。
  final seen = <String>{};
  final out = <String>[];
  void add(String text) {
    for (final p in OutlineSyncEngine.splitParagraphs(text)) {
      final k = _norm(p);
      if (k.isEmpty || !seen.add(k)) continue;
      out.add(p);
    }
  }
  if (outlineId != null) {
    final o = w.outlineById(outlineId);
    if (o != null) add((o.data['大纲正文'] ?? '').toString());
    for (final n in w.outlineNodes) {
      if (n.outlineId == outlineId && n.body.trim().isNotEmpty) {
        add('【${n.title}】');
        add(n.body);
      }
    }
  } else {
    add((w.singleton('outline').data['大纲正文'] ?? '').toString());
    for (final n in w.outlineNodes) {
      if (n.body.trim().isNotEmpty) {
        add('【${n.title}】');
        add(n.body);
      }
    }
  }
  return out.join('\n\n');
}
