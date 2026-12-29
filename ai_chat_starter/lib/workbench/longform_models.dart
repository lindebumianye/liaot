import 'dart:convert';

/// 长篇写作的数据模型。单独成文件，避免与 entities.dart 形成类型循环。

/// 大纲节点类型的中文显示名（数据层仍存英文值，界面与提示词统一显示中文）。
const Map<String, String> kOutlineKindNames = {
  'volume': '卷/部',
  'arc': '幕/弧',
  'chapter': '章纲',
  'scene': '场景/节拍',
};

String outlineKindName(String kind) => kOutlineKindNames[kind] ?? '章纲';

/// 写作包分节的带入等级：required 必带 / related 相关 / optional 可裁。
const Map<String, String> kPacketTierNames = {
  'required': '必带',
  'related': '相关',
  'optional': '可裁',
};

String packetTierName(String tier) => kPacketTierNames[tier] ?? tier;

// ---------------------------------------------------------------- 大纲树

/// 大纲节点：卷 → 幕 → 章纲 → 场景。
/// 几十万字细纲拆成节点后，写某一章只需带对应节点，不必带整份大纲。
class OutlineNode {
  final String id;
  String parentId;
  int order;
  String kind; // volume / arc / chapter / scene
  String title;
  String body; // 该节点的细纲全文
  String summary; // 约 200 字摘要，缓存复用
  int rangeStart; // 对应起始章序（0 = 未设）
  int rangeEnd; // 对应结束章序
  String status; // 未写 / 进行中 / 已写 / 已废弃
  /// 属于哪本大纲；空串 = 未归属/通用（旧数据原样保留）。
  String outlineId;
  int wordTarget;
  int version;
  final List<String> characterIds;
  final List<String> worldIds;
  final List<String> eventIds;
  final List<String> foreshadowIds;
  final List<String> dependsOn;

  OutlineNode({
    required this.id,
    this.parentId = '',
    this.order = 0,
    this.kind = 'chapter',
    this.title = '',
    this.body = '',
    this.summary = '',
    this.rangeStart = 0,
    this.rangeEnd = 0,
    this.status = '未写',
    this.outlineId = '',
    this.wordTarget = 0,
    this.version = 1,
    List<String>? characterIds,
    List<String>? worldIds,
    List<String>? eventIds,
    List<String>? foreshadowIds,
    List<String>? dependsOn,
  })  : characterIds = characterIds ?? <String>[],
        worldIds = worldIds ?? <String>[],
        eventIds = eventIds ?? <String>[],
        foreshadowIds = foreshadowIds ?? <String>[],
        dependsOn = dependsOn ?? <String>[];

  bool covers(int chapterOrder) {
    if (rangeStart <= 0) return false;
    final end = rangeEnd <= 0 ? rangeStart : rangeEnd;
    return chapterOrder >= rangeStart && chapterOrder <= end;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'parentId': parentId,
        'order': order,
        'kind': kind,
        'title': title,
        'body': body,
        'summary': summary,
        'rangeStart': rangeStart,
        'rangeEnd': rangeEnd,
        'status': status,
        'outlineId': outlineId,
        'wordTarget': wordTarget,
        'version': version,
        'characterIds': characterIds,
        'worldIds': worldIds,
        'eventIds': eventIds,
        'foreshadowIds': foreshadowIds,
        'dependsOn': dependsOn,
      };

  factory OutlineNode.fromJson(Map<String, dynamic> j) => OutlineNode(
        id: (j['id'] ?? '').toString(),
        parentId: (j['parentId'] ?? '').toString(),
        order: (j['order'] as num?)?.toInt() ?? 0,
        kind: (j['kind'] ?? 'chapter').toString(),
        title: (j['title'] ?? '').toString(),
        body: (j['body'] ?? '').toString(),
        summary: (j['summary'] ?? '').toString(),
        rangeStart: (j['rangeStart'] as num?)?.toInt() ?? 0,
        rangeEnd: (j['rangeEnd'] as num?)?.toInt() ?? 0,
        status: (j['status'] ?? '未写').toString(),
        outlineId: (j['outlineId'] ?? '').toString(),
        wordTarget: (j['wordTarget'] as num?)?.toInt() ?? 0,
        version: (j['version'] as num?)?.toInt() ?? 1,
        characterIds: _strList(j['characterIds']),
        worldIds: _strList(j['worldIds']),
        eventIds: _strList(j['eventIds']),
        foreshadowIds: _strList(j['foreshadowIds']),
        dependsOn: _strList(j['dependsOn']),
      );

