import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:io';

/// 全局资料库（M3）：放在「文档/AI写作工作台/_library/」，与作品目录平级但以 `_` 开头，
/// WorkbenchStore.init() 会跳过这类目录，不会被当成作品。
///
/// 纯 Dart、零新依赖、不联网、不调用模型：导入时 UTF-8 规范化 + 分块缓存，
/// 生成时按 query 做本地 2-gram / BM25-lite 检索，只把最相关片段注入 prompt。

class LibraryItem {
  final String id;
  String title;
  String filename;
  String ext;
  int bytes;
  int chars;
  String importedAt;
  String updatedAt;
  List<String> tags;
  int chunkCount;
  String hash;

  LibraryItem({
    required this.id,
    required this.title,
    this.filename = '',
    this.ext = '',
    this.bytes = 0,
    this.chars = 0,
    String? importedAt,
    String? updatedAt,
    List<String>? tags,
    this.chunkCount = 0,
    this.hash = '',
  })  : importedAt = importedAt ?? DateTime.now().toIso8601String(),
        updatedAt = updatedAt ?? importedAt ?? DateTime.now().toIso8601String(),
        tags = tags ?? <String>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'filename': filename,
        'ext': ext,
        'bytes': bytes,
        'chars': chars,
        'importedAt': importedAt,
        'updatedAt': updatedAt,
        'tags': tags,
        'chunkCount': chunkCount,
        'hash': hash,
      };

  factory LibraryItem.fromJson(Map<String, dynamic> j) => LibraryItem(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '未命名资料').toString(),
        filename: (j['filename'] ?? '').toString(),
        ext: (j['ext'] ?? '').toString(),
        bytes: (j['bytes'] as num?)?.toInt() ?? 0,
        chars: (j['chars'] as num?)?.toInt() ?? 0,
        importedAt: (j['importedAt'] ?? '').toString(),
        updatedAt: (j['updatedAt'] ?? '').toString(),
        tags: (j['tags'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        chunkCount: (j['chunkCount'] as num?)?.toInt() ?? 0,
        hash: (j['hash'] ?? '').toString(),
      );
}

/// 一个资料块（导入时生成，可序列化缓存）。
class LibraryChunk {
  final int i;
  final String title;
  final String text;
  final int charStart;
  final int charEnd;

  const LibraryChunk(this.i, this.title, this.text, this.charStart, this.charEnd);

  Map<String, dynamic> toJson() => {
        'i': i,
        'title': title,
        'text': text,
        'charStart': charStart,
        'charEnd': charEnd,
      };

  factory LibraryChunk.fromJson(Map<String, dynamic> j) => LibraryChunk(
        (j['i'] as num?)?.toInt() ?? 0,
        (j['title'] ?? '').toString(),
        (j['text'] ?? '').toString(),
        (j['charStart'] as num?)?.toInt() ?? 0,
        (j['charEnd'] as num?)?.toInt() ?? 0,
      );
}

/// 一条检索命中：带资料标题与块号，可直接渲染成「【资料《标题》·第 N 块】正文」。
class LibraryHit {
  final String itemId;
  final String title;
  final int block;
  final String blockTitle;
  final String text;
  final double score;
  final String textHash;

  const LibraryHit({
    required this.itemId,
    required this.title,
    required this.block,
    required this.blockTitle,
    required this.text,
    required this.score,
    required this.textHash,
  });

  String get refId => 'library:$itemId#$block';
  String get label => '【资料《$title》·第 $block 块】';
}

class LibraryImportResult {
  final List<LibraryItem> ok;
  final List<String> failed; // 「文件名：中文原因」
  const LibraryImportResult(this.ok, this.failed);
}

class LibraryStore {
  /// 资料库发生变化（导入 / 改名 / 标签 / 删除 / 恢复备份）时自增。
  /// 资料库页与作品详情页是不同实例，靠它让已打开的页面重新读元数据。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const int maxChars = 2000000;
  static const int minChunk = 500;
  static const int maxChunk = 800;
  static const int overlap = 80;

