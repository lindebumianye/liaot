import 'entities.dart';
import 'longform_models.dart';
import 'library_store.dart';

/// 长篇上下文编排：定位 → 取大纲节点 → 本地检索 → 状态卡 → 写作包 → 预算裁剪。
/// 这一步全部本地确定性完成，不调用模型：提炼不能把「读不完」的问题前置给 AI。

// ---------------------------------------------------------------- 本地倒排索引

class IndexDoc {
  final String id;
  final String title;
  final String text;
  final String kind;
  final int rangeStart;
  final int rangeEnd;
  final int priority; // 必带类资料加权
  IndexDoc({
    required this.id,
    required this.title,
    required this.text,
    required this.kind,
    this.rangeStart = 0,
    this.rangeEnd = 0,
    this.priority = 0,
  });
}

class IndexHit {
  final IndexDoc doc;
  final double score;
  const IndexHit(this.doc, this.score);
}

/// 轻量本地倒排索引：中文按 2-gram、英数按词切分，BM25-lite 打分。
/// 零依赖、确定性、可重建；不引入嵌入模型/向量库（会破坏「软件本身不联网」）。
class LocalIndex {
  final Map<String, Map<String, int>> _postings = {};
  final Map<String, IndexDoc> _docs = {};

  static List<String> tokenize(String s) {
    final out = <String>[];
    final buf = StringBuffer();
    final cjk = <int>[];
    void flushAscii() {
      if (buf.isNotEmpty) {
        final v = buf.toString().toLowerCase();
        if (v.length >= 2) out.add(v);
        buf.clear();
      }
    }
    void flushCjk() {
      for (var i = 0; i < cjk.length; i++) {
        out.add(String.fromCharCode(cjk[i]));
        if (i + 1 < cjk.length) {
          out.add('${String.fromCharCode(cjk[i])}${String.fromCharCode(cjk[i + 1])}');
        }
      }
      cjk.clear();
    }
    for (final r in s.runes) {
      final isCjk = (r >= 0x3400 && r <= 0x9FFF) || (r >= 0xF900 && r <= 0xFAFF);
      final isAsciiWord =
          (r >= 48 && r <= 57) || (r >= 65 && r <= 90) || (r >= 97 && r <= 122);
      if (isCjk) {
        flushAscii();
        cjk.add(r);
      } else if (isAsciiWord) {
        flushCjk();
        buf.writeCharCode(r);
      } else {
        flushAscii();
        flushCjk();
      }
    }
    flushAscii();
    flushCjk();
    return out;
  }

  void add(IndexDoc d) {
    _docs[d.id] = d;
    final tf = <String, int>{};
    for (final t in tokenize('${d.title} ${d.text}')) {
      tf[t] = (tf[t] ?? 0) + 1;
    }
    tf.forEach((t, n) {
      _postings.putIfAbsent(t, () => <String, int>{})[d.id] = n;
    });
  }

  void clear() {
    _postings.clear();
    _docs.clear();
  }

  int get size => _docs.length;

  /// 查询并按关联度排序；[chapterOrder] 用于「生效范围」过滤。
  List<IndexHit> search(String query, {int chapterOrder = 0, int limit = 20}) {
    final terms = tokenize(query).toSet().toList();
    if (terms.isEmpty) return <IndexHit>[];
    final scores = <String, double>{};
    for (final t in terms) {
      final posting = _postings[t];
      if (posting == null) continue;
      final df = posting.length;
      final idf = 1.0 + (1.0 / df);
      posting.forEach((id, tf) {
        scores[id] = (scores[id] ?? 0) + (1 + tf / 3.0) * idf;
      });
    }
    final hits = <IndexHit>[];
    scores.forEach((id, sc) {
      final d = _docs[id];
      if (d == null) return;
      if (chapterOrder > 0 && d.rangeStart > 0 && d.rangeStart > chapterOrder) return;
      if (chapterOrder > 0 && d.rangeEnd > 0 && d.rangeEnd < chapterOrder) return;
      hits.add(IndexHit(d, sc + d.priority));
    });
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(limit).toList();
  }