  static List<OutlineNode> listFrom(dynamic raw) => (raw is List)
      ? raw.whereType<Map>().map((e) => OutlineNode.fromJson(Map<String, dynamic>.from(e))).toList()
      : <OutlineNode>[];

  static List<Map<String, dynamic>> listToJson(List<OutlineNode> l) =>
      l.map((e) => e.toJson()).toList();
}

List<String> _strList(dynamic raw) =>
    (raw is List) ? raw.map((e) => e.toString()).toList() : <String>[];

// ---------------------------------------------------------------- 章末状态卡

/// 章末状态快照：百万字压成每章一张卡，写第 N 章只带第 N-1 张，不回读全部正文。
class StateCard {
  final String chapterId;
  final String id;
  DateTime at;
  String point; // 时间点 / 地点 / 视角人物
  String body; // 结构化摘要正文（约 300-800 字）
  final List<String> foreshadowAdded;
  final List<String> foreshadowResolved;
  String nextHint;
  bool aiGenerated;

  StateCard({
    required this.chapterId,
    String? id,
    DateTime? at,
    this.point = '',
    this.body = '',
    List<String>? foreshadowAdded,
    List<String>? foreshadowResolved,
    this.nextHint = '',
    this.aiGenerated = false,
  })  : id = id ?? chapterId,
        at = at ?? DateTime.now(),
        foreshadowAdded = foreshadowAdded ?? <String>[],
        foreshadowResolved = foreshadowResolved ?? <String>[];

  String toPromptText() => (point.trim().isEmpty ? '' : '【时点/地点/视角】$point\n') +
      body +
      (nextHint.trim().isEmpty ? '' : '\n【下一章接续提示】$nextHint');

  Map<String, dynamic> toJson() => {
        'chapterId': chapterId,
        'id': id,
        'at': at.toIso8601String(),
        'point': point,
        'body': body,
        'foreshadowAdded': foreshadowAdded,
        'foreshadowResolved': foreshadowResolved,
        'nextHint': nextHint,
        'aiGenerated': aiGenerated,
      };

  factory StateCard.fromJson(Map<String, dynamic> j) => StateCard(
        chapterId: (j['chapterId'] ?? '').toString(),
        id: (j['id'] ?? '').toString(),
        at: DateTime.tryParse((j['at'] ?? '').toString()) ?? DateTime.now(),
        point: (j['point'] ?? '').toString(),
        body: (j['body'] ?? '').toString(),
        foreshadowAdded: _strList(j['foreshadowAdded']),
        foreshadowResolved: _strList(j['foreshadowResolved']),
        nextHint: (j['nextHint'] ?? '').toString(),
        aiGenerated: j['aiGenerated'] == true,
      );

  static List<StateCard> listFrom(dynamic raw) => (raw is List)
      ? raw.whereType<Map>().map((e) => StateCard.fromJson(Map<String, dynamic>.from(e))).toList()
      : <StateCard>[];

  static List<Map<String, dynamic>> listToJson(List<StateCard> l) =>
      l.map((e) => e.toJson()).toList();
}

// ---------------------------------------------------------------- 伏笔 / 术语 / 约束

class Foreshadow {
  final String id;
  String title;
  String plantedChapter;
  String expectRange; // 预计回收范围，如 '第 300-320 章'
  String status; // 已埋 / 待回收 / 已回收 / 已废弃
  String note;
  String resolvedChapter; // 实际回收章，可空
  String updatedAt; // ISO 时间，可空
  final List<String> nodeIds;