  static String get rootDir {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final sep = Platform.pathSeparator;
    return '$home${sep}Documents${sep}AI写作工作台${sep}_library';
  }

  String get _metaFile => '$rootDir${Platform.pathSeparator}library.json';
  String fileOf(String id) =>
      '$rootDir${Platform.pathSeparator}files${Platform.pathSeparator}$id.txt';
  String chunksOf(String id) =>
      '$rootDir${Platform.pathSeparator}chunks${Platform.pathSeparator}$id.json';

  final List<LibraryItem> items = [];
  bool _inited = false;

  Future<void> init() async {
    final dir = Directory(rootDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    for (final sub in const ['files', 'chunks']) {
      final d = Directory('$rootDir${Platform.pathSeparator}$sub');
      if (!await d.exists()) await d.create(recursive: true);
    }
    items.clear();
    final f = File(_metaFile);
    if (await f.exists()) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        for (final e in (j['items'] as List? ?? []).whereType<Map>()) {
          items.add(LibraryItem.fromJson(Map<String, dynamic>.from(e)));
        }
      } catch (_) {
        // 元数据损坏不阻塞启动：保留目录，用户可重新导入
      }
    }
    _inited = true;
  }

  Future<void> _ensure() async {
    if (!_inited) await init();
  }

  Future<void> _saveMeta() async {
    final f = File(_metaFile);
    final tmp = File('$_metaFile.tmp');
    await tmp.writeAsString(jsonEncode({
      'version': 1,
      'items': items.map((e) => e.toJson()).toList(),
    }), flush: true);
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
    revision.value++;
  }

  LibraryItem? byId(String id) {
    for (final e in items) {
      if (e.id == id) return e;
    }
    return null;
  }

  List<String> missingRefs(Iterable<String> ids) =>
      ids.where((id) => byId(id) == null).toList();

  /// 统计有多少本作品引用了这份资料（由界面传入各作品的 libraryIds）。
  int refCount(String id, Iterable<Iterable<String>> allWorks) =>
      allWorks.where((ids) => ids.contains(id)).length;

  static String _cleanText(String raw) {
    var s = raw;
    if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) s = s.substring(1);
    return s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  static bool looksUtf8(String s) {
    final bad = '�'.allMatches(s).length;
    return bad <= 2 || bad * 1000 < s.length;
  }

  /// 导入多个 txt/md 文件；逐个给中文结果，不因一个失败中断其它。
  Future<LibraryImportResult> importPaths(List<String> paths,
      {void Function(String stage)? onProgress}) async {
    await _ensure();
    final ok = <LibraryItem>[];
    final failed = <String>[];
    for (final path in paths) {
      final name = path.split(Platform.pathSeparator).last;
      onProgress?.call('正在导入：$name');
      try {
        final ext = name.contains('.')
            ? name.split('.').last.toLowerCase()
            : '';
        if (ext != 'txt' && ext != 'md') {
          failed.add('$name：只支持 .txt / .md');
          continue;
        }
        final f = File(path);
        if (!await f.exists()) {
          failed.add('$name：找不到文件');
          continue;
        }
        final bytes = await f.length();
        String raw;
        try {
          raw = await f.readAsString();
        } catch (_) {
          failed.add('$name：文件无法按 UTF-8 读取，请另存为 UTF-8 后再导入');
          continue;
        }
        final text = _cleanText(raw);
        if (text.trim().isEmpty) {
          failed.add('$name：空文件');
          continue;
        }
        if (!looksUtf8(text)) {
          failed.add('$name：文件疑似不是 UTF-8 编码，请另存为 UTF-8 后再导入');
          continue;
        }
        if (text.length > maxChars) {
          failed.add('$name：超过 200 万字符，请拆分后再导入');
          continue;
        }
        final hash = text.hashCode.toString();
        final same = items.where((e) => e.hash == hash).toList();
        if (same.isNotEmpty) {
          failed.add('$name：已导入过同名内容（${same.first.title}）');
          continue;
        }
        final id = 'lib_${DateTime.now().microsecondsSinceEpoch}_${ok.length}';
        final title = name.substring(0, name.length - ext.length - 1).trim().isEmpty
            ? name
            : name.substring(0, name.length - ext.length - 1).trim();
        final chunks = splitChunks(text);
        final dest = File(fileOf(id));
        await dest.writeAsString(text, flush: true);
        await File(chunksOf(id)).writeAsString(
            jsonEncode(chunks.map((e) => e.toJson()).toList()),
            flush: true);
        final item = LibraryItem(
          id: id,
          title: title,
          filename: name,
          ext: ext,
          bytes: bytes,
          chars: text.length,
          tags: <String>[],
          chunkCount: chunks.length,
          hash: hash,
        );
        items.add(item);
        ok.add(item);
      } catch (e) {
        failed.add('$name：读取失败（${e.runtimeType}）');
      }
    }
    await _saveMeta();
    return LibraryImportResult(ok, failed);
  }

  /// 分块：先按 Markdown 标题 / 第N章卷节回 / 空行切段，再合并 500–800 字、
  /// 相邻块重叠 80 字，块内记最近标题。
  static List<LibraryChunk> splitChunks(String text) {
    final lines = text.split('\n');
    final segs = <List<String>>[];
    var curTitle = '';
    var buf = <String>[];
    final headRe = RegExp(r'^\s{0,3}#{1,6}\s+|^\s*第[一二三四五六七八九十百千零0-9]+[章卷节回]');
    void flush() {
      if (buf.isEmpty) return;
      final t = buf.join('\n').trim();
      if (t.isNotEmpty) segs.add(<String>[curTitle, t]);
      buf = <String>[];
    }

    for (final line in lines) {
      if (headRe.hasMatch(line)) {
        flush();
        curTitle = line.trim().replaceAll(RegExp(r'^\s*#{1,6}\s*'), '');
        if (curTitle.length > 60) curTitle = curTitle.substring(0, 60);
        continue;
      }
      if (line.trim().isEmpty) {
        flush();
        continue;
      }
      buf.add(line);
      if (buf.join('\n').length >= maxChunk) flush();
    }
    flush();

    // 合并过短段、切分过长段，带重叠
    final blocks = <String>[];
    final blockTitles = <String>[];
    var acc = StringBuffer();
    String accTitle = '';
    for (final seg in segs) {
      final title = seg[0];
      final body = seg[1];
      if (acc.isEmpty) accTitle = title;
      if (acc.length + body.length + 1 > maxChunk && acc.isNotEmpty) {
        blocks.add(acc.toString());
        blockTitles.add(accTitle);
        final tail = acc.length > overlap
            ? acc.toString().substring(acc.length - overlap)
            : acc.toString();
        acc = StringBuffer()..write(tail)..write('\n');
        accTitle = title;
      }
      acc.writeln(body);
      if (acc.length >= maxChunk) {
        blocks.add(acc.toString());
        blockTitles.add(accTitle);
        final tail = acc.length > overlap
            ? acc.toString().substring(acc.length - overlap)
            : acc.toString();
        acc = StringBuffer()..write(tail);
        accTitle = title;
      }
    }
    if (acc.isNotEmpty && acc.toString().trim().isNotEmpty) {
      blocks.add(acc.toString());
      blockTitles.add(accTitle);
    }
    // 太短的相邻块合并（避免大量碎片）
    final out = <LibraryChunk>[];
    var pending = '';
    var pendingTitle = '';
    var charStart = 0;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (pendingTitle.isEmpty) pendingTitle = blockTitles[i];
      pending = pending.isEmpty ? b : '$pending\n$b';
      if (pending.length >= minChunk || i == blocks.length - 1) {
        out.add(LibraryChunk(out.length + 1, pendingTitle, pending.trim(),
            charStart, charStart + pending.length));
        charStart += pending.length;
        pending = '';
        pendingTitle = '';
      }
    }
    return out;
  }

  Future<List<LibraryChunk>> chunks(String id) async {
    await _ensure();
    final f = File(chunksOf(id));
    if (await f.exists()) {
      try {
        final raw = jsonDecode(await f.readAsString()) as List;
        return raw
            .whereType<Map>()
            .map((e) => LibraryChunk.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      } catch (_) {}
    }
    // 缓存缺失则从原文重建（换机恢复时只带文本也能用）
    final tf = File(fileOf(id));
    if (!await tf.exists()) return <LibraryChunk>[];
    final list = splitChunks(await tf.readAsString());
    await f.writeAsString(jsonEncode(list.map((e) => e.toJson()).toList()),
        flush: true);
    final item = byId(id);
    if (item != null) {
      item.chunkCount = list.length;
      await _saveMeta();
    }
    return list;
  }

  Future<String> readText(String id) async {
    await _ensure();
    final f = File(fileOf(id));
    return await f.exists() ? await f.readAsString() : '';
  }

  // ---- 本地 2-gram / BM25-lite 检索 ----

  static List<String> grams(String s) {
    final t = s
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[^\u3400-\u9fff\w]'), '');
    if (t.length < 2) return t.isEmpty ? [] : [t];
    return List.generate(t.length - 1, (i) => t.substring(i, i + 2));
  }

  /// 检索：每份资料取 topBlocks 块，合计 ≤ maxBlocks 块 / maxChars 字。
  /// 完全本地、确定性；query 一般来自当前章节点标题+正文或用户指令。
  Future<List<LibraryHit>> search(
    String query,
    Iterable<String> ids, {
    int perItem = 3,
    int maxBlocks = 6,
    int maxChars = 2500,
  }) async {
    await _ensure();
    final q = grams(query);
    if (q.isEmpty) return <LibraryHit>[];
    final qSet = q.toSet();
    final all = <LibraryHit>[];
    for (final id in ids) {
      final item = byId(id);
      if (item == null) continue;
      final cs = await chunks(id);
      if (cs.isEmpty) continue;
      final avg = cs.fold<double>(0, (n, c) => n + c.text.length) / cs.length;
      final scored = <MapEntry<LibraryChunk, double>>[];
      for (final c in cs) {
        final g = grams('${c.title} ${c.text}');
        var hit = 0;
        final counts = <String, int>{};
        for (final x in g) {
          if (qSet.contains(x)) {
            hit++;
            counts[x] = (counts[x] ?? 0) + 1;
          }
        }
        if (hit == 0) continue;
        // BM25-lite：长度归一 + 命中种类加权
        final dl = c.text.length / (avg <= 0 ? 1 : avg);
        final diversity = counts.length;
        final score = (hit / (1 + 0.5 + 0.5 * dl)) * (1 + diversity * 0.1) +
            (c.title.isNotEmpty && grams(c.title).any(qSet.contains) ? 1.5 : 0);
        scored.add(MapEntry(c, score));
      }
      scored.sort((a, b) => b.value.compareTo(a.value));
      for (final e in scored.take(perItem)) {
        all.add(LibraryHit(
          itemId: id,
          title: item.title,
          block: e.key.i,
          blockTitle: e.key.title,
          text: e.key.text,
          score: e.value,
          textHash: '',
        ));
      }
    }
    all.sort((a, b) => b.score.compareTo(a.score));
    final out = <LibraryHit>[];
    var chars = 0;
    for (final h in all) {
      if (out.length >= maxBlocks || chars + h.text.length > maxChars) break;
      out.add(h);
      chars += h.text.length;
    }
    return out;
  }

  Future<void> rename(String id, String title) async {
    await _ensure();
    final it = byId(id);
    if (it == null) return;
    it.title = title.trim().isEmpty ? it.title : title.trim();
    it.updatedAt = DateTime.now().toIso8601String();
    await _saveMeta();
  }

  Future<void> setTags(String id, List<String> tags) async {
    await _ensure();
    final it = byId(id);
    if (it == null) return;
    it.tags = tags;
    it.updatedAt = DateTime.now().toIso8601String();
    await _saveMeta();
  }

  Future<void> delete(String id) async {
    await _ensure();
    items.removeWhere((e) => e.id == id);
    for (final f in [File(fileOf(id)), File(chunksOf(id))]) {
      if (await f.exists()) await f.delete();
    }
    await _saveMeta();
  }

  /// 整包备份 v4：元数据 + 每份资料原文（分块可由原文重建，不存）。
  Future<Map<String, dynamic>> backupPayload() async {
    await _ensure();
    final out = <String, dynamic>{
      'version': 1,
      'items': items.map((e) => e.toJson()).toList(),
      'texts': <String, String>{},
    };
    final texts = out['texts'] as Map<String, String>;
    for (final it in items) {
      texts[it.id] = await readText(it.id);
    }
    return out;
  }

  /// 恢复：按 id 覆盖同名，缺分块缓存会从原文重建；不删除本机已有其它资料。
  Future<int> restorePayload(Map<String, dynamic>? payload) async {
    await _ensure();
    if (payload == null) return 0;
    final list = (payload['items'] as List? ?? []).whereType<Map>();
    final texts = (payload['texts'] is Map)
        ? Map<String, dynamic>.from(payload['texts'] as Map)
        : <String, dynamic>{};
    var n = 0;
    for (final e in list) {
      final it = LibraryItem.fromJson(Map<String, dynamic>.from(e));
      if (it.id.isEmpty || it.id.contains(Platform.pathSeparator)) continue;
      final text = (texts[it.id] ?? '').toString();
      if (text.isEmpty) continue;
      await File(fileOf(it.id)).writeAsString(text, flush: true);
      final cf = File(chunksOf(it.id));
      if (await cf.exists()) await cf.delete(); // 下次读取按原文重建
      final idx = items.indexWhere((x) => x.id == it.id);
      if (idx >= 0) {
        items[idx] = it;
      } else {
        items.add(it);
      }
      n++;
    }
    await _saveMeta();
    return n;
  }
}

