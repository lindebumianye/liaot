import 'character_graph.dart';
import 'dart:convert';
import 'longform_models.dart';

/// 工作台实体类型。
/// - detail       作品详情（每个作品仅一条，id 固定为 'detail'）
/// - outline      大纲（每个作品仅一条，id 固定为 'outline'）
/// - chapter      章节（多条）
/// - character    人物卡（多条）
/// - world        世界观设定（多条）
/// - event        世界状态与事件（多条）
const List<String> kWbKinds = [
  'detail',
  'outline',
  'chapter',
  'character',
  'world',
  'event',
];

const Map<String, String> kWbKindNames = {
  'detail': '详情',
  'outline': '大纲',
  'chapter': '章节',
  'character': '人物卡',
  'world': '世界观',
  'event': '世界状态与事件',
};

/// 人物卡等实体里，软件与 AI 共同约定的「标准键名」。
/// 数据本身完全自由（可任意增删字段），这些键只是让筛选 / 核验 / AI 有共同语言；
/// 不是枚举限制：值可以随便写，AI 核验时按语义理解。
const Map<String, List<String>> kWbStandardKeys = {
  'character': [
    '姓名',
    '身份',
    '设定',
    '目前状态',
    '拥有能力/功法',
    '实力',
    '是否出场',
    '是否存活',
  ],
  'world': ['设定名称', '类别', '内容'],
  'event': ['事件名称', '时间', '地点', '内容', '影响'],
  'chapter': ['章节名', '正文', '字数', '状态'],
  'outline': ['大纲名', '大纲正文', '预计字数', '起始章', '结束章', '状态'],
  'detail': ['作品名', '作家名', '简介', '封面', '预计全本字数', '大纲预计字数'],
};

/// 完全自由的实体：任意增删改字段，不做枚举约束。
class WbEntity {
  final String id;
  final String kind;
  Map<String, dynamic> data;
  int order; // 列表排序，越小越靠前
  DateTime updatedAt;

  WbEntity({
    required this.id,
    required this.kind,
    Map<String, dynamic>? data,
    this.order = 0,
    DateTime? updatedAt,
  })  : data = data ?? <String, dynamic>{},
        updatedAt = updatedAt ?? DateTime.now();

  /// 首要显示名：按类型约定取第一个有值的常见键，否则回退到任一字符串字段。
  String get title {
    const candidates = [
      '姓名',
      '作品名',
      '章节名',
      '设定名称',
      '事件名称',
      '标题',
      '名称',
    ];
    for (final k in candidates) {
      final v = data[k];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString();
    }
    for (final e in data.entries) {
      if (e.value is String && e.value.toString().trim().isNotEmpty) {
        return e.value.toString();
      }
    }
    return kWbKindNames[kind] ?? '未命名';
  }

  /// 卡片简略信息：取标准键里有值的前几项。
  List<MapEntry<String, String>> get brief {
    final keys = kWbStandardKeys[kind] ?? const <String>[];
    final out = <MapEntry<String, String>>[];
    for (final k in keys) {
      final v = data[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isEmpty) continue;
      out.add(MapEntry(k, s.length > 60 ? '${s.substring(0, 60)}…' : s));
      if (out.length >= 3) break;
    }
    if (out.isEmpty) {
      for (final e in data.entries) {
        if (e.value is String && e.value.toString().trim().isNotEmpty) {
          out.add(MapEntry(e.key, e.value.toString()));
          break;
        }
      }
    }
    return out;
  }

  /// 取标准字段值（供筛选与本地核验使用，宽松匹配）。
  String field(String key) => (data[key] ?? '').toString().trim();

  /// 章节真实字数（唯一口径，供目录、详情页、作品列表共用）：
  /// - 正文已落到独立文件（`writeChapterBody` 每次写盘都会重算「字数」）→ 采信「字数」；
  /// - 正文还在实体里（想法速成 / AI 新建 / 旧数据导入）→ 现场按「正文」统计。
  /// 绝不直接采信模型自报的「字数」：想法速成常见正文只有百来字却写 2000，
  /// 曾导致作品列表显示 2000 字而章节里实际只有 110 字。
  int get chapterWords {
    if (field('正文文件').isNotEmpty) {
      return int.tryParse(field('字数')) ?? 0;
    }
    return countWords(field('正文'));
  }