  /// 全书索引由主数据实时重建，避免索引文件成为单点故障。
  static LocalIndex rebuild(
    WbWork w, {
    Map<String, String> bodies = const <String, String>{},
  }) {
    final idx = LocalIndex();
    for (final n in w.outlineNodes) {
      idx.add(IndexDoc(
        id: 'node:${n.id}',
        title: n.title,
        text: n.body.isEmpty ? n.summary : '${n.summary}\n${n.body}',
        kind: 'node',
        rangeStart: n.rangeStart,
        rangeEnd: n.rangeEnd,
        priority: 1,
      ));
    }
    for (final e in w.entities.values) {
      if (e.kind == 'detail') continue;
      final body = bodies[e.id] ?? '';
      idx.add(IndexDoc(
        id: 'entity:${e.id}',
        title: e.title,
        text: body.isEmpty
            ? e.data.entries.map((x) => '${x.key}:${x.value}').join(' ')
            : e.data.entries.map((x) => '${x.key}:${x.value}').join(' ') +
                '\n' +
                (body.length > 3000 ? body.substring(0, 3000) : body),
        kind: e.kind,
        rangeStart: _intField(e, '生效起始章'),
        rangeEnd: _intField(e, '生效结束章'),
        priority: e.kind == 'character' ? 2 : 1,
      ));
    }
    for (final s in w.stateCards) {
      idx.add(IndexDoc(
        id: 'state:${s.id}',
        title: '状态卡 ${s.chapterId}',
        text: '${s.point}\n${s.body}\n${s.nextHint}',
        kind: 'state',
        priority: 1,
      ));
    }
    for (final f in w.foreshadows) {
      idx.add(IndexDoc(
        id: 'foreshadow:${f.id}',
        title: f.title,
        text: '${f.plantedChapter} ${f.expectRange} ${f.note}',
        kind: 'foreshadow',
        priority: 2,
      ));
    }
    return idx;
  }

  static int _intField(WbEntity e, String key) =>
      int.tryParse((e.data[key] ?? '').toString().trim()) ?? 0;
}

// ---------------------------------------------------------------- 编排器

class PacketBuildResult {
  final ChapterPacket packet;
  final List<String> log;
  final List<IndexHit> hits;
  const PacketBuildResult(this.packet, this.log, this.hits);
}

class ChapterPacketBuilder {
  /// 中文估算：约 1.6 字符/tok（与 UsageLedger 口径一致）。
  static int estimateTokens(String s) => (s.length / 1.6).ceil();

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…（已截断，原文更长）';

  static String _entityText(WbEntity e, {int limit = 1800}) {
    final b = StringBuffer()..writeln('【${e.title}】(id=${e.id})');
    e.data.forEach((k, v) {
      final t = v.toString().trim();
      if (t.isNotEmpty) b.writeln('  $k：$t');
    });
    return _clip(b.toString(), limit);
  }

  /// 全局骨架：只取节点标题与摘要，几万字大纲压成几千字目录。
  static String globalSkeleton(WbWork w,
      {int limit = 3200, List<OutlineNode>? nodes, String? outlineId}) {
    final src = nodes ??
        (List<OutlineNode>.from(w.outlineNodes)
          ..sort((a, c) => a.order.compareTo(c.order)));
    if (src.isEmpty) {
      final o = outlineId == null
          ? w.singleton('outline')
          : (w.outlineById(outlineId) ?? w.currentOutline());
      return _clip((o.data['大纲正文'] ?? '').toString(), limit);
    }
    final b = StringBuffer();
    final list = List<OutlineNode>.from(src)
      ..sort((a, c) => a.order.compareTo(c.order));
    for (final n in list) {
      final indent = n.kind == 'volume'
          ? ''
          : n.kind == 'arc'
              ? '  '
              : n.kind == 'scene'
                  ? '      '
                  : '    ';
      final range = n.rangeStart > 0 ? '（章 ${n.rangeStart}${n.rangeEnd > n.rangeStart ? '-${n.rangeEnd}' : ''}）' : '';
      final sum = n.summary.trim().isEmpty ? '' : ' — ${_clip(n.summary.trim(), 90)}';
      b.writeln('$indent${outlineKindName(n.kind)}｜${n.title}$range$sum [${n.status}]');
    }
    return _clip(b.toString(), limit);
  }