  Foreshadow({
    required this.id,
    this.title = '',
    this.plantedChapter = '',
    this.expectRange = '',
    this.status = '已埋',
    this.note = '',
    this.resolvedChapter = '',
    this.updatedAt = '',
    List<String>? nodeIds,
  }) : nodeIds = nodeIds ?? <String>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'plantedChapter': plantedChapter,
        'expectRange': expectRange,
        'status': status,
        'note': note,
        'resolvedChapter': resolvedChapter,
        'updatedAt': updatedAt,
        'nodeIds': nodeIds,
      };

  factory Foreshadow.fromJson(Map<String, dynamic> j) => Foreshadow(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        plantedChapter: (j['plantedChapter'] ?? '').toString(),
        expectRange: (j['expectRange'] ?? '').toString(),
        status: (j['status'] ?? '已埋').toString(),
        note: (j['note'] ?? '').toString(),
        resolvedChapter: (j['resolvedChapter'] ?? '').toString(),
        updatedAt: (j['updatedAt'] ?? '').toString(),
        nodeIds: _strList(j['nodeIds']),
      );

  static List<Foreshadow> listFrom(dynamic raw) => (raw is List)
      ? raw.whereType<Map>().map((e) => Foreshadow.fromJson(Map<String, dynamic>.from(e))).toList()
      : <Foreshadow>[];

  static List<Map<String, dynamic>> listToJson(List<Foreshadow> l) =>
      l.map((e) => e.toJson()).toList();
}

class GlossaryEntry {
  final String id;
  String term;
  String category; // 人名 / 地名 / 功法 / 等级 / 组织 / 其它
  String meaning;
  final List<String> aliases;

  GlossaryEntry({
    required this.id,
    this.term = '',
    this.category = '其它',
    this.meaning = '',
    List<String>? aliases,
  }) : aliases = aliases ?? <String>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'term': term,
        'category': category,
        'meaning': meaning,
        'aliases': aliases,
      };

  factory GlossaryEntry.fromJson(Map<String, dynamic> j) => GlossaryEntry(
        id: (j['id'] ?? '').toString(),
        term: (j['term'] ?? '').toString(),
        category: (j['category'] ?? '其它').toString(),
        meaning: (j['meaning'] ?? '').toString(),
        aliases: _strList(j['aliases']),
      );

  static List<GlossaryEntry> listFrom(dynamic raw) => (raw is List)
      ? raw.whereType<Map>().map((e) => GlossaryEntry.fromJson(Map<String, dynamic>.from(e))).toList()
      : <GlossaryEntry>[];

  static List<Map<String, dynamic>> listToJson(List<GlossaryEntry> l) =>
      l.map((e) => e.toJson()).toList();
}

/// 作品级硬约束：写进 prompt，不依赖模型自觉。
class WorkConstraints {
  WorkConstraints(); // factory from() 已定义，需显式补默认无参构造

  String person = '第三人称';
  String view = '主角视角';
  String tense = '过去叙事';
  String style = '';
  String taboos = '';
  String structureHint = '';
  int chapterWordMin = 3000;
  int chapterWordMax = 4000;
  bool forbidNewSetting = true;
  bool forbidOutlineEdit = true;
  bool forbidSpoiler = true;

  Map<String, dynamic> toJson() => {
        'person': person,
        'view': view,
        'tense': tense,
        'style': style,
        'taboos': taboos,
        'structureHint': structureHint,
        'chapterWordMin': chapterWordMin,
        'chapterWordMax': chapterWordMax,
        'forbidNewSetting': forbidNewSetting,
        'forbidOutlineEdit': forbidOutlineEdit,
        'forbidSpoiler': forbidSpoiler,
      };

  factory WorkConstraints.from(Map<String, dynamic> j) => WorkConstraints()
    ..person = (j['person'] ?? '第三人称').toString()
    ..view = (j['view'] ?? '主角视角').toString()
    ..tense = (j['tense'] ?? '过去叙事').toString()
    ..style = (j['style'] ?? '').toString()
    ..taboos = (j['taboos'] ?? '').toString()
    ..structureHint = (j['structureHint'] ?? '').toString()
    ..chapterWordMin = (j['chapterWordMin'] as num?)?.toInt() ?? 3000
    ..chapterWordMax = (j['chapterWordMax'] as num?)?.toInt() ?? 4000
    ..forbidNewSetting = j['forbidNewSetting'] != false
    ..forbidOutlineEdit = j['forbidOutlineEdit'] != false
    ..forbidSpoiler = j['forbidSpoiler'] != false;