  WbEntity copy() => WbEntity(
        id: id,
        kind: kind,
        data: Map<String, dynamic>.from(_deepCopy(data)),
        order: order,
        updatedAt: updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'data': data,
        'order': order,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory WbEntity.fromJson(Map<String, dynamic> j) => WbEntity(
        id: (j['id'] ?? '').toString(),
        kind: (j['kind'] ?? 'world').toString(),
        data: j['data'] is Map
            ? Map<String, dynamic>.from(j['data'] as Map)
            : <String, dynamic>{},
        order: (j['order'] as num?)?.toInt() ?? 0,
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '').toString()) ??
            DateTime.now(),
      );

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> src) =>
      jsonDecode(jsonEncode(src)) as Map<String, dynamic>;
}

/// 一条变更：AI 与手动写入共用，支撑「前后对比 / 回退 / 已核验」。
class ChangeSet {
  final String id;
  final String workId;
  final String scope; // kWbKinds 之一，或 'work'（作品本身）
  final String? entityId;
  final Map<String, dynamic>? before; // null = 新建
  final Map<String, dynamic> after;
  final String source; // manual / ai
  final DateTime at;
  /// 该变更执行后实体是否不存在（删除 / 回退新建）。
  /// 用于把「删除」与「写了个空实体」区分开，避免反复回退生成空白实体。
  final bool deleted;
  bool verified;
  String summary;
  String? aiSessionId;
  /// 同一批联动写入共用，支持「整批撤销」。旧数据无此字段时为 null。
  String? batchId;

  ChangeSet({
    required this.id,
    required this.workId,
    required this.scope,
    this.entityId,
    this.before,
    required this.after,
    this.source = 'manual',
    DateTime? at,
    this.deleted = false,
    this.verified = false,
    this.summary = '',
    this.aiSessionId,
    this.batchId,
  }) : at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'workId': workId,
        'scope': scope,
        'entityId': entityId,
        'before': before,
        'after': after,
        'source': source,
        'at': at.toIso8601String(),
        'deleted': deleted,
        'verified': verified,
        'summary': summary,
        'aiSessionId': aiSessionId,
        if (batchId != null) 'batchId': batchId,
      };

  factory ChangeSet.fromJson(Map<String, dynamic> j) => ChangeSet(
        id: (j['id'] ?? '').toString(),
        workId: (j['workId'] ?? '').toString(),
        scope: (j['scope'] ?? '').toString(),
        entityId: j['entityId']?.toString(),
        before: j['before'] is Map
            ? Map<String, dynamic>.from(j['before'] as Map)
            : null,
        after: j['after'] is Map
            ? Map<String, dynamic>.from(j['after'] as Map)
            : <String, dynamic>{},
        source: (j['source'] ?? 'manual').toString(),
        at: DateTime.tryParse((j['at'] ?? '').toString()) ?? DateTime.now(),
        deleted: j['deleted'] == true ||
            // 兼容本版之前的数据：有 before 且 after 为空 = 删除类变更
            (j['deleted'] == null &&
                j['entityId'] != null &&
                j['before'] is Map &&
                j['after'] is Map &&
                (j['after'] as Map).isEmpty),
        verified: j['verified'] == true,
        summary: (j['summary'] ?? '').toString(),
        aiSessionId: j['aiSessionId']?.toString(),
        batchId: j['batchId']?.toString(),
      );
}

/// 一次「大纲联动」批量写入的目标状态。
/// 由 outline_sync.dart 组装，交给 WorkbenchStore.applySyncBatch 做内存事务 +
/// 一次写盘 + 一批带相同 batchId 的 ChangeSet（可整批撤销）。
class SyncBatch {
  final String batchId;
  /// entityId -> 完整实体 JSON（含 id/kind/data）；联动不删除实体，故无 null。
  final Map<String, Map<String, dynamic>> entityAfter;
  /// entityId -> 变更摘要，用于 ChangeSet.summary。
  final Map<String, String> summaries;
  /// 非 null 时表示本批要写入的术语表/伏笔等长篇配置（完整 longformSnapshot 形态）。
  final Map<String, dynamic>? longformAfter;
  final String longformSummary;

  const SyncBatch({
    required this.batchId,
    required this.entityAfter,
    this.summaries = const {},
    this.longformAfter,
    this.longformSummary = '',
  });

  bool get isEmpty => entityAfter.isEmpty && longformAfter == null;
}

/// AI 面板会话记录（每作品每作用域可保留多条）。
class AiSession {
  final String id;
  final String workId;
  final String scope;
  final DateTime at;
  /// 最近一次发消息的时间：AI 面板自动接回「本作用域最近用过」的对话。
  DateTime lastActiveAt;
  final List<Map<String, String>> messages;
  final List<String> changeIds;