  /// 主入口：按章序定位 → 取节点 → 检索 → 状态卡 → 组装 → 裁剪。
  static PacketBuildResult build({
    required WbWork w,
    required int chapterOrder,
    String instruction = '',
    String style = '',
    Map<String, String> bodies = const <String, String>{},
    List<String> extraIds = const <String>[],
    int contextWindowTokens = 0,
    int chapterWordTarget = 3500,
    String? outlineId,
    List<LibraryHit> libraryHits = const [],
  }) {
    final log = <String>[];
    final chapters = w.ofKind('chapter');
    final idx = LocalIndex.rebuild(w, bodies: bodies);
    log.add('本地索引已重建：${idx.size} 条文档（大纲节点/实体/状态卡/伏笔）');

    // Step 1 按「章节手动绑定 > 覆盖章节命中 > 当前大纲 > 第一本」确定引用大纲
    final chapter = (chapterOrder > 0 && chapterOrder <= chapters.length)
        ? chapters[chapterOrder - 1]
        : null;
    final chosen = outlineId != null
        ? (w.outlineById(outlineId) ?? w.currentOutline())
        : w.outlineForChapter(chapterOrder, chapter: chapter);
    final outId = chosen.id;
    final outName = w.outlineName(outId);
    log.add('引用大纲：《$outName》（id=$outId）'
        '${chapter != null && (chapter.data['引用大纲'] ?? '').toString() == outId ? ' · 章节手动绑定' : ''}');

    // 只从该大纲的节点（含未归属兼容节点）构建局部骨架，其它大纲完全不进 prompt
    final nodes = List<OutlineNode>.from(w.outlineNodes
            .where((n) => n.outlineId.isEmpty || n.outlineId == outId))
      ..sort((a, c) => a.order.compareTo(c.order));
    OutlineNode? current;
    for (final n in nodes) {
      if (n.kind == 'chapter' && n.covers(chapterOrder)) {
        current = n;
        break;
      }
    }
    if (current == null) {
      for (final n in nodes) {
        if (n.covers(chapterOrder)) {
          current = n;
          break;
        }
      }
    }
    log.add(current == null
        ? '章序 $chapterOrder 没有对应大纲节点，使用全局骨架与使用者指令'
        : '定位到大纲节点「${current.title}」(章 ${current.rangeStart}-${current.rangeEnd})');

    final ordered = List<OutlineNode>.from(nodes);
    final curIdx = current == null ? -1 : ordered.indexOf(current);
    OutlineNode? parent;
    if (current != null && current.parentId.isNotEmpty) {
      for (final n in ordered) {
        if (n.id == current.parentId) parent = n;
      }
    }
    final neighbors = <OutlineNode>[];
    if (curIdx > 0) neighbors.add(ordered[curIdx - 1]);
    if (curIdx >= 0 && curIdx + 1 < ordered.length) neighbors.add(ordered[curIdx + 1]);

    // Step 2 本地检索相关设定
    final query = StringBuffer()
      ..write(current == null ? '' : '${current.title} ${current.body} ${current.summary}')
      ..write(' $instruction');
    if (current != null) {
      for (final id in [
        ...current.characterIds,
        ...current.worldIds,
        ...current.eventIds,
        ...current.foreshadowIds,
      ]) {
        final e = w.entities[id];
        if (e != null) query.write(' ${e.title}');
      }
    }
    final hits = idx.search(query.toString(), chapterOrder: chapterOrder, limit: 40);
    log.add('检索命中 ${hits.length} 条相关设定/节点/伏笔（已按生效章序过滤）');

    final constraints = WorkConstraints.from(w.constraints);
    // 硬约束与「单章目标字数」对齐，避免两处口径打架；
    // 下限取 0.9×目标，与生成流程的达标判定一致。
    constraints.chapterWordMin = (chapterWordTarget * 0.9).ceil();
    constraints.chapterWordMax = chapterWordTarget;
    final sections = <PacketSection>[];
    void sec(String id, String title, String kind, String tier, String text,
        [List<String>? refs]) {
      sections.add(PacketSection(
          id: id, title: title, kind: kind, tier: tier, text: text,
          refIds: refs ?? <String>[]));
    }

    sec('skeleton', '《$outName》局部骨架', 'skeleton', 'required',
        globalSkeleton(w, nodes: nodes, outlineId: outId), ['outline:$outId']);
    sec('constraints', '作品级硬约束', 'constraints', 'required', constraints.toPromptText());

    if (current != null) {
      sec('node_current', '本章章纲（细纲全文）', 'node', 'required',
          '${current.title}｜章 ${current.rangeStart}-${current.rangeEnd}｜状态 ${current.status}\n${current.body}',
          ['node:${current.id}']);
      final linked = <String>[...current.characterIds, ...current.worldIds, ...current.eventIds];
      if (linked.isNotEmpty) {
        final b = StringBuffer();
        final refs = <String>[];
        for (final id in linked) {
          final e = w.entities[id];
          if (e == null) continue;
          b.writeln(_entityText(e));
          refs.add('entity:$id');
        }
        if (b.isNotEmpty) sec('node_linked', '本章节点直接关联的设定', 'entity', 'required', b.toString(), refs);
      }
    }
    if (parent != null) {
      sec('node_parent', '父节点（卷/幕）摘要', 'node', 'required',
          '${parent.title}\n${parent.summary.isEmpty ? _clip(parent.body, 600) : parent.summary}',
          ['node:${parent.id}']);
    }
    if (neighbors.isNotEmpty) {
      final b = StringBuffer();
      final refs = <String>[];
      for (final n in neighbors) {
        b.writeln('${n.title}：${n.summary.isEmpty ? _clip(n.body, 400) : n.summary}');
        refs.add('node:${n.id}');
      }
      sec('node_neighbors', '前后相邻节点摘要（保证衔接）', 'node', 'required', b.toString(), refs);
    }

    // 检索命中里挑实体类，去重后按档位注入
    final seen = <String>{};
    for (final id in [
      if (current != null) ...current.characterIds,
      if (current != null) ...current.worldIds,
      if (current != null) ...current.eventIds,
    ]) {
      seen.add(id);
    }
    final related = <WbEntity>[];
    final relatedRefs = <String>[];
    for (final h in hits) {
      if (!h.doc.id.startsWith('entity:')) continue;
      final id = h.doc.id.substring(7);
      if (seen.contains(id)) continue;
      final e = w.entities[id];
      if (e == null || e.kind == 'detail' || e.kind == 'outline') continue;
      seen.add(id);
      related.add(e);
      relatedRefs.add('entity:$id');
      if (related.length >= 12) break;
    }
    if (related.isNotEmpty) {
      final b = StringBuffer();
      for (final e in related) {
        b.writeln(_entityText(e, limit: 900));
      }
      sec('related', '本地检索到的相关设定 / 人物 / 事件', 'entity', 'related', b.toString(), relatedRefs);
    }

    // 伏笔：只带与本章相关 / 临近 / 已超期 / 节点关联的 ≤8 条；
    // 其余未回收伏笔只给 300 字标题清单（related，预算不足可裁）。
    final pendingForeshadows = w.foreshadows
        .where((f) => f.status == '已埋' || f.status == '待回收')
        .toList();
    final nodeFs = <String>{
      if (current != null) ...current.foreshadowIds,
      for (final n in nodes) if (n.covers(chapterOrder)) ...n.foreshadowIds,
    };
    final requiredFs = <Foreshadow>[];
    for (final f in pendingForeshadows) {
      if (nodeFs.contains(f.id)) requiredFs.add(f);
    }
    for (final f in pendingForeshadows) {
      if (requiredFs.contains(f)) continue;
      final up = expectUpperBound(f.expectRange);
      final near = up != null && (up - chapterOrder).abs() <= 5;
      final overdue = up != null && chapterOrder > up;
      if (near || overdue) requiredFs.add(f);
      if (requiredFs.length >= 8) break;
    }
    if (requiredFs.isNotEmpty) {
      final b = StringBuffer();
      final refs = <String>[];
      for (final f in requiredFs.take(8)) {
        b.writeln('- ${f.title}｜埋于 ${f.plantedChapter}｜预计 ${f.expectRange}｜${f.status}｜${f.note}');
        refs.add('foreshadow:${f.id}');
      }
      b.writeln('必须留意，不得遗忘或擅自提前回收。');
      sec('foreshadow', '相关伏笔（本章需留意）', 'foreshadow', 'required',
          b.toString(), refs);
    }
    final restFs = pendingForeshadows
        .where((f) => !requiredFs.contains(f))
        .map((f) => f.title)
        .toList();
    if (restFs.isNotEmpty) {
      sec('foreshadow_titles', '其它未回收伏笔（仅标题）', 'foreshadow', 'related',
          _clip(restFs.join('、'), 300));
    }
    if (w.glossary.isNotEmpty) {
      final b = StringBuffer();
      for (final g in w.glossary) {
        b.writeln('- ${g.term}（${g.category}）：${g.meaning}'
            '${g.aliases.isEmpty ? '' : '｜别名：${g.aliases.join('、')}'}');
      }
      sec('glossary', '术语表（译名/等级/功法统一）', 'glossary', 'required', b.toString());
    }

    // 引用资料片段：最低优先级、related，预算不足先裁它（≤20% 输入预算 / ≤2500 字）
    if (w.libraryEnabled && libraryHits.isNotEmpty) {
      final text = renderLibraryHits(libraryHits, limitChars: 2500);
      if (text.isNotEmpty) {
        sec('library', '引用资料片段', 'library', 'related',
            '$kLibraryPromptRule\n\n$text',
            libraryHits.map((e) => e.refId).toList());
        log.add('已带入 ${libraryHits.length} 段引用资料（related，预算不足可裁）');
      }
    }

    // Step 3 前情：上一章状态卡 + 上章结尾片段
    StateCard? lastCard;
    for (final s in w.stateCards) {
      if (s.chapterId == (chapterOrder > 1 && chapterOrder - 2 < chapters.length
              ? chapters[chapterOrder - 2].id
              : '')) {
        lastCard = s;
      }
    }
    if (lastCard == null && w.stateCards.isNotEmpty) {
      final sorted = List<StateCard>.from(w.stateCards)
        ..sort((a, b) => b.at.compareTo(a.at));
      lastCard = sorted.first;
    }
    if (lastCard != null) {
      sec('state_last', '上一章状态快照（事实优先级最高）', 'state', 'required',
          lastCard.toPromptText(), ['state:${lastCard.id}']);
    }
    if (chapterOrder > 1 && chapterOrder - 2 < chapters.length) {
      final prev = chapters[chapterOrder - 2];
      final body = bodies[prev.id] ?? prev.field('正文');
      if (body.trim().isNotEmpty) {
        final tail = body.length > 900 ? body.substring(body.length - 900) : body;
        sec('prev_tail', '上一章结尾片段（衔接语气，非全文）', 'chapter', 'required',
            tail, ['chapter:${prev.id}']);
      }
    }
    for (final id in extraIds) {
      final e = w.entities[id];
      if (e == null || seen.contains(id)) continue;
      seen.add(id);
      sec('extra_$id', '手动加入：${e.title}', 'entity', 'required', _entityText(e), ['entity:$id']);
    }

    // Step 4 预算：窗口 - 输出预留 = 输入预算；按档位裁剪
    final window = contextWindowTokens > 0 ? contextWindowTokens : 32000;
    final outputBudget = (chapterWordTarget * 1.6).ceil() + 800;
    // 窗口小于输出预留时不能让 clamp 上下限倒挂；给最小输入预算并在 note 里明确警告
    final upper = window - 200;
    final inputBudget = upper <= 2000 ? 2000 : (window - outputBudget).clamp(2000, upper);
    final packet = ChapterPacket(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      workId: w.id,
      chapterOrder: chapterOrder,
      instruction: instruction,
      style: style,
      sections: sections,
      hardConstraints: constraints.toPromptText(),
      inputBudgetTokens: inputBudget,
      outputBudgetTokens: outputBudget,
      outlineId: outId,
      outlineName: outName,
    );
    final headerCost = estimateTokens(packet.toPrompt(extraTask: '')) -
        sections.fold<int>(0, (n, s) => n + estimateTokens(s.text));
    var used = headerCost;
    if (window <= outputBudget + 2000) {
      packet.note = '上下文窗口 ${window} tok 小于本章输出预留 $outputBudget tok，'
          '已给最小输入预算；请增大窗口或降低单章目标字数';
    }
    final dropped = <String>[];
    for (final s in sections) {
      final cost = estimateTokens(s.text);
      if (used + cost <= inputBudget) {
        used += cost;
      } else if (s.tier == 'required') {
        // 必带项超预算也不静默丢，标记出来让使用者决定
        s.enabled = true;
        used += cost;
        final extra = '必带资料已超出输入预算，建议增大上下文窗口或缩短本章章纲';
        packet.note = packet.note.isEmpty ? extra : '${packet.note}；$extra';
      } else {
        s.enabled = false;
        dropped.add(s.title);
      }
    }
    packet.droppedTitles.addAll(dropped);
    packet.estimatedInputTokens = used;
    if (dropped.isNotEmpty) log.add('预算裁剪：以下相关分节未带入 → ${dropped.join('、')}');
    log.add('输入预算 $inputBudget tok｜输出预留 $outputBudget tok｜写作包预计 $used tok');
    return PacketBuildResult(packet, log, hits);
  }
}