/// 供界面显示的人类可读文件大小。
String humanBytes(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// 把检索命中渲染成 prompt 分节文本（带来源标注）。
String renderLibraryHits(List<LibraryHit> hits, {int limitChars = 2500}) {
  if (hits.isEmpty) return '';
  final b = StringBuffer();
  var used = 0;
  for (final h in hits) {
    final piece = '${h.label}${h.blockTitle.isEmpty ? '' : '（${h.blockTitle}）'}\n${h.text}';
    if (used + piece.length > limitChars) break;
    b.writeln(piece);
    b.writeln();
    used += piece.length;
  }
  return b.toString().trim();
}

/// 资料提示词约束：引用资料优先级低于本作品设定，不得照抄。
const String kLibraryPromptRule = '【引用资料只作写法/设定参考】不得照抄原文、'
    '不得用资料剧情覆盖本作品设定；本作品设定与大纲优先级更高；'
    '不得引入与当前章节点无关的资料内容。';

/// 解析「第 300-320 章」里的最后一个数字作为超期上限。
int? expectUpperBound(String range) {
  final ms = RegExp(r'\d+').allMatches(range).toList();
  if (ms.isEmpty) return null;
  final n = int.tryParse(ms.last.group(0)!);
  return n != null && n > 0 ? n : null;
}

/// 章节序显示名（供伏笔页与写作包日志）。
String chapterLabel(int order) => order <= 0 ? '—' : '第 $order 章';