  AiSession({
    required this.id,
    required this.workId,
    required this.scope,
    DateTime? at,
    List<Map<String, String>>? messages,
    List<String>? changeIds,
  })  : at = at ?? DateTime.now(),
        lastActiveAt = at ?? DateTime.now(),
        messages = messages ?? <Map<String, String>>[],
        changeIds = changeIds ?? <String>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'workId': workId,
        'scope': scope,
        'at': at.toIso8601String(),
        'lastActiveAt': lastActiveAt.toIso8601String(),
        'messages': messages,
        'changeIds': changeIds,
      };

  factory AiSession.fromJson(Map<String, dynamic> j) {
    final s = AiSession(
      id: (j['id'] ?? '').toString(),
      workId: (j['workId'] ?? '').toString(),
      scope: (j['scope'] ?? '').toString(),
      at: DateTime.tryParse((j['at'] ?? '').toString()) ?? DateTime.now(),
      messages: (j['messages'] as List? ?? [])
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v.toString())))
          .toList(),
      changeIds: (j['changeIds'] as List? ?? [])
          .map((e) => e.toString())
          .toList(),
    );
    s.lastActiveAt =
        DateTime.tryParse((j['lastActiveAt'] ?? j['at'] ?? '').toString()) ??
            s.at;
    return s;
  }
}

/// 全软件唯一的字数口径工具，界面各处不再各算各的。
class WordCount {
  /// 主口径「字数（不含标点空白）」：CJK 每字 1，连续 ASCII 字母/数字算 1 词，
  /// 标点和空白不计。写作软件直觉口径，也不会把英文按字符夸大。
  static int words(String s) {
    var n = 0;
    var inAsciiWord = false;
    for (final rune in s.runes) {
      final isCjk = (rune >= 0x3400 && rune <= 0x9FFF) ||
          (rune >= 0xF900 && rune <= 0xFAFF) ||
          (rune >= 0x3040 && rune <= 0x30FF) ||
          (rune >= 0xAC00 && rune <= 0xD7AF);
      final isAsciiWordChar = (rune >= 48 && rune <= 57) ||
          (rune >= 65 && rune <= 90) ||
          (rune >= 97 && rune <= 122);
      if (isCjk) {
        n++;
        inAsciiWord = false;
      } else if (isAsciiWordChar) {
        if (!inAsciiWord) {
          n++;
          inAsciiWord = true;
        }
      } else {
        inAsciiWord = false;
      }
    }
    return n;
  }

  /// 辅助口径「含标点字符数」：String.length 去掉换行与空白。
  static int chars(String s) =>
      s.replaceAll(RegExp(r'\s'), '').length;

  /// 达标状态：按主口径与目标字数，给目录色标用。
  static String status(int words, int target) {
    if (words == 0) return '未开始';
    if (target <= 0) return '草稿';
    if (words >= (target * 0.9).ceil()) return '已完成';
    return '未达标';
  }
}

/// 兼容旧调用点：统一转发到 [WordCount.words]。
int countWords(String s) => WordCount.words(s);

/// 一次 AI 调用的用量与性能记录。token 数为「估算」，服务端返回 usage 时为精确值。
class UsageRecord {
  final String id;
  final DateTime at;
  final String providerName;
  final String model;
  final String scope; // kWbKinds 之一，或 'verify' / 'quick_create' / 'chat'
  final int inputTokens;
  final int outputTokens;
  final bool exact; // 是否来自服务端 usage
  final int? ttftMs;
  final int? elapsedMs;
  final double? tokensPerSecond;
  final String result; // ok / cancelled / error
  final String? error;
  /// 关联的 AI 面板会话 id，用于把用量对应回具体变更。
  final String? sessionId;

  UsageRecord({
    required this.id,
    required this.at,
    required this.providerName,
    required this.model,
    required this.scope,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.exact = false,
    this.ttftMs,
    this.elapsedMs,
    this.tokensPerSecond,
    this.result = 'ok',
    this.error,
    this.sessionId,
  });