  String toPromptText() {
    final b = StringBuffer()
      ..writeln('人称：$person｜视角：$view｜时态：$tense')
      ..writeln('单章字数：$chapterWordMin–$chapterWordMax 字（按中文每字 1 词口径）');
    if (style.trim().isNotEmpty) b.writeln('文风：${style.trim()}');
    if (taboos.trim().isNotEmpty) b.writeln('忌讳/禁止：${taboos.trim()}');
    if (structureHint.trim().isNotEmpty) b.writeln('章节结构习惯：${structureHint.trim()}');
    if (forbidNewSetting) b.writeln('不得引入未列出的设定、人物、地名、功法、等级。');
    if (forbidOutlineEdit) {
      b.writeln('不得修改大纲与设定；若确需修改，只在回复里列「建议变更」，由使用者确认后另行处理。');
    }
    if (forbidSpoiler) b.writeln('不得提前使用后期节点内容、不得提及尚未生效的人物状态。');
    return b.toString();
  }
}

// ---------------------------------------------------------------- 写作包

/// 写作包分节。tier：required 必带 / related 相关 / optional 可裁。
class PacketSection {
  final String id;
  final String title;
  final String kind;
  final String tier;
  String text;
  bool enabled;
  final List<String> refIds;

  PacketSection({
    required this.id,
    required this.title,
    required this.kind,
    required this.tier,
    this.text = '',
    this.enabled = true,
    List<String>? refIds,
  }) : refIds = refIds ?? <String>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'kind': kind,
        'tier': tier,
        'text': text,
        'enabled': enabled,
        'refIds': refIds,
      };

  factory PacketSection.fromJson(Map<String, dynamic> j) => PacketSection(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        kind: (j['kind'] ?? '').toString(),
        tier: (j['tier'] ?? 'related').toString(),
        text: (j['text'] ?? '').toString(),
        enabled: j['enabled'] != false,
        refIds: _strList(j['refIds']),
      );
}

/// 一次章节生成的「上下文写作包」：软件层决定 AI 必读哪些资料。
class ChapterPacket {
  final String id;
  final String workId;
  final DateTime at;
  int chapterOrder;
  String instruction;
  String style;
  final List<PacketSection> sections;
  String hardConstraints;
  int inputBudgetTokens;
  int outputBudgetTokens;
  int estimatedInputTokens;
  /// 本章目标字数：写进 prompt 的硬约束，并由生成流程做达标校验。
  int wordTarget;
  final List<String> droppedTitles;
  String note;
  /// 本章写作包引用的是哪本大纲（多大纲留档；旧写作包为空串）。
  final String outlineId;
  final String outlineName;

  ChapterPacket({
    required this.id,
    required this.workId,
    DateTime? at,
    this.chapterOrder = 1,
    this.instruction = '',
    this.style = '',
    List<PacketSection>? sections,
    this.hardConstraints = '',
    this.inputBudgetTokens = 0,
    this.outputBudgetTokens = 0,
    this.estimatedInputTokens = 0,
    this.wordTarget = 3500,
    List<String>? droppedTitles,
    this.note = '',
    this.outlineId = '',
    this.outlineName = '',
  })  : at = at ?? DateTime.now(),
        sections = sections ?? <PacketSection>[],
        droppedTitles = droppedTitles ?? <String>[];

  List<PacketSection> get enabled => sections.where((s) => s.enabled).toList();

  /// 必读清单：写进 prompt 的硬约束声明。
  String get mustReadDeclaration {
    final ids = <String>[];
    for (final s in enabled) {
      for (final r in s.refIds) {
        if (!ids.contains(r)) ids.add(r);
      }
    }
    return ids.isEmpty ? '（本次无额外资料，仅按使用者指令与作品约束写作）' : ids.join('、');
  }

