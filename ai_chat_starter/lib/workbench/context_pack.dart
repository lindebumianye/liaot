import 'entities.dart';
import 'library_store.dart';
import 'longform_models.dart';

/// 统一上下文编排（M5，同时作为 M1–M3 注入的公共接口形状）。
///
/// 一处算「带哪些分节、多少 token、谁被裁掉」，三处入口（章节写作包 /
/// 大纲长文本 / 结构化 AI 面板）只负责把 sections 渲染成自己的 prompt。
/// 纯 Dart、确定性、零新依赖；事实优先级由 tier 与顺序体现：
/// 状态卡 > 大纲节点 > 设定/人物卡 > 引用资料 > 前情片段。

enum ContextTier { required, related, optional }

String tierName(ContextTier t) => switch (t) {
      ContextTier.required => '必带',
      ContextTier.related => '相关',
      ContextTier.optional => '可裁',
    };

class ContextSection {
  final String kind; // outline / settings / foreshadow / glossary / state / prev_chapter / library / constraint
  final String title;
  String text;
  final ContextTier tier;
  final List<String> refIds;
  bool enabled; // 写作包预览里可手动取消勾选
  int estTokens;

  ContextSection({
    required this.kind,
    required this.title,
    required this.text,
    this.tier = ContextTier.related,
    List<String>? refIds,
    this.enabled = true,
    int? estTokens,
  })  : refIds = refIds ?? <String>[],
        estTokens = estTokens ?? estimateTokens(text);

  static int estimateTokens(String s) =>
      ((s.length / 1.6).ceil()).clamp(0, 1000000);

  void recalc() => estTokens = estimateTokens(text);

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'title': title,
        'tier': tier.name,
        'tokens': estTokens,
        'refIds': refIds,
        'enabled': enabled,
      };
}

class ContextRequest {
  final WbWork work;
  final String scope; // chapter / outline / detail / character / world / event
  final int chapterOrder;
  final String? outlineId;
  final String instruction;
  /// 额外检索词（如当前已有大纲正文 / 正在编辑的实体内容）。
  /// 使用者指令常常只是「扩写到 5000 字」这类不含专名的通用话，
  /// 只拿指令去匹配会命中 0 条设定，人物卡 / 世界观就一条都带不进去。
  final String queryHint;
  final int inputBudgetTokens;
  final bool includeLibrary;
  final String bodiesHash;

  const ContextRequest({
    required this.work,
    required this.scope,
    this.chapterOrder = 0,
    this.outlineId,
    this.instruction = '',
    this.queryHint = '',
    this.inputBudgetTokens = 12000,
    this.includeLibrary = false,
    this.bodiesHash = '',
  });
}

class ContextPack {
  final List<ContextSection> sections;
  final List<String> droppedTitles;
  final List<String> notes;
  final String outlineId;
  final String outlineName;

  const ContextPack({
    required this.sections,
    this.droppedTitles = const [],
    this.notes = const [],
    this.outlineId = '',
    this.outlineName = '',
  });

  int get totalTokens => sections
      .where((s) => s.enabled)
      .fold<int>(0, (n, s) => n + s.estTokens);

  List<String> get refIds => [
        for (final s in sections)
          if (s.enabled) ...s.refIds,
      ];

  List<ContextSection> ofKind(String kind) =>
      sections.where((s) => s.kind == kind).toList();

  /// 简短说明，给步骤条/预览显示「带入设定 8 条、伏笔 3 条、资料 2 段」。
  String get summary {
    int settings = 0, fs = 0, lib = 0;
    for (final s in sections.where((e) => e.enabled)) {
      if (s.kind == 'settings') settings += s.refIds.length;
      if (s.kind == 'foreshadow') fs += s.refIds.length;
      if (s.kind == 'library') lib += s.refIds.length;
    }
    return '带入设定 $settings 条、伏笔 $fs 条、资料 $lib 段'
        '${outlineName.isEmpty ? '' : ' · 引用大纲《$outlineName》'}';
  }
}

