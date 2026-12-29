import 'dart:convert';
import 'entities.dart';
import 'context_pack.dart';
import 'library_store.dart';
import 'workbench_store.dart';

/// AI 写作通道：模型不返回整本正文覆盖，只返回按实体 id 的结构化操作。
/// App 先做 schema 校验，再逐条走统一写入管线（自动有快照 / ChangeSet / 回退）。
class WbOp {
  final String op; // set / add / update / delete / set_work
  final String kind;
  final String? id;
  final Map<String, dynamic> data;

  WbOp({required this.op, this.kind = '', this.id, Map<String, dynamic>? data})
      : data = data ?? <String, dynamic>{};

  factory WbOp.fromJson(Map<String, dynamic> j) => WbOp(
        op: (j['op'] ?? '').toString(),
        kind: (j['kind'] ?? '').toString(),
        id: j['id']?.toString(),
        data: j['data'] is Map
            ? Map<String, dynamic>.from(j['data'] as Map)
            : <String, dynamic>{},
      );
}

class WbPatch {
  final String reply;
  final List<WbOp> ops;
  /// 模型压根没给 JSON、而是一整段正文时的兜底内容。
  final String plainText;
  /// 是否经过「截断修复」；界面要明确告诉使用者，不假装原样成功。
  final bool repaired;
  WbPatch(
      {this.reply = '',
      this.ops = const [],
      this.plainText = '',
      this.repaired = false});

  static const _allowed = {'set', 'add', 'update', 'delete', 'set_work'};

  /// 所有进入写入管线的 ops 都必须过这道校验（核验的「应用修复」也走这里）。
  /// 非法 op / 未知 kind / 缺 id 的操作直接丢弃，不落盘。
  static List<WbOp> sanitize(Iterable<WbOp> raw) {
    final ops = <WbOp>[];
    for (final o in raw) {
      if (!_allowed.contains(o.op)) continue;
      if (o.op == 'set_work') {
        ops.add(o);
        continue;
      }
      if (!kWbKinds.contains(o.kind)) continue;
      if ((o.op == 'set' || o.op == 'update' || o.op == 'delete') &&
          (o.id == null || o.id!.isEmpty)) {
        continue;
      }
      // 详情与大纲是每作品的单例实体，AI / 核验修复不得删除（删了等于清空基线）
      if (o.op == 'delete' &&
          (o.kind == 'detail' || o.kind == 'outline')) continue;
      // 多大纲：允许任意已存在的 outline 实体 id（统一要求 id 非空），
      // 但依旧不允许 AI 删除大纲（删大纲要走大纲页的 store.deleteOutline，可回退）。
      if (o.kind == 'outline' &&
          (o.op == 'set' || o.op == 'update') &&
          (o.id == null || o.id!.isEmpty)) continue;
      ops.add(o);
    }
    return ops;
  }

  /// 与 [fromText] 共用同一套校验，供核验修复等「已有 ops 对象」场景使用。
  factory WbPatch.validated(List<WbOp> ops, {String reply = ''}) =>
      WbPatch(reply: reply, ops: WbPatch.sanitize(ops));