// ---------------------------------------------------------------- 生成后一致性校验

class ConsistencyIssue {
  final String level;
  final String message;
  final String where;
  const ConsistencyIssue(this.level, this.message, this.where);
}

/// 一致性提醒等级的界面显示名（数据层 high/medium/low，界面显示 高/中/低）。
String issueLevelName(String level) => switch (level) {
      'high' => '高',
      'medium' => '中',
      'low' => '低',
      _ => level,
    };

/// 本地规则先扫一遍，不消耗 API；AI 复核是可选增强。
class ChapterConsistency {
  static List<ConsistencyIssue> check({
    required WbWork w,
    required ChapterPacket packet,
    required String body,
    int wordTarget = 0,
  }) {
    final out = <ConsistencyIssue>[];
    final words = countWords(body);
    final c = WorkConstraints.from(w.constraints);
    // 与生成流程的达标判定同口径：优先写作包/本章指令的有效目标，
    // 避免「生成已达标、校验却按旧配置报低于下限」。
    final target = wordTarget > 0 ? wordTarget : c.chapterWordMax;
    final floor = (target * 0.9).ceil();
    if (words < floor) {
      out.add(ConsistencyIssue('medium', '正文 $words 字，低于本章下限 $floor 字', '篇幅'));
    }
    if (words > target * 1.3) {
      out.add(ConsistencyIssue('low', '正文 $words 字，明显超过本章目标 $target 字', '篇幅'));
    }
    // 术语表：别名不统一
    for (final g in w.glossary) {
      for (final a in g.aliases) {
        if (a.isEmpty || a == g.term) continue;
        if (body.contains(a) && !body.contains(g.term)) {
          out.add(ConsistencyIssue('low', '正文用了别名「$a」而未出现标准名「${g.term}」', '术语表'));
        }
      }
    }
    // 后期才生效的名物，不应在前期出现
    final future = <String>[];
    for (final e in w.entities.values) {
      final start = int.tryParse((e.data['生效起始章'] ?? '').toString().trim()) ?? 0;
      if (start > packet.chapterOrder && e.title.trim().isNotEmpty) future.add(e.title.trim());
    }
    for (final f in future) {
      if (f.length >= 2 && body.contains(f)) {
        out.add(ConsistencyIssue('high', '出现「$f」，其生效起始章在 ${packet.chapterOrder} 之后', '剧透边界'));
      }
    }
    // 伏笔：待回收的提醒（不判为错，只列出来）
    final pending = w.foreshadows
        .where((f) => f.status == '待回收' || f.status == '已埋')
        .length;
    if (pending > 0) {
      out.add(ConsistencyIssue('low', '仍有 $pending 条伏笔待回收，写完后可更新伏笔状态', '伏笔'));
    }
    return out;
  }
}