  int get totalTokens => inputTokens + outputTokens;

  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at.toIso8601String(),
        'providerName': providerName,
        'model': model,
        'scope': scope,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
        'exact': exact,
        'ttftMs': ttftMs,
        'elapsedMs': elapsedMs,
        'tokensPerSecond': tokensPerSecond,
        'result': result,
        'error': error,
        'sessionId': sessionId,
      };

  factory UsageRecord.fromJson(Map<String, dynamic> j) => UsageRecord(
        id: (j['id'] ?? '').toString(),
        at: DateTime.tryParse((j['at'] ?? '').toString()) ?? DateTime.now(),
        providerName: (j['providerName'] ?? '').toString(),
        model: (j['model'] ?? '').toString(),
        scope: (j['scope'] ?? '').toString(),
        inputTokens: (j['inputTokens'] as num?)?.toInt() ?? 0,
        outputTokens: (j['outputTokens'] as num?)?.toInt() ?? 0,
        exact: j['exact'] == true,
        ttftMs: (j['ttftMs'] as num?)?.toInt(),
        elapsedMs: (j['elapsedMs'] as num?)?.toInt(),
        tokensPerSecond: (j['tokensPerSecond'] as num?)?.toDouble(),
        result: (j['result'] ?? 'ok').toString(),
        error: j['error']?.toString(),
        sessionId: j['sessionId']?.toString(),
      );
}

/// 作品：元信息 + 全部实体 + 变更历史 + AI 会话，整体落成一个目录。
class WbWork {
  final String id;
  String title;
  String author;
  String intro;
  String coverPath; // 相对作品目录的路径；空串 = 无封面
  String targetWords; // 预计全本字数（字符串，允许任意写法）
  String outlineTargetWords; // 大纲预计字数
  DateTime createdAt;
  DateTime updatedAt;

  final Map<String, WbEntity> entities;
  final List<ChangeSet> changes;
  final List<AiSession> aiSessions;
  /// 本作品所有 AI 调用的用量/性能记录（含核验、想法速成）。
  final List<UsageRecord> usages;
  /// 按作用域记忆的生成设置：scope → GenerationSettings.toJson()
  final Map<String, Map<String, dynamic>> settingsByScope;
  /// 置顶：左栏作品列表里排在前面，方便找常写的那本。
  bool pinned;

  // ---- 长篇写作：大纲树 / 状态卡 / 伏笔 / 术语 / 约束 / 编排 ----
  final List<OutlineNode> outlineNodes;
  final List<StateCard> stateCards;
  final List<Foreshadow> foreshadows;
  final List<GlossaryEntry> glossary;
  Map<String, dynamic> constraints;
  final Map<String, String> modelByScope; // 作用域 → 接入点 id（不填用当前）
  final List<Map<String, dynamic>> packetRecords; // 写作包留档（紧凑摘要）
  final List<Map<String, dynamic>> packetTemplates;
  int contextWindowTokens; // 模型上下文窗口
  int chapterWordTarget; // 单章目标字数

  // ---- 扩展：多大纲 / 资料库引用 / 人物关系 ----
  /// 当前正在编辑的大纲实体 id；旧数据缺省时取第一本 outline。
  String currentOutlineId;
  /// 资料库引用配置：{'enabled': bool, 'ids': [资料 id]}；不存资料正文。
  Map<String, dynamic> libraryRefs;
  /// 人物关系（单一数据源；人物卡 data 不存关系）。
  final List<CharacterRelation> relations;