  String toPrompt({String? extraTask}) {
    final b = StringBuffer()
      ..writeln('你是这款 AI 写作辅助软件内的章节写作助手。')
      ..writeln('以下是软件为你准备的上下文写作包（版本 ${id.substring(0, id.length > 8 ? 8 : id.length)}），'
          '这些资料是本次唯一事实依据。')
      ..writeln('')
      ..writeln('════ 必读清单 ════')
      ..writeln(mustReadDeclaration)
      ..writeln('事实优先级：状态卡 > 大纲节点 > 设定/人物卡 > 前情片段；冲突时以状态卡为准并在回复里指出。')
      ..writeln('')
      ..writeln('════ 作品级硬约束 ════')
      ..write(hardConstraints)
      ..writeln('');
    for (final s in enabled) {
      b.writeln('════ ${s.title} ════');
      b.writeln(s.text.trim().isEmpty ? '（无内容）' : s.text.trim());
      b.writeln('');
    }
    if (style.trim().isNotEmpty) b.writeln('本次文风补充要求：${style.trim()}\n');
    if (wordTarget > 0) {
      final floor = (wordTarget * 0.9).ceil();
      b.writeln('════ 章节字数硬约束 ════');
      b.writeln('本章正文必须达到约 $wordTarget 字（口径：中文每字 1 词、英文连续单词 1 词、'
          '标点与空白不计），不得低于 $floor 字；低于下限视为本次任务未完成。');
      b.writeln('不要靠重复、灌水、拖长对话凑字数，只按章纲与设定自然展开。');
      b.writeln('');
    }
    b.writeln('════ 本次任务 ════');
    b.writeln(extraTask ?? instruction);
    b.writeln('');
    b.writeln('只输出正文纯文本，不要输出 JSON、标题包裹、说明或 Markdown 代码块。'
        '必须接上章结尾状态，不得重置已发生事件。');
    return b.toString();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workId': workId,
        'at': at.toIso8601String(),
        'chapterOrder': chapterOrder,
        'instruction': instruction,
        'style': style,
        'sections': sections.map((e) => e.toJson()).toList(),
        'hardConstraints': hardConstraints,
        'inputBudgetTokens': inputBudgetTokens,
        'outputBudgetTokens': outputBudgetTokens,
        'estimatedInputTokens': estimatedInputTokens,
        'wordTarget': wordTarget,
        'droppedTitles': droppedTitles,
        'note': note,
        'outlineId': outlineId,
        'outlineName': outlineName,
      };

  factory ChapterPacket.fromJson(Map<String, dynamic> j) => ChapterPacket(
        id: (j['id'] ?? '').toString(),
        workId: (j['workId'] ?? '').toString(),
        at: DateTime.tryParse((j['at'] ?? '').toString()) ?? DateTime.now(),
        chapterOrder: (j['chapterOrder'] as num?)?.toInt() ?? 1,
        instruction: (j['instruction'] ?? '').toString(),
        style: (j['style'] ?? '').toString(),
        sections: (j['sections'] is List)
            ? (j['sections'] as List)
                .whereType<Map>()
                .map((e) => PacketSection.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : <PacketSection>[],
        hardConstraints: (j['hardConstraints'] ?? '').toString(),
        inputBudgetTokens: (j['inputBudgetTokens'] as num?)?.toInt() ?? 0,
        outputBudgetTokens: (j['outputBudgetTokens'] as num?)?.toInt() ?? 0,
        estimatedInputTokens: (j['estimatedInputTokens'] as num?)?.toInt() ?? 0,
        wordTarget: (j['wordTarget'] as num?)?.toInt() ?? 3500,
        droppedTitles: _strList(j['droppedTitles']),
        note: (j['note'] ?? '').toString(),
        outlineId: (j['outlineId'] ?? '').toString(),
        outlineName: (j['outlineName'] ?? '').toString(),
      );

  /// 留档用：紧凑摘要，不重复存全文。
  Map<String, dynamic> toRecord() => {
        'id': id,
        'at': at.toIso8601String(),
        'chapterOrder': chapterOrder,
        'sections': enabled.map((s) => s.title).toList(),
        'refIds': enabled.expand((s) => s.refIds).toList(),
        'estimatedInputTokens': estimatedInputTokens,
        'wordTarget': wordTarget,
        'droppedTitles': droppedTitles,
      };

  String encode() => jsonEncode(toJson());
}