// ---------------------------------------------------------------- 旧数据迁移

class LongformMigration {
  /// 把 outline_main 的整份正文切成大纲节点；切不准就整份放一个节点，绝不丢数据。
  static List<OutlineNode> splitOutline(String text, {String workId = ''}) {
    final out = <OutlineNode>[];
    if (text.trim().isEmpty) return out;
    final re = RegExp(r'(?:^|\n)\s*(第[零一二三四五六七八九十百千万\d]+[章节卷部幕回]|卷[零一二三四五六七八九十\d]+|【[^】]{1,40}】)\s*',
        multiLine: true);
    final matches = re.allMatches(text).toList();
    if (matches.isEmpty) {
      out.add(OutlineNode(
        id: '${workId}_node_full',
        order: 0,
        kind: 'volume',
        title: '全书大纲（自动迁移）',
        body: text,
        summary: text.length > 200 ? text.substring(0, 200) : text,
        status: '进行中',
      ));
      return out;
    }
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final start = m.end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final seg = text.substring(start, end).trim();
      if (seg.isEmpty && m.group(1) == null) continue;
      final title = (m.group(1) ?? '节点 ${i + 1}').trim();
      out.add(OutlineNode(
        id: '${workId}_node_$i',
        order: i,
        kind: title.contains('卷') || title.contains('部') ? 'volume' : 'chapter',
        title: title,
        body: seg.isEmpty ? title : '$title\n$seg',
        summary: seg.length > 200 ? seg.substring(0, 200) : seg,
        status: '未写',
      ));
    }
    return out;
  }

  static String describe(WbWork w, int chapterFiles) =>
      '大纲节点 ${w.outlineNodes.length} 个｜章节独立文件 $chapterFiles 个｜'
      '状态卡 ${w.stateCards.length} 张｜伏笔 ${w.foreshadows.length} 条｜术语 ${w.glossary.length} 条';
}