  WbWork({
    required this.id,
    required this.title,
    this.author = '',
    this.intro = '',
    this.coverPath = '',
    this.targetWords = '',
    this.outlineTargetWords = '',
    this.pinned = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    Map<String, WbEntity>? entities,
    List<ChangeSet>? changes,
    List<AiSession>? aiSessions,
    List<UsageRecord>? usages,
    Map<String, Map<String, dynamic>>? settingsByScope,
    List<OutlineNode>? outlineNodes,
    List<StateCard>? stateCards,
    List<Foreshadow>? foreshadows,
    List<GlossaryEntry>? glossary,
    Map<String, dynamic>? constraints,
    Map<String, String>? modelByScope,
    List<Map<String, dynamic>>? packetRecords,
    List<Map<String, dynamic>>? packetTemplates,
    int? contextWindowTokens,
    int? chapterWordTarget,
    String? currentOutlineId,
    Map<String, dynamic>? libraryRefs,
    List<CharacterRelation>? relations,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        entities = entities ?? <String, WbEntity>{},
        changes = changes ?? <ChangeSet>[],
        aiSessions = aiSessions ?? <AiSession>[],
        usages = usages ?? <UsageRecord>[],
        settingsByScope = settingsByScope ?? <String, Map<String, dynamic>>{},
        outlineNodes = outlineNodes ?? <OutlineNode>[],
        stateCards = stateCards ?? <StateCard>[],
        foreshadows = foreshadows ?? <Foreshadow>[],
        glossary = glossary ?? <GlossaryEntry>[],
        constraints = constraints ?? <String, dynamic>{},
        modelByScope = modelByScope ?? <String, String>{},
        packetRecords = packetRecords ?? <Map<String, dynamic>>[],
        packetTemplates = packetTemplates ?? <Map<String, dynamic>>[],
        contextWindowTokens = contextWindowTokens ?? 32000,
        chapterWordTarget = chapterWordTarget ?? 3500,
        currentOutlineId = currentOutlineId ?? 'outline_main',
        libraryRefs = libraryRefs ?? <String, dynamic>{'enabled': false, 'ids': <String>[]},
        relations = relations ?? <CharacterRelation>[];

  int get totalTokens =>
      usages.fold<int>(0, (n, u) => n + u.totalTokens);

  WbEntity? entity(String kind, String id) {
    final e = entities[id];
    return (e != null && e.kind == kind) ? e : null;
  }

  /// 某类型的所有实体，按 order 再按更新时间排序。
  List<WbEntity> ofKind(String kind) {
    final list = entities.values.where((e) => e.kind == kind).toList()
      ..sort((a, b) {
        final c = a.order.compareTo(b.order);
        return c != 0 ? c : a.updatedAt.compareTo(b.updatedAt);
      });
    return list;
  }

  /// 单例实体（详情 / 大纲），不存在则创建空壳。
  /// 大纲已支持多本：这里的语义是「取当前大纲」，只读调用点天然兼容；
  /// 所有写入 / 切换 / 回退 / 联动都必须显式用 [currentOutline] 或 [outlineById]。
  WbEntity singleton(String kind) {
    if (kind == 'outline') return currentOutline();
    for (final e in entities.values) {
      if (e.kind == kind) return e;
    }
    final e = WbEntity(id: '${kind}_main', kind: kind);
    entities[e.id] = e;
    return e;
  }

  /// 所有大纲（按 order 再按更新时间）。
  List<WbEntity> outlineList() => ofKind('outline');

  WbEntity? outlineById(String id) {
    final e = entities[id];
    return (e != null && e.kind == 'outline') ? e : null;
  }

  /// 当前大纲：优先 currentOutlineId，不存在则第一本，再兜底 outline_main 空壳。
  WbEntity currentOutline() {
    final cur = outlineById(currentOutlineId);
    if (cur != null) return cur;
    final list = outlineList();
    if (list.isNotEmpty) {
      // 只修内存指针，不在这里写盘（由 store 的统一写入管线负责）
      currentOutlineId = list.first.id;
      return list.first;
    }
    return _ensureMainOutline();
  }

  WbEntity _ensureMainOutline() {
    final e = WbEntity(id: 'outline_main', kind: 'outline',
        data: <String, dynamic>{'大纲名': '总大纲', '大纲正文': ''});
    entities[e.id] = e;
    currentOutlineId = e.id;
    return e;
  }

  String outlineName(String id) {
    final e = outlineById(id);
    final n = (e?.data['大纲名'] ?? '').toString().trim();
    if (n.isNotEmpty) return n;
    return id == 'outline_main' ? '总大纲' : '大纲';
  }

  /// 按章选大纲：章节手动绑定 > 覆盖章节命中 > 当前大纲 > 第一本。
  WbEntity outlineForChapter(int chapterOrder, {WbEntity? chapter}) {
    if (chapter != null) {
      final bound = (chapter.data['引用大纲'] ?? '').toString();
      final e = outlineById(bound);
      if (e != null) return e;
    }
    for (final o in outlineList()) {
      final st = int.tryParse((o.data['起始章'] ?? '').toString().trim()) ?? 0;
      final en = int.tryParse((o.data['结束章'] ?? '').toString().trim()) ?? 0;
      if (st <= 0 || chapterOrder <= 0) continue;
      final hi = en <= 0 ? st : en;
      if (chapterOrder >= st && chapterOrder <= hi) return o;
    }
    return currentOutline();
  }

  bool get libraryEnabled => libraryRefs['enabled'] == true;

  List<String> get libraryIds => (libraryRefs['ids'] is List)
      ? (libraryRefs['ids'] as List).map((e) => e.toString()).toList()
      : <String>[];

  int get chapterCount => ofKind('chapter').length;
  int get characterCount => ofKind('character').length;

  /// 已有字数：全部章节按真实正文统计（见 [WbEntity.chapterWords]），不再采信 AI 自报字数。
  int get existingWords {
    var n = 0;
    for (final c in ofKind('chapter')) {
      n += c.chapterWords;
    }
    return n;
  }

  /// 预计全本字数的数值（未设或非法返回 0）。
  int get targetWordCount => int.tryParse(targetWords.trim()) ?? 0;

  /// 章节列表里真正有正文的条目数，用于展示章节完成度。
  /// 旧实现只要「字数」能解析成数字（含 '0'、或模型自报的假字数）就算有条目。
  int get chaptersWithText => ofKind('chapter')
      .where((c) => c.chapterWords > 0)
      .length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'intro': intro,
        'coverPath': coverPath,
        'targetWords': targetWords,
        'outlineTargetWords': outlineTargetWords,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'entities': entities.map((k, v) => MapEntry(k, v.toJson())),
        'changes': changes.map((e) => e.toJson()).toList(),
        'aiSessions': aiSessions.map((e) => e.toJson()).toList(),
        'usages': usages.map((e) => e.toJson()).toList(),
        'settingsByScope': settingsByScope,
        'pinned': pinned,
        'outlineNodes': OutlineNode.listToJson(outlineNodes),
        'stateCards': StateCard.listToJson(stateCards),
        'foreshadows': Foreshadow.listToJson(foreshadows),
        'glossary': GlossaryEntry.listToJson(glossary),
        'constraints': constraints,
        'modelByScope': modelByScope,
        'packetRecords': packetRecords,
        'packetTemplates': packetTemplates,
        'contextWindowTokens': contextWindowTokens,
        'chapterWordTarget': chapterWordTarget,
        'currentOutlineId': currentOutlineId,
        'libraryRefs': libraryRefs,
        'relations': relations.map((e) => e.toJson()).toList(),
      };

  factory WbWork.fromJson(Map<String, dynamic> j) => WbWork(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '未命名作品').toString(),
        author: (j['author'] ?? '').toString(),
        intro: (j['intro'] ?? '').toString(),
        coverPath: (j['coverPath'] ?? '').toString(),
        targetWords: (j['targetWords'] ?? '').toString(),
        outlineTargetWords: (j['outlineTargetWords'] ?? '').toString(),
        createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()) ??
            DateTime.now(),
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '').toString()) ??
            DateTime.now(),
        entities: (j['entities'] is Map)
            ? (j['entities'] as Map).map((k, v) => MapEntry(
                k.toString(), WbEntity.fromJson(Map<String, dynamic>.from(v as Map))))
            : <String, WbEntity>{},
        changes: (j['changes'] as List? ?? [])
            .whereType<Map>()
            .map((e) => ChangeSet.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        aiSessions: (j['aiSessions'] as List? ?? [])
            .whereType<Map>()
            .map((e) => AiSession.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        usages: (j['usages'] as List? ?? [])
            .whereType<Map>()
            .map((e) => UsageRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        settingsByScope: (j['settingsByScope'] is Map)
            ? (j['settingsByScope'] as Map).map((k, v) => MapEntry(
                k.toString(),
                v is Map
                    ? Map<String, dynamic>.from(v)
                    : <String, dynamic>{}))
            : <String, Map<String, dynamic>>{},
        pinned: j['pinned'] == true,
        outlineNodes: OutlineNode.listFrom(j['outlineNodes']),
        stateCards: StateCard.listFrom(j['stateCards']),
        foreshadows: Foreshadow.listFrom(j['foreshadows']),
        glossary: GlossaryEntry.listFrom(j['glossary']),
        constraints: (j['constraints'] is Map)
            ? Map<String, dynamic>.from(j['constraints'] as Map)
            : <String, dynamic>{},
        modelByScope: (j['modelByScope'] is Map)
            ? (j['modelByScope'] as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()))
            : <String, String>{},
        packetRecords: (j['packetRecords'] is List)
            ? (j['packetRecords'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[],
        packetTemplates: (j['packetTemplates'] is List)
            ? (j['packetTemplates'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[],
        contextWindowTokens:
            (j['contextWindowTokens'] as num?)?.toInt() ?? 32000,
        chapterWordTarget: (j['chapterWordTarget'] as num?)?.toInt() ?? 3500,
        currentOutlineId: (j['currentOutlineId'] ?? 'outline_main').toString(),
        libraryRefs: (j['libraryRefs'] is Map)
            ? Map<String, dynamic>.from(j['libraryRefs'] as Map)
            : <String, dynamic>{'enabled': false, 'ids': <String>[]},
        relations: CharacterRelation.listFrom(j['relations']),
      );
}