class ContextPackBuilder {
  /// 本地 2-gram 重合度（与 LibraryStore.grams 同口径，不引入向量库）。
  static List<String> _grams(String s) => LibraryStore.grams(s);

  static double _score(String query, String text) =>
      _scoreQ(_grams(query).toSet(), text);

  static double _scoreQ(Set<String> q, String text) {
    if (q.isEmpty) return 0;
    final g = _grams(text);
    var hit = 0;
    final seen = <String>{};
    for (final x in g) {
      if (q.contains(x)) {
        hit++;
        seen.add(x);
      }
    }
    if (hit == 0) return 0;
    return hit / (1 + text.length / 800) + seen.length * 0.15;
  }

  static List<T> _top<T>(Iterable<T> src, String query, int k,
      String Function(T) textOf) {
    final q = _grams(query).toSet();
    if (q.isEmpty) return <T>[];
    final scored = src
        .map((e) => MapEntry(e, _scoreQ(q, textOf(e))))
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return scored.take(k).map((e) => e.key).toList();
  }

  /// 构建分节；libraryHits 由 LibraryStore.search 预先取好（保持确定性）。
  /// 预算裁剪顺序：required 永不裁（超预算时给 note），optional 先裁、related 后裁，
  /// library 永远最先被裁掉。
  static ContextPack build(
    ContextRequest req, {
    List<LibraryHit> libraryHits = const [],
    int maxSettings = 12,
    int maxForeshadows = 8,
    int maxGlossary = 40,
  }) {
    final w = req.work;
    final outId = req.outlineId ?? w.currentOutlineId;
    // 先把大纲实体解析出来（指针失效时回退），名字按实际实体取
    final outline = w.outlineById(outId) ?? w.currentOutline();
    final outName = w.outlineName(outline.id);
    // 检索词 = 使用者指令 + 补充内容（已有大纲正文 / 正在编辑的实体）。
    // 指令是通用话时靠 queryHint 命中人物卡与世界观，否则 0 命中等于没注入。
    final qParts = <String>[];
    if (req.instruction.trim().isNotEmpty) qParts.add(req.instruction.trim());
    if (req.queryHint.trim().isNotEmpty) qParts.add(req.queryHint.trim());
    final query = qParts.isEmpty ? '${w.title} ${w.intro}' : qParts.join('\n');
    final sections = <ContextSection>[];
    final notes = <String>[];

    // 1) 大纲：当前大纲正文的局部/首尾摘要（章节生成走 ChapterPacketBuilder 的节点版本）
    final outlineText = (outline.data['大纲正文'] ?? '').toString();
    if (outlineText.trim().isNotEmpty) {
      final t = outlineText.length > 4000
          ? '${outlineText.substring(0, 2000)}\n…（大纲中段略）…\n'
              '${outlineText.substring(outlineText.length - 2000)}'
          : outlineText;
      sections.add(ContextSection(
        kind: 'outline',
        title: '大纲《$outName》已有内容',
        text: t,
        tier: req.scope == 'outline' ? ContextTier.required : ContextTier.related,
        refIds: <String>['outline:${outline.id}'],
      ));
      // 其它大纲只给标题，不列正文
      final others = w
          .outlineList()
          .where((e) => e.id != outline.id)
          .map((e) => w.outlineName(e.id))
          .toList();
      if (others.isNotEmpty) {
        sections.add(ContextSection(
          kind: 'outline',
          title: '其它大纲（仅标题）',
          text: '本作品还有：${others.join('、')}；写作时只以《$outName》为准。',
          tier: ContextTier.optional,
        ));
      }
    }

    // 2) 设定：人物卡 / 世界观 / 事件，按检索得分 top-K（替换旧「每类前 30 条无筛选」）
    final candidates = <WbEntity>[
      ...w.ofKind('character'),
      ...w.ofKind('world'),
      ...w.ofKind('event'),
    ];
    final picked = _top<WbEntity>(
        candidates, query, maxSettings,
        (e) => '${e.title} ${e.data.entries.map((x) => '${x.key}:${x.value}').join(' ')}');
    // 兜底：检索一条都没命中（常见于通用指令且没有可参考的正文）时，
    // 至少带前几张核心设定卡，避免「设定了半天却一条人物/世界观都没带上」。
    // 旧行为本来就是每类前 30 条全带，这里收敛到 3 条，比 0 条安全。
    if (picked.length < 3 && candidates.length > picked.length) {
      for (final e in candidates) {
        if (picked.length >= 3) break;
        if (!picked.contains(e)) picked.add(e);
      }
    }
    if (picked.isNotEmpty) {
      final b = StringBuffer();
      for (final e in picked) {
        final kv = e.data.entries
            .where((x) => x.value.toString().trim().isNotEmpty)
            .take(10)
            .map((x) => '${x.key}：${_clip(x.value.toString(), 160)}')
            .join('；');
        b.writeln('· [${kWbKindNames[e.kind] ?? e.kind}] ${e.title}：$kv');
      }
      sections.add(ContextSection(
        kind: 'settings',
        title: '相关设定',
        text: b.toString().trim(),
        tier: ContextTier.related,
        refIds: picked.map((e) => 'entity:${e.id}').toList(),
      ));
    }

    // 3) 伏笔：只带与本章相关 / 临近 / 已超期 / 节点关联的少量条目
    final active = w.foreshadows
        .where((f) => f.status != '已废弃' && f.status != '已回收')
        .toList();
    final chosenFs = <Foreshadow>[];
    final nodeFs = <String>{};
    for (final n in w.outlineNodes) {
      if (n.outlineId.isNotEmpty && n.outlineId != outId) continue;
      if (req.chapterOrder > 0 && !n.covers(req.chapterOrder)) continue;
      nodeFs.addAll(n.foreshadowIds);
    }
    for (final f in active) {
      if (nodeFs.contains(f.id)) chosenFs.add(f);
    }
    for (final f in active) {
      if (chosenFs.contains(f)) continue;
      final up = expectUpperBound(f.expectRange);
      final near = up != null &&
          req.chapterOrder > 0 &&
          (up - req.chapterOrder).abs() <= 5;
      final overdue = up != null &&
          req.chapterOrder > 0 &&
          req.chapterOrder > up;
      final hint = _score(query, '${f.title} ${f.note} ${f.expectRange}') > 0.6;
      if (near || overdue || hint) chosenFs.add(f);
      if (chosenFs.length >= maxForeshadows) break;
    }
    if (chosenFs.isNotEmpty) {
      final b = StringBuffer();
      for (final f in chosenFs.take(maxForeshadows)) {
        b.writeln('· ${f.title}【${f.status}】埋于 ${f.plantedChapter.isEmpty ? '—' : f.plantedChapter}'
            ' → 预计 ${f.expectRange.isEmpty ? '—' : f.expectRange}'
            '${f.note.isEmpty ? '' : ' · ${_clip(f.note, 120)}'}');
      }
      b.writeln('必须留意，不得遗忘或擅自提前回收。');
      sections.add(ContextSection(
        kind: 'foreshadow',
        title: '相关伏笔 / 坑 / 线索',
        text: b.toString().trim(),
        tier: ContextTier.required,
        refIds: chosenFs
            .take(maxForeshadows)
            .map((e) => 'foreshadow:${e.id}')
            .toList(),
      ));
    }

    // 4) 术语表（≤maxGlossary，预算内）
    if (w.glossary.isNotEmpty) {
      final b = StringBuffer();
      for (final g in w.glossary.take(maxGlossary)) {
        b.writeln('· ${g.term}${g.category.isEmpty ? '' : '（${g.category}）'}'
            '${g.meaning.isEmpty ? '' : '：${_clip(g.meaning, 100)}'}'
            '${g.aliases.isEmpty ? '' : ' · 别名：${g.aliases.join("、")}'}');
      }
      sections.add(ContextSection(
        kind: 'glossary',
        title: '术语与译名',
        text: b.toString().trim(),
        tier: ContextTier.related,
        refIds: w.glossary.take(maxGlossary).map((e) => 'glossary:${e.id}').toList(),
      ));
    }

    // 5) 章末状态卡（事实优先级最高）
    if (w.stateCards.isNotEmpty) {
      final last = w.stateCards.last;
      sections.add(ContextSection(
        kind: 'state',
        title: '上一章状态快照',
        text: _clip(last.toPromptText(), 1200),
        tier: ContextTier.required,
        refIds: <String>['state:${last.chapterId}'],
      ));
    }

    // 6) 引用资料：最低优先级，预算紧张时最先裁
    if (req.includeLibrary && libraryHits.isNotEmpty) {
      final text = renderLibraryHits(libraryHits);
      if (text.isNotEmpty) {
        sections.add(ContextSection(
          kind: 'library',
          title: '引用资料片段',
          text: '$kLibraryPromptRule\n\n$text',
          tier: ContextTier.related,
          refIds: libraryHits.map((e) => e.refId).toList(),
        ));
      }
    }

    // 7) 硬约束（文风 / 禁止越界）
    final style = WorkConstraints.from(w.constraints).style;
    if (style.trim().isNotEmpty) {
      sections.add(ContextSection(
        kind: 'constraint',
        title: '整本作品文风',
        text: '整本文风：${_clip(style, 400)}',
        tier: ContextTier.required,
      ));
    }

    // 预算裁剪
    final dropped = <String>[];
    int total() => sections.where((s) => s.enabled).fold(0, (n, s) => n + s.estTokens);
    void dropWhileOver() {
      while (total() > req.inputBudgetTokens) {
        final order = <ContextTier>[ContextTier.optional, ContextTier.related];
        ContextSection? victim;
        // library 最先；其次 optional；最后 related 里最不重要的
        for (final lib in sections.where((s) => s.enabled && s.kind == 'library')) {
          victim = lib;
          break;
        }
        if (victim == null) {
          for (final t in order) {
            final c = sections
                .where((s) => s.enabled && s.tier == t)
                .toList()
              ..sort((a, b) => b.estTokens.compareTo(a.estTokens));
            if (c.isNotEmpty) {
              victim = c.first;
              break;
            }
          }
        }
        if (victim == null) break;
        victim.enabled = false;
        dropped.add(victim.title);
      }
    }
    dropWhileOver();
    final requiredTokens = sections
        .where((s) => s.tier == ContextTier.required)
        .fold(0, (n, s) => n + s.estTokens);
    if (requiredTokens > req.inputBudgetTokens) {
      notes.add('必带内容已超输入预算（$requiredTokens / ${req.inputBudgetTokens} tok），'
          '建议缩小上下文窗口或缩短章纲');
    }
    if (dropped.isNotEmpty) notes.add('已裁掉：${dropped.join('、')}');
    notes.add('引用大纲：《$outName》');

    return ContextPack(
      sections: sections,
      droppedTitles: dropped,
      notes: notes,
      outlineId: outline.id,
      outlineName: outName,
    );
  }

  /// 渲染所有启用的分节成 prompt 文本（各入口可只选指定 kind）。
  static String render(ContextPack pack, {Set<String>? kinds}) {
    final b = StringBuffer();
    for (final s in pack.sections) {
      if (!s.enabled) continue;
      if (kinds != null && !kinds.contains(s.kind)) continue;
      b.writeln('════ ${s.title} [${tierName(s.tier)}] ════');
      b.writeln(s.text);
      b.writeln();
    }
    return b.toString().trim();
  }

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';
}