  /// 三层降级：正常解析 → 截断修复（丢掉最后一条残缺 op）→ 裸正文兜底。
  /// 绝不让一次坏 JSON 把整次调用变成「生成失败」。
  factory WbPatch.fromText(String raw) {
    final text = _stripFence(raw);
    Object? decoded;
    var repaired = false;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      repaired = true;
      final fixed = _repairJson(text);
      if (fixed != null) {
        try {
          decoded = jsonDecode(fixed);
        } catch (_) {
          decoded = null;
        }
      }
    }
    if (decoded is! Map) {
      // 明显是一段小说正文（长中文、没有 ops 结构）才当正文兜底；
      // 半截 JSON 残渣绝不写进作品。
      final plain = _extractPlainProse(raw);
      return WbPatch(plainText: plain, repaired: repaired);
    }
    final reply = (decoded['reply'] ?? '').toString();
    final opsJson = decoded['ops'];
    if (opsJson is! List) {
      return WbPatch(
          reply: reply,
          plainText: _extractPlainProse(raw),
          repaired: repaired);
    }
    final rawOps = opsJson
        .whereType<Map>()
        .map((e) => WbOp.fromJson(Map<String, dynamic>.from(e)));
    return WbPatch(
        reply: reply, ops: WbPatch.sanitize(rawOps), repaired: repaired);
  }

  /// 从「解释 + 半截 JSON + 正文」的混合回复里抽出可用的中文正文段。
  /// 只保留中文占比高、且不含 JSON 结构字符的行，避免把残渣写进作品。
  static String _extractPlainProse(String raw) {
    final kept = <String>[];
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t.length < 8) continue;
      if (t.contains('\"') || t.contains('\\') || t.startsWith('```')) continue;
      if (t.contains('"ops"') || t.contains('"reply"') || t.contains('"op"')) continue;
      final cjk = RegExp(r'[\u3400-\u9fff]').allMatches(t).length;
      if (cjk < 6 || cjk / t.length < 0.45) continue;
      kept.add(t);
    }
    final out = kept.join('\n').trim();
    return out.length >= 200 ? out : '';
  }

  /// 从残缺 JSON 里捞出完整的 op 对象重组成合法 JSON；
  /// 未闭合的长字符串（模型把正文塞进 JSON 值时最常见）直接丢弃那一条。
  static String? _repairJson(String s) {
    final opsIdx = s.indexOf('"ops"');
    if (opsIdx < 0) return null;
    final arrStart = s.indexOf('[', opsIdx);
    if (arrStart < 0) return null;
    var reply = '';
    final rm = RegExp(r'"reply"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(s);
    if (rm != null) reply = rm.group(1)!; // 保留转义，重新嵌回去是安全的
    final objs = <String>[];
    var i = arrStart + 1;
    while (i < s.length) {
      while (i < s.length && (s.codeUnitAt(i) <= 32 || s[i] == ',')) i++;
      if (i >= s.length || s[i] == ']') break;
      if (s[i] != '{') break;
      final end = _balancedEnd(s, i);
      if (end == null) break; // 最后一条残缺 op 丢掉
      final piece = s.substring(i, end + 1);
      try {
        final d = jsonDecode(piece);
        if (d is Map) objs.add(piece);
      } catch (_) {
        break;
      }
      i = end + 1;
    }
    if (objs.isEmpty) return null;
    return '{"reply":"$reply","ops":[${objs.join(',')}]}';
  }

  /// 找到从 start 起第一个完整闭合的 {...}（字符串感知）。
  static int? _balancedEnd(String s, int start) {
    var depth = 0;
    var inStr = false;
    var esc = false;
    for (var i = start; i < s.length; i++) {
      final c = s[i];
      if (inStr) {
        if (esc) {
          esc = false;
          continue;
        }
        if (c == '\\') {
          esc = true;
          continue;
        }
        if (c == '"') inStr = false;
        continue;
      }
      if (c == '"') {
        inStr = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return null;
  }

  static String _stripFence(String raw) {
    var s = raw.trim();
    final block = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false);
    final m = block.firstMatch(s);
    if (m != null) return (m.group(1) ?? '').trim();
    final open = RegExp(r'```(?:json)?\s*', caseSensitive: false).firstMatch(s);
    if (open != null) s = s.substring(open.end).trim();
    final a = s.indexOf('{');
    final b = s.lastIndexOf('}');
    if (a >= 0 && b > a) return s.substring(a, b + 1);
    return s;
  }
}

/// 把已校验的 ops 逐条落到作品上。任何一条非法都不会污染数据（跳过而非抛错），
/// 返回本次产生的 ChangeSet，供 AI 面板显示对比与回退。
Future<List<ChangeSet>> applyWbPatch(
  WorkbenchStore store,
  WbWork work,
  WbPatch patch, {
  String? sessionId,
}) async {
  final out = <ChangeSet>[];
  for (final op in patch.ops) {
    if (op.op == 'set_work') {
      final d = op.data;
      final cs = await store.updateWorkMeta(
        work,
        title: d['作品名']?.toString(),
        author: d['作家名']?.toString(),
        intro: d['简介']?.toString(),
        targetWords: d['预计全本字数']?.toString(),
        outlineTargetWords: d['大纲预计字数']?.toString(),
        source: 'ai',
        summary: 'AI 修改作品信息',
        aiSessionId: sessionId,
      );
      if (cs != null) out.add(cs);
      continue;
    }

    final existing = op.id == null ? null : work.entities[op.id];
    // 章节正文一律走 chapters/ 独立文件，绝不回流进 work.json / ChangeSet
    final isChapterWrite = op.kind == 'chapter' &&
        (op.op == 'set' || op.op == 'add' || op.op == 'update');
    final cleanData = Map<String, dynamic>.from(op.data);
    String? longBody;
    if (isChapterWrite) {
      // 「正文」只要有这个键就拿走，不论长短：短正文若留在 data 里，readBody 会继续
      // 优先读旧「正文文件」，AI 写的新短正文在编辑器里就「看不见」。
      if (cleanData.containsKey('正文')) {
        longBody = (cleanData.remove('正文') ?? '').toString();
      } else {
        longBody = extractLongBodyFromData(cleanData);
      }
      // 模型自报的「字数」不可信（常见百字正文写 2000），删掉后由本地按实际正文重算
      cleanData.remove('字数');
    }
    // id 只算一次：写入管线会校验 after['id'] == entityId，两次生成会静默丢掉 add
    final String entityId = (op.id != null && op.id!.isNotEmpty)
        ? op.id!
        : '${op.kind}_${DateTime.now().microsecondsSinceEpoch}';
    Map<String, dynamic>? after;
    switch (op.op) {
      case 'set':
      case 'add':
        final id = entityId;
        final base = (existing != null && existing.kind == op.kind)
            ? existing.copy().toJson()
            : <String, dynamic>{
                'id': id,
                'kind': op.kind,
                'data': <String, dynamic>{},
                'order': work.ofKind(op.kind).length,
                'updatedAt': DateTime.now().toIso8601String(),
              };
        if (op.op == 'set') {
          final replaced = Map<String, dynamic>.from(cleanData);
          // 模型「重写」章节却只给了章节名/状态、没给正文时，保住原正文引用，
          // 否则 set 的整体替换会把「正文文件」清掉，整章正文直接消失。
          if (isChapterWrite &&
              !op.data.containsKey('正文') &&
              longBody == null &&
              existing != null &&
              existing.kind == 'chapter') {
            for (final k in const ['正文文件', '字数', '摘要', '正文']) {
              if (existing.data.containsKey(k)) replaced[k] = existing.data[k];
            }
          }
          base['data'] = replaced;
        } else {
          final merged = Map<String, dynamic>.from(base['data'] as Map? ?? {});
          merged.addAll(cleanData);
          base['data'] = merged;
        }
        after = base;
        break;
      case 'update':
        if (existing == null || existing.kind != op.kind) continue;
        final base = existing.copy().toJson();
        final merged = Map<String, dynamic>.from(base['data'] as Map? ?? {});
        merged.addAll(cleanData);
        base['data'] = merged;
        after = base;
        break;
      case 'delete':
        if (existing == null || existing.kind != op.kind) continue;
        after = null;
        break;
      default:
        continue;
    }

    // 章节没带新正文时，也按现有真实正文重算「字数」，顺手把模型自报的假字数改对
    if (isChapterWrite && after != null) {
      final d = Map<String, dynamic>.from(after['data'] as Map? ?? {});
      if (longBody == null) {
        d['字数'] = '${existing != null && existing.kind == 'chapter' ? existing.chapterWords : 0}';
      }
      after['data'] = d;
    }

    final cs = await store.applyEntityChange(
      work,
      scope: op.kind,
      entityId: entityId,
      after: after,
      source: 'ai',
      summary: 'AI ${_opName(op.op)} ${kWbKindNames[op.kind] ?? op.kind}',
      aiSessionId: sessionId,
    );
    if (cs != null) out.add(cs);
    if (longBody != null) {
      final e = work.entities[entityId];
      if (e != null && e.kind == 'chapter') {
        await store.writeChapterBody(work, e, longBody,
            summary: 'AI 写入章节正文（${WordCount.words(longBody)} 字，已存独立文件）',
            source: 'ai');
      }
    }
  }
  return out;
}

String _opName(String op) => switch (op) {
      'add' => '新建',
      'delete' => '删除',
      'set' => '重写',
      'update' => '修改',
      _ => '修改',
    };

/// 生成「修改前后对比」文本：逐字段列出差异，长文本截断显示。
String diffOf(ChangeSet c) {
  final b = c.before?['data'] is Map
      ? Map<String, dynamic>.from(c.before!['data'] as Map)
      : <String, dynamic>{};
  final a = c.after['data'] is Map
      ? Map<String, dynamic>.from(c.after['data'] as Map)
      : <String, dynamic>{};
  if (c.scope == 'work') {
    final before = c.before ?? <String, dynamic>{};
    final after = c.after;
    final keys = <String>{...before.keys, ...after.keys}..remove('entities');
    final lines = <String>[];
    for (final k in keys) {
      final x = before[k]?.toString() ?? '（空）';
      final y = after[k]?.toString() ?? '（空）';
      if (x == y) continue;
      lines.add('· $k：$x  →  $y');
    }
    return lines.isEmpty ? '（作品信息无可见变化）' : lines.join('\n');
  }
  final keys = <String>{...b.keys, ...a.keys};
  final lines = <String>[];
  for (final k in keys) {
    final x = b[k];
    final y = a[k];
    if (x == null && y == null) continue;
    if (x == null) {
      lines.add('· ＋ $k：${_clip(y.toString())}');
    } else if (y == null) {
      lines.add('· － $k：原为 ${_clip(x.toString())}');
    } else if (x.toString() != y.toString()) {
      lines.add('· ✎ $k：${_clip(x.toString())}  →  ${_clip(y.toString())}');
    }
  }
  if (lines.isEmpty) {
    return c.before == null ? '新建一条${kWbKindNames[c.scope] ?? c.scope}' : '（无字段变化）';
  }
  return lines.join('\n');
}

String _clip(String s) {
  final one = s.replaceAll('\n', ' ');
  return one.length <= 120 ? one : '${one.substring(0, 120)}…';
}

/// 把分节正文截到 [max] 字（保留段落换行，与差异摘要用的 `_clip` 区分）。
String _cap(String s, int max) => s.length <= max ? s : '${s.substring(0, max)}…';

/// 发给模型的写作通道说明（按作用域裁剪）。
String buildWritingPrompt({
  required WbWork work,
  required String scope,
  required String userInstruction,
  String? style,
  String? outlineId,
  List<LibraryHit> libraryHits = const [],
}) {
  final buf = StringBuffer()
    ..writeln('你是这款 AI 写作辅助软件内的写作助手。使用者会针对当前作品的「${kWbKindNames[scope] ?? scope}」提出修改或创作要求。')
    ..writeln('只输出一个 JSON 对象，不要输出其它文字、不要使用 Markdown 代码块以外的叙述。格式：')
    ..writeln('{"reply":"给使用者的一句话说明","ops":[...]}')
    ..writeln('ops 可用操作：')
    ..writeln('- {"op":"set","kind":"类型","id":"实体id","data":{...}} 用 data 整体替换该实体字段')
    ..writeln('- {"op":"update","kind":"类型","id":"实体id","data":{...}} 合并修改指定字段')
    ..writeln('- {"op":"add","kind":"类型","data":{...}} 新建实体（可不填 id）')
    ..writeln('- {"op":"delete","kind":"类型","id":"实体id"} 删除实体')
    ..writeln('- {"op":"set_work","data":{"作品名":"...","作家名":"...","简介":"...","预计全本字数":"...","大纲预计字数":"..."}} 修改作品信息')
    ..writeln('kind 只能是：${kWbKinds.join(' / ')}')
    ..writeln('字段完全自由，可以任意新增键；但请优先使用以下约定键名，便于筛选与核验：');
  kWbStandardKeys.forEach((k, v) => buf.writeln('  $k：${v.join('、')}'));
  if (style != null && style.trim().isNotEmpty) {
    buf.writeln('本次文风要求：${style.trim()}');
  }
  buf
    ..writeln('')
    ..writeln('【当前作品】${work.title}｜作者：${work.author.isEmpty ? '未填' : work.author}｜简介：${work.intro.isEmpty ? '未填' : work.intro}｜预计全本字数：${work.targetWords.isEmpty ? '未填' : work.targetWords}｜大纲预计字数：${work.outlineTargetWords.isEmpty ? '未填' : work.outlineTargetWords}')
    ..writeln('【当前作用域 ${kWbKindNames[scope] ?? scope} 的现有内容】');
  final curOutlineId = (outlineId != null && work.outlineById(outlineId) != null)
      ? outlineId
      : work.currentOutline().id;
  final list = scope == 'detail'
      ? [work.singleton('detail')]
      : scope == 'outline'
          ? [work.outlineById(curOutlineId) ?? work.currentOutline()]
          : work.ofKind(scope);
  // 检索补充内容：正在改的这本大纲 / 正在看的实体本身。指令多半是「扩写一下」
  // 这类通用话，不带这些内容进去检索会 0 命中，相关设定就一条都带不上。
  final hintSrc = scope == 'detail'
      ? work.intro
      : (scope == 'outline'
          ? (list.first.data['大纲正文'] ?? '').toString()
          : list
              .map((e) => '${e.title} ${e.data.entries.map((x) => '${x.key}:${x.value}').join(' ')}')
              .join('\n'));
  final queryHint =
      hintSrc.length > 4000 ? hintSrc.substring(0, 4000) : hintSrc;
  if (scope == 'outline') {
    buf.writeln('正在改的大纲 id=$curOutlineId，名称《${work.outlineName(curOutlineId)}》；'
        'ops 里涉及 outline 的 id 必须填这个值，不要写死 outline_main。');
    final others = work.outlineList().where((e) => e.id != curOutlineId).toList();
    if (others.isNotEmpty) {
      buf.writeln('其它大纲仅作标题参考（不列正文、不要修改）：'
          '${others.map((e) => work.outlineName(e.id)).join('、')}');
    }
  }
  if (list.isEmpty) {
    buf.writeln('（暂无内容）');
  } else {
    for (final e in list) {
      buf.writeln('实体 id=${e.id} 字段=${jsonEncode(e.data)}');
    }
  }
  buf
    ..writeln('')
    ..writeln('【相关设定摘要，避免与全书冲突】');
  // M5：由统一编排器按检索得分 top-K + 预算裁剪替代「每类前 30 条无筛选」
  final pack = ContextPackBuilder.build(
    ContextRequest(
      work: work,
      scope: scope,
      instruction: userInstruction,
      queryHint: queryHint,
      outlineId: curOutlineId,
      includeLibrary: work.libraryEnabled && libraryHits.isNotEmpty,
      inputBudgetTokens: 6000,
    ),
    libraryHits: libraryHits,
    maxSettings: 12,
    maxForeshadows: 8,
  );
  for (final sec in pack.sections) {
    if (!sec.enabled) continue;
    if (sec.kind == 'outline' && sec.title.contains('已有内容')) continue;
    buf.writeln('── ${sec.title} [${tierName(sec.tier)}] ──');
    buf.writeln(sec.kind == 'library'
        ? _cap(sec.text, 1500)
        : _cap(sec.text, 3000));
  }
  if (libraryHits.isNotEmpty && work.libraryEnabled) {
    buf.writeln(kLibraryPromptRule);
  }
  buf
    ..writeln('')
    ..writeln('【使用者指令】$userInstruction')
    ..writeln('')
    ..writeln('只改动使用者要求的部分，保留其余字段；涉及重要剧情走向（大纲）时请在 reply 里点明。');
  return buf.toString();
}

/// 把 data 里超长的正文字段摘出来（并从 data 移除），返回要写独立文件的内容。
/// 约定键「正文」优先；没有约定键时取最长的那个长文本值。
String? extractLongBodyFromData(Map<String, dynamic> data) {
  String? key;
  String? body;
  if (data.containsKey('正文')) {
    final t = (data['正文'] ?? '').toString();
    if (t.length > 800) {
      key = '正文';
      body = t;
    }
  }
  if (key == null) {
    data.forEach((k, v) {
      final t = (v ?? '').toString();
      if (t.length > 800 && (body == null || t.length > body!.length)) {
        key = k.toString();
        body = t;
      }
    });
  }
  if (key != null) data.remove(key);
  return body;
}
