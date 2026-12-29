import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../work.dart' as legacy;
import '../outline_store.dart' as legacy_outline;
import 'entities.dart';
import 'character_graph.dart';
import 'library_store.dart';
import 'longform_models.dart';
import '../provider_store.dart';
import '../llm_client.dart';

/// 工作台统一存储：每个作品一个目录（work.json + 封面文件），本地文件型、无云、无后端。
///
/// 所有写入（手动 / AI）都必须经过 [applyEntityChange] / [updateWorkMeta]，
/// 由此自动产出 ChangeSet，供「前后对比 / 回退 / 核验」使用。
class WorkbenchStore extends ChangeNotifier {
  static final WorkbenchStore _instance = WorkbenchStore._();
  factory WorkbenchStore() => _instance;
  WorkbenchStore._();

  static const _kActive = 'workbench_active_work_id';

  final List<WbWork> _works = [];
  // 写入串行化：多个来源（AI 面板、自动保存、状态卡、变更回退）可能同时写同一作品，
  // 用一条 Future 链保证永远不出现「后写覆盖先写」。
  Future<void> _writeTail = Future<void>.value();
  String? _activeId;
  bool _inited = false;

  List<WbWork> get works => List.unmodifiable(_works);
  String? get activeId => _activeId;
  /// 左栏顺序：置顶优先，其余按更新时间。
  List<WbWork> orderedWorks() {
    final l = List<WbWork>.from(_works);
    l.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return l;
  }

  Future<void> togglePinned(WbWork w) async {
    w.pinned = !w.pinned;
    await _write(w);
    notifyListeners();
  }

  WbWork? get activeWork {
    if (_activeId == null) return null;
    for (final w in _works) {
      if (w.id == _activeId) return w;
    }
    return null;
  }

  /// 根目录：文档/AI写作工作台（与绿色包「配置跟着用户走」一致）。
  String get rootDir {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final sep = Platform.pathSeparator;
    return '$home${sep}Documents${sep}AI写作工作台';
  }

  String workDir(String workId) => '$rootDir${Platform.pathSeparator}$workId';
  String workFile(String workId) =>
      '${workDir(workId)}${Platform.pathSeparator}work.json';

  Future<void> init() async {
    final dir = Directory(rootDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    _works.clear();
    await for (final e in dir.list(followLinks: false)) {
      if (e is! Directory) continue;
      // `_library` 等以 _ 开头的目录是资料库/辅助目录，不是作品
      if (e.path.split(Platform.pathSeparator).last.startsWith('_')) continue;
      await _recoverWorkFile(e);
      final f = File('${e.path}${Platform.pathSeparator}work.json');
      if (!await f.exists()) continue;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        _works.add(WbWork.fromJson(j));
      } catch (err) {
        debugPrint('跳过损坏的作品目录 ${e.path}：$err');
      }
    }
    _works.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final sp = await SharedPreferences.getInstance();
    _activeId = sp.getString(_kActive);
    if (_activeId != null && activeWork == null) _activeId = null;
    _inited = true;
    notifyListeners();
  }

  Future<void> _ensure() async {
    if (!_inited) await init();
  }

  Future<void> setActive(String? id) async {
    await _ensure();
    _activeId = (id != null && _works.any((w) => w.id == id)) ? id : null;
    final sp = await SharedPreferences.getInstance();
    if (_activeId == null) {
      await sp.remove(_kActive);
    } else {
      await sp.setString(_kActive, _activeId!);
    }
    notifyListeners();
  }

  static String _newId() =>
    DateTime.now().microsecondsSinceEpoch.toString();

  Future<WbWork> createWork({
    required String title,
    String author = '',
    String intro = '',
    String coverPath = '',
    String targetWords = '',
    String outlineTargetWords = '',
    Map<String, dynamic>? initialEntities,
  }) async {
    await _ensure();
    final w = WbWork(
      id: _newId(),
      title: title.trim().isEmpty ? '未命名作品' : title.trim(),
      author: author,
      intro: intro,
      coverPath: coverPath,
      targetWords: targetWords,
      outlineTargetWords: outlineTargetWords,
    );
    // 详情与大纲为单例实体，保证「任意修改」有落点
    final d = WbEntity(id: 'detail_main', kind: 'detail');
    w.entities[d.id] = d;
    final o = WbEntity(id: 'outline_main', kind: 'outline');
    w.entities[o.id] = o;
    if (initialEntities != null) {
      for (final e in initialEntities.entries) {
        if (e.value is Map) {
          final ent = WbEntity.fromJson(Map<String, dynamic>.from(e.value as Map));
          w.entities[ent.id] = ent;
        }
      }
    }
    _works.insert(0, w);
    await _write(w);
    w.changes.add(ChangeSet(
      id: _newId(),
      workId: w.id,
      scope: 'work',
      after: _metaSnapshot(w),
      source: 'manual',
      summary: '创建作品「${w.title}」',
    ));
    await _write(w);
    notifyListeners();
    return w;
  }

  Map<String, dynamic> _metaSnapshot(WbWork w) => {
        'title': w.title,
        'author': w.author,
        'intro': w.intro,
        'coverPath': w.coverPath,
        'targetWords': w.targetWords,
        'outlineTargetWords': w.outlineTargetWords,
      };

  /// 原子写：先完整写 .tmp（flush），再把旧文件改名为 .bak，最后把 .tmp 改名成正式文件。
  /// 任何时刻崩溃都至少留有一份完好的 work.json 或 work.json.bak，由 [_recoverWorkFile] 恢复；
  /// 绝不出现「先删除正式文件、再改名」的空窗期。
  Future<void> _write(WbWork w) async {
    final previous = _writeTail;
    final done = Completer<void>();
    _writeTail = done.future;
    Object? error;
    StackTrace? stack;
    try {
      await previous;
      await _writeNow(w);
    } catch (e, st) {
      error = e;
      stack = st;
    } finally {
      done.complete(); // 前一次写入失败也不阻塞后续写入，但异常仍抛给调用方
    }
    if (error != null) Error.throwWithStackTrace(error, stack!);
  }

  Future<void> _writeNow(WbWork w) async {
    final dir = Directory(workDir(w.id));
    if (!await dir.exists()) await dir.create(recursive: true);
    final path = workFile(w.id);
    final target = File(path);
    final tmp = File('$path.tmp');
    final bak = File('$path.bak');

    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(w.toJson()),
      flush: true,
    );
    if (await target.exists()) {
      if (await bak.exists()) await bak.delete();
      await target.rename(bak.path); // 旧版先留底，不删除
    }
    try {
      await tmp.rename(target.path);
      if (await bak.exists()) await bak.delete();
    } catch (_) {
      // 改名失败：把 .bak 还原，磁盘上永远有完整数据
      if (!await target.exists() && await bak.exists()) {
        await bak.rename(target.path);
      }
      rethrow;
    }
  }

  /// 启动恢复：处理上次写入在「备份 / 改名」之间被中断的残留文件。
  Future<void> _recoverWorkFile(Directory d) async {
    final path = '${d.path}${Platform.pathSeparator}work.json';
    final target = File(path);
    final bak = File('$path.bak');
    final tmp = File('$path.tmp');
    try {
      if (!await target.exists() && await bak.exists()) {
        // 崩在 tmp→target 之前：旧版完整可用，直接还原
        await bak.rename(target.path);
      } else if (await target.exists() && await bak.exists()) {
        // 崩在删 .bak 之前：正式文件已是新版本，删掉旧备份
        await bak.delete();
      }
      if (await tmp.exists()) await tmp.delete(); // 半截临时文件不参与恢复
    } catch (err) {
      debugPrint('恢复作品文件失败 ${d.path}：$err');
    }
  }

  Future<void> saveWork(WbWork w) async {
    w.updatedAt = DateTime.now();
    await _write(w);
    notifyListeners();
  }

  /// 统一写入管线：快照 → 落实体 → 生成 ChangeSet → 落盘 → 通知。
  /// [after] 为 null 表示删除该实体；before 为 null 表示新建。
  Future<ChangeSet?> applyEntityChange(
    WbWork w, {
    required String scope,
    required String entityId,
    required Map<String, dynamic>? after,
    String source = 'manual',
    String summary = '',
    String? aiSessionId,
    String? batchId,
  }) async {
    await _ensure();
    if (!kWbKinds.contains(scope)) return null;
    final old = w.entities[entityId];
    if (old != null && old.kind != scope) return null;
    final Map<String, dynamic>? before = old?.copy().toJson();

    if (after == null) {
      if (old == null) return null;
      w.entities.remove(entityId);
    } else {
      final ent = WbEntity.fromJson(Map<String, dynamic>.from(after));
      if (ent.id != entityId || ent.kind != scope) return null;
      ent.updatedAt = DateTime.now();
      w.entities[entityId] = ent;
    }

    final cs = ChangeSet(
      id: _newId(),
      workId: w.id,
      scope: scope,
      entityId: entityId,
      before: before,
      after: after == null ? <String, dynamic>{} : Map<String, dynamic>.from(after),
      source: source,
      deleted: after == null,
      summary: summary.isEmpty
          ? '${kWbKindNames[scope] ?? scope} ${after == null ? '删除' : (before == null ? '新建' : '修改')}'
          : summary,
      aiSessionId: aiSessionId,
      batchId: batchId,
    );
    w.changes.add(cs);
    w.updatedAt = DateTime.now();
    await _write(w);
    notifyListeners();
    return cs;
  }

  /// 作品元信息（详情）修改也走同一条管线。
  Future<ChangeSet?> updateWorkMeta(
    WbWork w, {
    String? title,
    String? author,
    String? intro,
    String? coverPath,
    String? targetWords,
    String? outlineTargetWords,
    Map<String, dynamic>? detailData,
    String source = 'manual',
    String summary = '',
    String? aiSessionId,
  }) async {
    final before = _metaSnapshot(w);
    if (title != null) w.title = title.trim().isEmpty ? w.title : title.trim();
    if (author != null) w.author = author;
    if (intro != null) w.intro = intro;
    if (coverPath != null) w.coverPath = coverPath;
    if (targetWords != null) w.targetWords = targetWords;
    if (outlineTargetWords != null) w.outlineTargetWords = outlineTargetWords;
    final after = _metaSnapshot(w);

    ChangeSet? entityCs;
    if (detailData != null) {
      final d = w.singleton('detail');
      final patch = d.copy().toJson();
      patch['data'] = Map<String, dynamic>.from(detailData);
      entityCs = await applyEntityChange(w,
          scope: 'detail',
          entityId: d.id,
          after: patch,
          source: source,
          summary: '详情字段修改',
          aiSessionId: aiSessionId);
    }

    final cs = ChangeSet(
      id: _newId(),
      workId: w.id,
      scope: 'work',
      before: before,
      after: after,
      source: source,
      summary: summary.isEmpty ? '修改作品信息' : summary,
      aiSessionId: aiSessionId,
    );
    w.changes.add(cs);
    w.updatedAt = DateTime.now();
    await _write(w);
    notifyListeners();
    return entityCs ?? cs;
  }

  /// 回退一条变更：恢复到 before（null = 删除），并额外记一条回退变更，保证可继续回退。
  /// 关键：回退「新建」得到的记录必须标记为 deleted 且 before 保存原新建内容，
  /// 否则再回退这条记录时会用空 Map 造出一个空白实体。
  Future<bool> revert(WbWork w, String changeId) async {
    final idx = w.changes.indexWhere((c) => c.id == changeId);
    if (idx < 0) return false;
    final c = w.changes[idx];
    // 回退前的真实状态：删除类变更时实体本就不存在
    final Map<String, dynamic>? stateBeforeRevert = c.deleted ? null : c.after;
    final Map<String, dynamic>? target = c.before;

    if (c.scope == 'work') {
      final b = target ?? <String, dynamic>{};
      w.title = (b['title'] ?? w.title).toString();
      w.author = (b['author'] ?? '').toString();
      w.intro = (b['intro'] ?? '').toString();
      w.coverPath = (b['coverPath'] ?? '').toString();
      w.targetWords = (b['targetWords'] ?? '').toString();
      w.outlineTargetWords = (b['outlineTargetWords'] ?? '').toString();
      if (b['longform'] is Map) {
        final lm = Map<String, dynamic>.from(b['longform'] as Map);
        _applyLongformSnapshot(w, lm,
            keys: _changedLongformKeys(lm, c.after));
      }
    } else if (c.entityId != null) {
      final eid = c.entityId!;
      if (target == null) {
        w.entities.remove(eid);
      } else {
        w.entities[eid] = WbEntity.fromJson(Map<String, dynamic>.from(target));
      }
    }
    final revertCs = ChangeSet(
      id: _newId(),
      workId: w.id,
      scope: c.scope,
      entityId: c.entityId,
      before: stateBeforeRevert,
      after: target ?? <String, dynamic>{},
      source: 'manual',
      deleted: target == null,
      summary: '回退：${c.summary}',
    );
    w.changes.add(revertCs);
    c.verified = true;
    // 单条回退后让原记录脱离联动批次：否则之后点「撤销这一批」会把它
    // 再回退一次（重复撤销），造成变更链混乱。
    c.batchId = null;
    w.updatedAt = DateTime.now();
    await _write(w);
    notifyListeners();
    return true;
  }

  Future<void> markVerified(WbWork w, Iterable<String> changeIds) async {
    var changed = false;
    for (final c in w.changes) {
      if (changeIds.contains(c.id) && !c.verified) {
        c.verified = true;
        changed = true;
      }
    }
    if (changed) await _write(w);
  }

  /// 记录一次 AI 调用的用量与性能（估算优先，服务端返回 usage 时为精确值）。
  Future<void> addUsage(WbWork w, UsageRecord r) async {
    w.usages.add(r);
    // 只保留最近 500 条，避免作品文件无限膨胀
    if (w.usages.length > 500) {
      w.usages.removeRange(0, w.usages.length - 500);
    }
    await _write(w);
    notifyListeners();
  }

  /// 全局「尝试获取精确用量」开关：AI 面板里勾选后，核验与想法速成也跟着用。
  /// 按作品+作用域的设置只管各自的 AI 面板，这里补上无作品上下文的调用路径。
  static const _kIncludeUsage = 'wb_include_usage';

  Future<bool> includeUsage() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kIncludeUsage) ?? false;
  }

  Future<void> setIncludeUsage(bool v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kIncludeUsage, v);
  }

  Map<String, dynamic> settingsFor(WbWork w, String scope) =>
      Map<String, dynamic>.from(w.settingsByScope[scope] ?? const {});

  Future<void> saveSettings(
      WbWork w, String scope, Map<String, dynamic> settings) async {
    if (settings.isEmpty) {
      w.settingsByScope.remove(scope);
    } else {
      w.settingsByScope[scope] = Map<String, dynamic>.from(settings);
    }
    await _write(w);
    notifyListeners();
  }

  /// 复制封面图片到作品目录，返回相对路径。
  Future<String?> copyCover(String workId, String sourcePath) async {
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return null;
      final dir = Directory(workDir(workId));
      if (!await dir.exists()) await dir.create(recursive: true);
      final ext = sourcePath.contains('.')
          ? sourcePath.substring(sourcePath.lastIndexOf('.'))
          : '';
      final name = 'cover$ext';
      await src.copy('${dir.path}${Platform.pathSeparator}$name');
      return name;
    } catch (_) {
      return null;
    }
  }

  String? coverAbsolutePath(WbWork w) {
    if (w.coverPath.isEmpty) return null;
    final f = File(
        '${workDir(w.id)}${Platform.pathSeparator}${w.coverPath}');
    return f.existsSync() ? f.path : null;
  }

  /// 把旧「作品 / 大纲 / 章节」三页的数据单向导入工作台。
  /// 两套模型不同（旧的按 SharedPreferences 整份 JSON，工作台按作品目录 + 自由实体），
  /// 所以不做双向实时同步：导入后工作台自己管，旧页面保持原样不受影响。
  Future<int> importLegacy() async {
    await _ensure();
    final sp = await SharedPreferences.getInstance();
    final imported = (sp.getStringList('workbench_imported_legacy') ?? <String>[])
        .toSet();
    final worksJson = sp.getStringList('works') ?? <String>[];
    if (worksJson.isEmpty) return 0;

    // 全局大纲（OutlineStore 存的 'outlines'）与全局章节（WritingStore 存的 'chapter_contents'）
    List<dynamic> globalOutlines = [];
    try {
      final s = sp.getString('outlines');
      if (s != null) globalOutlines = jsonDecode(s) as List<dynamic>;
    } catch (_) {}
    List<dynamic> globalChapters = [];
    try {
      final s = sp.getString('chapter_contents');
      if (s != null) globalChapters = jsonDecode(s) as List<dynamic>;
    } catch (_) {}

    var count = 0;
    // 已导入到工作台的章节先登记：以后旧页面再新增作品、再次点导入时，
    // 不会把同一批全局章节重复挂到新作品上。
    final usedChapterIds = <String>{};
    for (final w in _works) {
      for (final e in w.ofKind('chapter')) {
        usedChapterIds.add(e.id.startsWith('chapter_')
            ? e.id.substring('chapter_'.length)
            : e.id);
      }
    }
    for (final jsonStr in worksJson) {
      try {
        final old = legacy.Work.fromJson(jsonStr);
        if (old.id.isEmpty || imported.contains(old.id)) continue;

        final w = WbWork(
          id: _newId(),
          title: old.title.isEmpty ? '未命名作品' : old.title,
          author: '',
          intro: '',
          targetWords: old.statistics.targetWordCount > 0
              ? old.statistics.targetWordCount.toString()
              : '',
          createdAt: old.createdAt,
          updatedAt: old.lastUpdated ?? old.createdAt,
        );
        final detail = WbEntity(id: 'detail_main', kind: 'detail', data: {
          '作品类型': old.type,
          '作品状态': old.status,
        });
        w.entities[detail.id] = detail;

        // 作品自带大纲 → 大纲正文；没有则退回唯一一份全局大纲
        legacy_outline.Outline? ol = old.outline;
        if (ol == null && globalOutlines.length == 1) {
          final g = globalOutlines.first;
          if (g is Map) {
            ol = legacy_outline.Outline.fromJson(Map<String, dynamic>.from(g));
          }
        }
        if (ol != null) {
          final text = ol.sections.map((s) {
            final buf = StringBuffer()..writeln('# ${s.title}（${s.wordCount} 字）');
            if (s.content.trim().isNotEmpty) buf.writeln(s.content.trim());
            if (s.aiSuggestions.isNotEmpty) {
              buf.writeln('AI 建议：${s.aiSuggestions.join('、')}');
            }
            return buf.toString().trim();
          }).join('\n\n');
          w.entities['outline_main'] = WbEntity(
              id: 'outline_main',
              kind: 'outline',
              data: {
                '大纲正文': text,
                '预计字数': ol.totalWordCount.toString(),
                if (ol.userNotes.isNotEmpty) '备注': ol.userNotes,
              });
        } else {
          w.entities['outline_main'] =
              WbEntity(id: 'outline_main', kind: 'outline');
        }

        var order = 0;
        for (final c in old.chapters) {
          usedChapterIds.add(c.id);
          final id = 'chapter_${c.id}';
          w.entities[id] = WbEntity(
            id: id,
            kind: 'chapter',
            order: order++,
            data: {
              '章节名': c.title,
              '正文': c.content,
              '字数': c.wordCount.toString(),
              '状态': c.status,
              '目标字数': c.targetWordCount.toString(),
            },
          );
        }

        // 全局章节里没被任何作品收纳的，挂到第一本导入的作品，避免丢数据
        for (final g in globalChapters) {
          if (g is! Map) continue;
          final gid = (g['id'] ?? '').toString();
          if (gid.isEmpty || usedChapterIds.contains(gid)) continue;
          usedChapterIds.add(gid);
          final id = 'chapter_$gid';
          w.entities[id] = WbEntity(
            id: id,
            kind: 'chapter',
            order: order++,
            data: {
              '章节名': (g['title'] ?? g['sectionTitle'] ?? '').toString(),
              '正文': (g['content'] ?? '').toString(),
              '字数': (g['wordCount'] ?? 0).toString(),
              '状态': (g['status'] ?? 'draft').toString(),
              '目标字数': (g['targetWordCount'] ?? 0).toString(),
            },
          );
        }

        w.changes.add(ChangeSet(
          id: _newId(),
          workId: w.id,
          scope: 'work',
          after: _metaSnapshot(w),
          source: 'manual',
          summary: '从旧「作品/大纲/章节」页导入（原 id=${old.id}）',
        ));
        _works.insert(0, w);
        await _write(w);
        imported.add(old.id);
        count++;
      } catch (err) {
        debugPrint('跳过无法解析的旧作品：$err');
      }
    }
    if (count > 0) {
      await sp.setStringList('workbench_imported_legacy', imported.toList());
      notifyListeners();
    }
    return count;
  }

  AiSession newSession(WbWork w, String scope) {
    final s = AiSession(id: _newId(), workId: w.id, scope: scope);
    w.aiSessions.add(s);
    return s;
  }

  /// 某个作用域（大纲 / 人物卡 / …）最近一次有消息的会话。
  /// 打开该页 AI 面板时自动接回，做到「每个功能的对话历史各自保留、互不串台」。
  AiSession? lastSessionFor(WbWork w, String scope) {
    AiSession? best;
    for (final s in w.aiSessions) {
      if (s.scope != scope || s.messages.isEmpty) continue;
      if (best == null || s.lastActiveAt.isAfter(best.lastActiveAt)) best = s;
    }
    return best;
  }

  /// 该作用域的历史会话数（面板标题上显示，让使用者知道有历史）。
  int sessionCountFor(WbWork w, String scope) =>
      w.aiSessions.where((s) => s.scope == scope && s.messages.isNotEmpty).length;

  Future<void> saveSession(WbWork w, AiSession s,
      {List<String>? changeIds}) async {
    if (changeIds != null) s.changeIds.addAll(changeIds);
    s.lastActiveAt = DateTime.now();
    await _write(w);
  }

  /// 导出整本为单个 JSON 文件（含全部实体、变更历史与章节正文文件，不含封面二进制）。
  Future<String> exportWork(WbWork w, {String? targetPath}) async {
    final p = targetPath ??
        '$rootDir${Platform.pathSeparator}${_safeFileName(w.title)}_导出.json';
    final f = File(p);
    await f.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'format': 'wb_work_v3',
        'exportedAt': DateTime.now().toIso8601String(),
        'work': w.toJson(),
        // 迁移后正文在 chapters/ 下：当前正文 + 全部历史版本文件都带走，
        // 后者保证导入后旧 ChangeSet 里的「正文文件」引用仍能回退。
        'chapterBodies': await bodyMap(w),
        'chapterFiles': await chapterFileMap(w),
      }),
      flush: true,
    );
    return f.path;
  }

  Future<WbWork?> importWork(String jsonPath) async {
    try {
      final j = jsonDecode(await File(jsonPath).readAsString())
          as Map<String, dynamic>;
      // 兼容旧版导出的扁平 work.json 结构
      final workJson = (j['work'] is Map)
          ? Map<String, dynamic>.from(j['work'] as Map)
          : j;
      final parsed = WbWork.fromJson(workJson);
      // WbWork.id 是 final：导入时重建对象，只换 id / 标题 / 封面，其余原样带过来
      final w = WbWork(
        id: _newId(),
        title: '${parsed.title}（导入）',
        author: parsed.author,
        intro: parsed.intro,
        coverPath: '', // 封面二进制未随 JSON 导出
        targetWords: parsed.targetWords,
        outlineTargetWords: parsed.outlineTargetWords,
        createdAt: parsed.createdAt,
        updatedAt: parsed.updatedAt,
        entities: parsed.entities,
        changes: parsed.changes,
        aiSessions: parsed.aiSessions,
        usages: parsed.usages,
        settingsByScope: parsed.settingsByScope,
        pinned: parsed.pinned,
        outlineNodes: parsed.outlineNodes,
        stateCards: parsed.stateCards,
        foreshadows: parsed.foreshadows,
        glossary: parsed.glossary,
        constraints: parsed.constraints,
        modelByScope: parsed.modelByScope,
        packetRecords: parsed.packetRecords,
        packetTemplates: parsed.packetTemplates,
        contextWindowTokens: parsed.contextWindowTokens,
        chapterWordTarget: parsed.chapterWordTarget,
      );
      // 单本导出里的章节正文：优先按原文件名还原 chapters/ 全部历史版本，
      // 这样旧变更记录里的「正文文件」引用仍然有效，可完整回退。
      final files = j['chapterFiles'];
      if (files is Map && files.isNotEmpty) {
        await _restoreChapterFiles(w, Map<String, dynamic>.from(files));
      } else {
        // 兼容只带当前正文的 v2 导出
        final bodies = j['chapterBodies'];
        if (bodies is Map) {
          await _applyBodyPayload(w, Map<String, dynamic>.from(bodies));
        }
      }
      _works.insert(0, w);
      await _write(w);
      notifyListeners();
      return w;
    } catch (_) {
      return null;
    }
  }

  /// 导出成一本可读的 TXT / MD：详情 → 大纲 → 章节正文 → 人物卡 → 世界观 → 事件。
  Future<String> exportBookText(WbWork w, {bool markdown = false}) async {
    final bodies = await bodyMap(w); // 兼容迁移后的独立正文文件
    final suffix = markdown ? '.md' : '.txt';
    final p = '$rootDir${Platform.pathSeparator}${_safeFileName(w.title)}_全文$suffix';
    final b = StringBuffer();
    String h(String s) => markdown ? '# $s\n\n' : '$s\n\n';
    String h2(String s) => markdown ? '## $s\n\n' : '【$s】\n';
    b.writeln(h(w.title));
    if (w.author.isNotEmpty) b.writeln('作者：${w.author}\n\n');
    if (w.intro.isNotEmpty) b.writeln('${w.intro}\n\n');
    if (w.targetWords.isNotEmpty) b.writeln('预计全本字数：${w.targetWords}\n\n');
    for (final o in w.outlineList()) {
      final ot = (o.data['大纲正文'] ?? '').toString();
      if (ot.isEmpty) continue;
      b.writeln(h2('大纲：${w.outlineName(o.id)}'));
      b.writeln('$ot\n\n');
    }
    final chapters = w.ofKind('chapter');
    if (chapters.isNotEmpty) {
      b.writeln(h2('章节'));
      for (final c in chapters) {
        final name = (c.data['章节名'] ?? c.title).toString();
        b.writeln(markdown ? '### $name\n\n' : '—— $name ——\n');
        final body = bodies[c.id] ?? (c.data['正文'] ?? '').toString();
        if (body.isNotEmpty) b.writeln('$body\n\n');
      }
    }
    for (final kind in ['character', 'world', 'event']) {
      final list = w.ofKind(kind);
      if (list.isEmpty) continue;
      b.writeln(h2(kWbKindNames[kind] ?? kind));
      for (final e in list) {
        b.writeln(markdown ? '### ${e.title}\n\n' : '· ${e.title}\n');
        for (final f in e.data.entries) {
          if (f.value.toString().trim().isEmpty) continue;
          b.writeln('${f.key}：${f.value}');
        }
        b.writeln('');
      }
    }
    if (markdown && w.foreshadows.isNotEmpty) {
      b.writeln(h2('伏笔表'));
      for (final f in w.foreshadows) {
        b.writeln('- ${f.title}｜${f.status}｜埋于 ${f.plantedChapter.isEmpty ? '—' : f.plantedChapter}'
            '｜预计 ${f.expectRange.isEmpty ? '—' : f.expectRange}'
            '｜实际 ${f.resolvedChapter.isEmpty ? '—' : f.resolvedChapter}'
            '${f.note.isEmpty ? '' : '｜${f.note}'}');
      }
      b.writeln('');
    }
    await File(p).writeAsString(b.toString(), flush: true);
    return p;
  }

  /// 整个工作台备份成单个 JSON（含每本作品的实体、变更、AI 会话、用量、设置）。
  Future<String> backupAll() async {
    final t = DateTime.now();
    final stamp = '${t.year}${t.month.toString().padLeft(2, '0')}'
        '${t.day.toString().padLeft(2, '0')}_'
        '${t.hour.toString().padLeft(2, '0')}'
        '${t.minute.toString().padLeft(2, '0')}'
        '${t.second.toString().padLeft(2, '0')}';
    final p = '${rootDir}${Platform.pathSeparator}工作台备份_$stamp.json';
    await File(p).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'format': 'wb_backup_v4',
        'exportedAt': DateTime.now().toIso8601String(),
        'works': _works.map((e) => e.toJson()).toList(),
        // 作品 id → (章节实体 id → 正文)：迁移后的当前正文
        'chapterBodies': {
          for (final w in _works) w.id: await bodyMap(w),
        },
        // 作品 id → (原文件名 → 正文)：chapters/ 下全部历史版本文件，
        // 保证恢复后旧 ChangeSet 的「正文文件」引用不失效、章节正文可回退
        'chapterFiles': {
          for (final w in _works) w.id: await chapterFileMap(w),
        },
        // v4：全局资料库（元数据 + 原文；分块可由原文重建）。
        // v3 备份无此节点，恢复时按缺省跳过，不抛异常。
        'library': await LibraryStore().backupPayload(),
      }),
      flush: true,
    );
    // 备份轮转：同一天重复备份保留最近 5 份
    await _rotateBackups();
    return p;
  }

  Future<void> _rotateBackups() async {
    try {
      final dir = Directory(rootDir);
      final files = (await dir.list().toList())
          .whereType<File>()
          .where((f) => f.path.contains('工作台备份_') && f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      for (final f in files.skip(5)) {
        await f.delete();
      }
    } catch (_) {
      // 轮转失败不影响备份本身
    }
  }

  /// 从整包备份恢复：按 id 覆盖同名作品，其余新增；返回导入数量。
  Future<int> restoreBackup(String path) async {
    final j = jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    final list = j['works'];
    if (list is! List) throw const FormatException('不是有效的工作台备份文件');
    var n = 0;
    for (final raw in list) {
      if (raw is! Map) continue;
      final w = WbWork.fromJson(Map<String, dynamic>.from(raw));
      final i = _works.indexWhere((e) => e.id == w.id);
      if (i >= 0) {
        _works[i] = w;
      } else {
        _works.insert(0, w);
      }
      final bodies = (j['chapterBodies'] is Map)
          ? (j['chapterBodies'] as Map)[w.id]
          : null;
      final files = (j['chapterFiles'] is Map)
          ? (j['chapterFiles'] as Map)[w.id]
          : null;
      await _write(w);
      if (files is Map && files.isNotEmpty) {
        await _restoreChapterFiles(w, Map<String, dynamic>.from(files));
      } else if (bodies is Map) {
        // 兼容只带当前正文的 v1/v2 备份
        await _applyBodyPayload(w, Map<String, dynamic>.from(bodies));
      }
      n++;
    }
    // v4 资料库恢复；v3 备份没有 library 节点时按 null 跳过
    try {
      await LibraryStore().restorePayload(
          j['library'] is Map
              ? Map<String, dynamic>.from(j['library'] as Map)
              : null);
    } catch (e) {
      debugPrint('资料库恢复跳过：$e');
    }
    _works.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
    return n;
  }

  // ---------------------------------------------------------------- 长篇写作支持

  /// chapters/ 下全部历史版本文件：原文件名 → 正文。
  /// 带上它们，恢复后旧 ChangeSet 里记录的「正文文件」才仍然存在，章节正文可完整回退。
  Future<Map<String, String>> chapterFileMap(WbWork w) async {
    final dir = Directory(chaptersDir(w.id));
    final out = <String, String>{};
    if (!await dir.exists()) return out;
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File || !e.path.endsWith('.txt')) continue;
        final name = e.uri.pathSegments.isEmpty ? '' : e.uri.pathSegments.last;
        if (name.isEmpty) continue;
        try {
          out[name] = await e.readAsString();
        } catch (_) {
          // 单个损坏文件不阻断整份备份
        }
      }
    } catch (_) {}
    return out;
  }

  /// 按原文件名还原 chapters/ 文件（不改实体引用，保证回退链有效）。
  Future<void> _restoreChapterFiles(
      WbWork w, Map<String, dynamic> payload) async {
    final dir = Directory(chaptersDir(w.id));
    if (!await dir.exists()) await dir.create(recursive: true);
    for (final e in payload.entries) {
      final name = e.key.toString();
      final text = e.value;
      // 防路径穿越：只允许纯文件名
      if (!name.endsWith('.txt') ||
          name.contains('/') ||
          name.contains('\\') ||
          name.contains('..') ||
          text is! String) {
        continue;
      }
      await File(bodyFile(w.id, name)).writeAsString(text, flush: true);
    }
  }

  /// 把导出/备份里的章节正文写回独立文件，并修正实体里的「正文文件」引用。
  /// 用于 importWork / restoreBackup，保证迁移后的百万字正文不丢。
  Future<void> _applyBodyPayload(
      WbWork w, Map<String, dynamic> payload) async {
    final dir = Directory(chaptersDir(w.id));
    if (!await dir.exists()) await dir.create(recursive: true);
    for (final e in w.ofKind('chapter')) {
      final text = payload[e.id];
      if (text is! String || text.isEmpty) continue;
      final name = '${e.id}_import_${DateTime.now().microsecondsSinceEpoch}.txt';
      await File(bodyFile(w.id, name)).writeAsString(text, flush: true);
      e.data['正文文件'] = name;
      e.data['正文'] = '';
      e.data['字数'] = '${countWords(text)}';
      e.data['摘要'] = text.length > 200 ? text.substring(0, 200) : text;
    }
    await _write(w);
  }

  /// 大纲联动批量写入：内存事务 + 一次写盘 + 一批带相同 batchId 的 ChangeSet。
  ///
  /// 关键约束（方案复核修正）：
  /// - 不逐条调 applyEntityChange（它每次都 _write + notify，十几张卡会写十几次，
  ///   且拿不到统一 batchId）；
  /// - 每个实体每批最多一条 ChangeSet，否则逆序整批回退会恢复到"批内中间态"；
  /// - 先收集 before 快照，改内存失败时用快照恢复再抛，绝不产生半成品 ChangeSet。
  Future<List<ChangeSet>> applySyncBatch(WbWork w, SyncBatch batch,
      {String? aiSessionId}) async {
    await _ensure();
    if (batch.isEmpty) return <ChangeSet>[];
    final entityBefore = <String, Map<String, dynamic>?>{};
    for (final id in batch.entityAfter.keys) {
      entityBefore[id] = w.entities[id]?.copy().toJson();
    }
    final longformBefore = longformSnapshot(w);
    final longformAfter =
        batch.longformAfter == null ? null : Map<String, dynamic>.from(batch.longformAfter!);
    final created = <ChangeSet>[];
    try {
      // 内存事务：一次性改完
      for (final e in batch.entityAfter.entries) {
        final ent = WbEntity.fromJson(Map<String, dynamic>.from(e.value));
        if (ent.id != e.key) {
          throw StateError('联动实体 id 不一致：${e.key}');
        }
        ent.updatedAt = DateTime.now();
        w.entities[e.key] = ent;
      }
      if (longformAfter != null) _applyLongformSnapshot(w, longformAfter);

      for (final e in batch.entityAfter.entries) {
        final ent = w.entities[e.key]!;
        final cs = ChangeSet(
          id: _newId(),
          workId: w.id,
          scope: ent.kind,
          entityId: e.key,
          before: entityBefore[e.key],
          after: Map<String, dynamic>.from(ent.toJson()),
          source: 'ai',
          summary: batch.summaries[e.key] ?? '大纲联动：新增${kWbKindNames[ent.kind] ?? ent.kind}',
          aiSessionId: aiSessionId,
          batchId: batch.batchId,
        );
        w.changes.add(cs);
        created.add(cs);
      }
      if (longformAfter != null) {
        final cs = ChangeSet(
          id: _newId(),
          workId: w.id,
          scope: 'work',
          entityId: 'longform_config',
          before: {'longform': longformBefore},
          after: {'longform': longformAfter},
          source: 'ai',
          summary: batch.longformSummary.isEmpty
              ? '大纲联动：术语 / 伏笔'
              : batch.longformSummary,
          aiSessionId: aiSessionId,
          batchId: batch.batchId,
        );
        w.changes.add(cs);
        created.add(cs);
      }
      w.updatedAt = DateTime.now();
      await _write(w); // 一次写盘（内部有串行写锁）
      notifyListeners(); // 一次刷新
      return created;
    } catch (_) {
      // 失败不产生任何 ChangeSet：恢复实体与长篇配置的内存状态
      w.changes.removeWhere((c) => created.contains(c));
      for (final e in entityBefore.entries) {
        final b = e.value;
        if (b == null) {
          w.entities.remove(e.key);
        } else {
          w.entities[e.key] = WbEntity.fromJson(Map<String, dynamic>.from(b));
        }
      }
      if (longformAfter != null) _applyLongformSnapshot(w, longformBefore);
      rethrow;
    }
  }

  /// 整批撤销：按批内 ChangeSet 的逆序恢复到各自 before，产生新的回退记录。
  /// 语义与单条 revert 一致：新建的删除、更新的恢复旧值，一次写盘一次刷新。
  Future<int> revertBatch(WbWork w, String batchId) async {
    await _ensure();
    // 直接用写入顺序的逆序，不依赖时间戳精度（Windows 下同一批 at 可能相同）
    final batch = w.changes.reversed.where((c) => c.batchId == batchId).toList();
    if (batch.isEmpty) return 0;
    final reverts = <ChangeSet>[];
    final wasVerified = <ChangeSet, bool>{
      for (final c in batch) c: c.verified,
    };
    try {
      for (final c in batch) {
        final stateBeforeRevert = c.deleted ? null : c.after;
        final target = c.before;
        if (c.scope == 'work' && c.entityId == 'longform_config') {
          // 联动批次的术语/伏笔只做「增量回退」：删掉本批新增的 id。
          // 不能用 before 的整体快照覆盖，否则联动之后使用者新加的术语 /
          // 伏笔、改过的文风与约束都会被一起回滚掉。
          final bf = target?['longform'];
          final af = c.after['longform'];
          if (bf is Map && af is Map) {
            final kill = <String>{};
            for (final key in const ['glossary', 'foreshadows', 'relations']) {
              final oldIds = (bf[key] as List? ?? [])
                  .whereType<Map>()
                  .map((e) => (e['id'] ?? '').toString())
                  .toSet();
              for (final e in (af[key] as List? ?? []).whereType<Map>()) {
                final id = (e['id'] ?? '').toString();
                if (id.isNotEmpty && !oldIds.contains(id)) kill.add('$key:$id');
              }
            }
            w.glossary.removeWhere((g) => kill.contains('glossary:${g.id}'));
            w.foreshadows
                .removeWhere((f) => kill.contains('foreshadows:${f.id}'));
            w.relations
                .removeWhere((r) => kill.contains('relations:${r.id}'));
            // 被修改（而非新增）的条目恢复到联动/确认前的版本，
            // 例如「状态卡确认把伏笔标为已回收」要能整批撤销回原状态；
            // 本批被删掉的旧条目也要补回（如删除人物时清理的相关关系）。
            void restoreModified<T>(String key, List<T> current,
                T Function(Map<String, dynamic>) fromJson) {
              final oldList = (bf[key] as List? ?? []).whereType<Map>().toList();
              final oldById = <String, Map<String, dynamic>>{};
              for (final e in oldList) {
                final m = Map<String, dynamic>.from(e);
                oldById[(m['id'] ?? '').toString()] = m;
              }
              for (var i = 0; i < current.length; i++) {
                final id = (current[i] as dynamic).id as String;
                if (kill.contains('$key:$id')) continue;
                final m = oldById[id];
                if (m != null) current[i] = fromJson(m);
              }
              final afterIds = (af[key] as List? ?? [])
                  .whereType<Map>()
                  .map((e) => (e['id'] ?? '').toString())
                  .toSet();
              for (final e in oldList) {
                final id = (e['id'] ?? '').toString();
                if (id.isEmpty || afterIds.contains(id)) continue;
                if (current.any((x) => ((x as dynamic).id as String) == id)) {
                  continue;
                }
                current.add(fromJson(Map<String, dynamic>.from(e)));
              }
            }
            restoreModified<GlossaryEntry>('glossary', w.glossary, GlossaryEntry.fromJson);
            restoreModified<Foreshadow>('foreshadows', w.foreshadows, Foreshadow.fromJson);
            restoreModified<CharacterRelation>('relations', w.relations, CharacterRelation.fromJson);
            // 条目型之外的键（节点归属 / 当前大纲 / 资料引用 / 约束等）按差异恢复。
            // 例如「删除大纲」批次：节点 outlineId 被置空、currentOutlineId 改指别本，
            // 一次「撤销这一批」必须把这些一起还原，而不是只恢复实体。
            final bfMap = Map<String, dynamic>.from(bf);
            final diff = _changedLongformKeys(
                bfMap, <String, dynamic>{'longform': af});
            if (diff != null && diff.isNotEmpty) {
              const itemKeys = {'glossary', 'foreshadows', 'relations'};
              final rest = diff.where((k) => !itemKeys.contains(k)).toSet();
              if (rest.isNotEmpty) {
                _applyLongformSnapshot(w, bfMap, keys: rest);
              }
            }
          }
        } else if (c.scope == 'work') {
          final b = target == null ? null : target['longform'];
          final lm = b is Map ? Map<String, dynamic>.from(b) : null;
          _applyLongformSnapshot(w, lm,
              keys: lm == null ? null : _changedLongformKeys(lm, c.after));
        } else if (c.entityId != null) {
          final eid = c.entityId!;
          if (target == null) {
            w.entities.remove(eid);
          } else {
            w.entities[eid] = WbEntity.fromJson(Map<String, dynamic>.from(target));
          }
        }
        final rc = ChangeSet(
          id: _newId(),
          workId: w.id,
          scope: c.scope,
          entityId: c.entityId,
          before: stateBeforeRevert == null
              ? null
              : Map<String, dynamic>.from(stateBeforeRevert),
          after: c.scope == 'work' && c.entityId == 'longform_config'
              ? <String, dynamic>{'longform': longformSnapshot(w)}
              : (target == null
                  ? <String, dynamic>{}
                  : Map<String, dynamic>.from(target)),
          source: 'manual',
          deleted: target == null,
          summary: '回退：${c.summary}',
        );
        w.changes.add(rc);
        reverts.add(rc);
        c.verified = true;
        c.batchId = null; // 已回退的原记录脱离批次，避免重复撤销
      }
      w.updatedAt = DateTime.now();
      await _write(w);
      notifyListeners();
      return reverts.length;
    } catch (_) {
      w.changes.removeWhere((c) => reverts.contains(c));
      // 写盘失败时把批次标记与核验状态还原，避免内存与磁盘不一致
      for (final c in batch) {
        c.batchId = batchId;
        c.verified = wasVerified[c] ?? c.verified;
      }
      rethrow; // 实体/长篇配置的内存态交给调用方重载
    }
  }

  /// 长篇配置快照（供 ChangeSet 前后对比与回退）。
  static Map<String, dynamic> longformSnapshot(WbWork w) => {
        'outlineNodes': OutlineNode.listToJson(w.outlineNodes),
        'stateCards': StateCard.listToJson(w.stateCards),
        'foreshadows': Foreshadow.listToJson(w.foreshadows),
        'glossary': GlossaryEntry.listToJson(w.glossary),
        'constraints': w.constraints,
        'modelByScope': w.modelByScope,
        'contextWindowTokens': w.contextWindowTokens,
        'chapterWordTarget': w.chapterWordTarget,
        'currentOutlineId': w.currentOutlineId,
        'libraryRefs': Map<String, dynamic>.from(w.libraryRefs),
        'relations': CharacterRelation.listToJson(w.relations),
      };

  /// 恢复长篇快照。[keys] 非空时只恢复这些键，避免「回退一条伏笔」把之后
  /// 切换的当前大纲 / 资料引用 / 人物关系一起回滚（快照本身已含这些字段）。
  static void _applyLongformSnapshot(WbWork w, Map<String, dynamic>? j,
      {Set<String>? keys}) {
    if (j == null) return;
    bool has(String k) => keys == null || keys.contains(k);
    if (has('outlineNodes')) {
      w.outlineNodes
        ..clear()
        ..addAll(OutlineNode.listFrom(j['outlineNodes']));
    }
    if (has('stateCards')) {
      w.stateCards
        ..clear()
        ..addAll(StateCard.listFrom(j['stateCards']));
    }
    if (has('foreshadows')) {
      w.foreshadows
        ..clear()
        ..addAll(Foreshadow.listFrom(j['foreshadows']));
    }
    if (has('glossary')) {
      w.glossary
        ..clear()
        ..addAll(GlossaryEntry.listFrom(j['glossary']));
    }
    if (has('constraints')) {
      w.constraints = (j['constraints'] is Map)
          ? Map<String, dynamic>.from(j['constraints'] as Map)
          : <String, dynamic>{};
    }
    if (has('modelByScope')) {
      w.modelByScope
        ..clear()
        ..addAll((j['modelByScope'] is Map)
            ? (j['modelByScope'] as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()))
            : <String, String>{});
    }
    if (has('contextWindowTokens')) {
      w.contextWindowTokens =
          (j['contextWindowTokens'] as num?)?.toInt() ?? 32000;
    }
    if (has('chapterWordTarget')) {
      w.chapterWordTarget = (j['chapterWordTarget'] as num?)?.toInt() ?? 3500;
    }
    if (has('currentOutlineId')) {
      w.currentOutlineId =
          (j['currentOutlineId'] ?? w.currentOutlineId).toString();
    }
    if (has('libraryRefs') && j['libraryRefs'] is Map) {
      w.libraryRefs = Map<String, dynamic>.from(j['libraryRefs'] as Map);
    }
    // 旧快照无 relations 时不改动现有关系，避免误清空
    if (has('relations') && j['relations'] is List) {
      w.relations
        ..clear()
        ..addAll(CharacterRelation.listFrom(j['relations']));
    }
  }

  /// JSON 深等价（快照值均为可序列化结构，且由同一函数生成、键序一致）。
  static bool _jsonSame(Object? a, Object? b) {
    try {
      return jsonEncode(a) == jsonEncode(b);
    } catch (_) {
      return a == b;
    }
  }

  /// 一条 work 变更究竟动过快照里的哪些键：只回退这些键，不碰用户之后的其它改动。
  static Set<String>? _changedLongformKeys(
      Map<String, dynamic> beforeLongform, Map<String, dynamic> after) {
    final am = after['longform'];
    if (am is! Map) return null; // 旧记录没有 after 快照，按整体恢复兼容
    final a = Map<String, dynamic>.from(am);
    final keys = <String>{};
    for (final k in beforeLongform.keys) {
      if (!_jsonSame(beforeLongform[k], a[k])) keys.add(k.toString());
    }
    for (final k in a.keys) {
      if (!beforeLongform.containsKey(k)) keys.add(k.toString());
    }
    return keys;
  }

  // ---------------------------------------------------------------- 多大纲 / 资料引用 / 关系

  /// 切换当前大纲（只改指针，记 ChangeSet 可回退）。
  Future<void> setCurrentOutline(WbWork w, String outlineId) async {
    final before = longformSnapshot(w);
    w.currentOutlineId = outlineId;
    await persistWorkWithChange(w, before, '切换当前大纲为《${w.outlineName(outlineId)}》');
  }

  /// 新建大纲：空白 / 复制当前；返回新实体 id。
  Future<String> createOutline(WbWork w,
      {required String name, String fromId = '', int start = 0, int end = 0}) async {
    final id = 'outline_${DateTime.now().microsecondsSinceEpoch}';
    final data = <String, dynamic>{
      '大纲名': name,
      '大纲正文': '',
      '预计字数': w.outlineTargetWords,
      '起始章': start > 0 ? '$start' : '',
      '结束章': end > 0 ? '$end' : '',
      '状态': '进行中',
    };
    if (fromId.isNotEmpty) {
      final src = w.outlineById(fromId);
      if (src != null) data['大纲正文'] = (src.data['大纲正文'] ?? '').toString();
    }
    final e = WbEntity(
        id: id, kind: 'outline', order: w.outlineList().length, data: data);
    // 先记「新建实体」的 ChangeSet（before=null → 回退即删除），
    // 再单独记一次「切换当前大纲」，两条各自干净可回退。
    await applyEntityChange(w, scope: 'outline', entityId: id,
        after: e.copy().toJson(),
        summary: '新建大纲《$name》${fromId.isEmpty ? '' : '（复制自《${w.outlineName(fromId)}》）'}');
    final before = longformSnapshot(w);
    w.currentOutlineId = id;
    await persistWorkWithChange(w, before, '设为当前大纲《$name》');
    return id;
  }

  /// 重命名 / 改覆盖章节 / 改状态（id 不变，绑定不断）。
  Future<void> updateOutlineMeta(WbWork w, String id,
      {String? name, int? start, int? end, String? status}) async {
    final e = w.outlineById(id);
    if (e == null) return;
    final next = e.copy().toJson();
    final data = Map<String, dynamic>.from(next['data'] as Map? ?? {});
    if (name != null) data['大纲名'] = name;
    if (start != null) data['起始章'] = start > 0 ? '$start' : '';
    if (end != null) data['结束章'] = end > 0 ? '$end' : '';
    if (status != null) data['状态'] = status;
    next['data'] = data;
    await applyEntityChange(w,
        scope: 'outline', entityId: id, after: next, summary: '修改大纲《${w.outlineName(id)}》设置');
  }

  /// 删除大纲：至少保留一本；解除章节绑定与节点归属，同一批写入可撤销。
  Future<bool> deleteOutline(WbWork w, String id) async {
    if (w.outlineList().length <= 1) return false;
    final before = longformSnapshot(w);
    final name = w.outlineName(id);
    final batchId = 'outline_del_${DateTime.now().microsecondsSinceEpoch}';
    // 实体删除走 applyEntityChange（记 ChangeSet）
    await applyEntityChange(w,
        scope: 'outline', entityId: id, after: null,
        batchId: batchId, summary: '删除大纲《$name》');
    for (final c in w.ofKind('chapter')) {
      if ((c.data['引用大纲'] ?? '').toString() == id) {
        final next = c.copy().toJson();
        final data = Map<String, dynamic>.from(next['data'] as Map? ?? {});
        data.remove('引用大纲');
        next['data'] = data;
        await applyEntityChange(w,
            scope: 'chapter', entityId: c.id, after: next,
            batchId: batchId, summary: '解除《$name》的章节绑定');
      }
    }
    for (final n in w.outlineNodes) {
      if (n.outlineId == id) n.outlineId = '';
    }
    if (w.currentOutlineId == id) w.currentOutlineId = w.outlineList().first.id;
    await persistWorkWithChange(w, before, '删除大纲《$name》后的归属清理',
        batchId: batchId);
    return true;
  }

  /// 设置资料库引用（开关 + 选中 id 列表），走 ChangeSet 可回退。
  Future<void> setLibraryRefs(WbWork w, bool enabled, List<String> ids) async {
    final before = longformSnapshot(w);
    w.libraryRefs = <String, dynamic>{'enabled': enabled, 'ids': ids};
    await persistWorkWithChange(w, before, '设置引用资料库（${ids.length} 份）');
  }

  /// 关系写入统一走 longformSnapshot 快照（scope='work'），撤销链路现成。
  /// 传 [batchId] 可与同一次操作的实体删除等变更并成一批，一起整批撤销。
  Future<void> applyRelationChange(WbWork w, String summary,
      void Function(List<CharacterRelation>) mutate,
      {String? batchId}) async {
    final before = longformSnapshot(w);
    mutate(w.relations);
    await persistWorkWithChange(w, before, summary, batchId: batchId);
  }

  /// 章节生成后「状态卡伏笔变动」确认写入：一次写盘、一条带 batchId 的 ChangeSet，
  /// 可在变更历史里整批撤销。取消则什么都不改。
  Future<bool> applyForeshadowBatch(
    WbWork w, {
    required List<Foreshadow> added,
    required Map<String, String> resolved, // 伏笔 id -> 实际回收章
    required String summary,
  }) async {
    if (added.isEmpty && resolved.isEmpty) return false;
    final before = longformSnapshot(w);
    final stamp = DateTime.now().toIso8601String();
    for (final f in added) {
      f.status = '已埋';
      f.updatedAt = stamp;
      w.foreshadows.add(f);
    }
    for (final e in resolved.entries) {
      for (final f in w.foreshadows) {
        if (f.id != e.key) continue;
        f.status = '已回收';
        f.resolvedChapter = e.value;
        f.updatedAt = stamp;
      }
    }
    await persistWorkWithChange(w, before, summary,
        source: 'ai',
        batchId: 'fs_${DateTime.now().microsecondsSinceEpoch}');
    return true;
  }

  /// 本机缺失的引用资料数量（换机/恢复备份后提示用）。
  Future<int> missingLibraryCount(WbWork w) async {
    if (!w.libraryEnabled || w.libraryIds.isEmpty) return 0;
    final lib = LibraryStore();
    await lib.init();
    return lib.missingRefs(w.libraryIds).length;
  }

  /// 整本作品文风：写进作品级约束，AI 面板与章节生成共用，可回退。
  Future<void> setWorkStyle(WbWork w, String style) async {
    final before = longformSnapshot(w);
    final c = Map<String, dynamic>.from(w.constraints);
    c['style'] = style;
    w.constraints = c;
    await persistWorkWithChange(w, before, '修改整本作品文风');
  }

  /// 纯内存改动（大纲节点 / 伏笔 / 术语 / 约束 / 作用域模型）持久化。
  /// 传 [summary] 时记一条 ChangeSet，可在「变更历史」里逐条回退。
  Future<void> persistWork(WbWork w) async {
    w.updatedAt = DateTime.now();
    await _write(w);
    notifyListeners();
  }

  /// 记录一次可回退的长篇配置修改：调用前先取快照，改完内存后调用。
  Future<void> persistWorkWithChange(
      WbWork w, Map<String, dynamic> before, String summary,
      {String source = 'manual', String? batchId, String? aiSessionId}) async {
    final cs = ChangeSet(
      id: _newId(),
      workId: w.id,
      scope: 'work',
      entityId: 'longform_config',
      before: {'longform': before},
      after: {'longform': longformSnapshot(w)},
      source: source,
      summary: summary,
      batchId: batchId,
      aiSessionId: aiSessionId,
    );
    w.changes.add(cs);
    await persistWork(w);
  }

  String chaptersDir(String workId) =>
      '${workDir(workId)}${Platform.pathSeparator}chapters';

  String bodyFile(String workId, String name) =>
      '${chaptersDir(workId)}${Platform.pathSeparator}$name';

  /// 章节正文：优先读独立文件（版本化文件名），旧数据回退到实体里的「正文」字段。
  Future<String> readBody(WbWork w, WbEntity e) async {
    final name = (e.data['正文文件'] ?? '').toString();
    if (name.isNotEmpty) {
      try {
        final f = File(bodyFile(w.id, name));
        if (await f.exists()) return await f.readAsString();
      } catch (_) {
        // 文件损坏时回退到旧字段，不让正文凭空消失
      }
    }
    return (e.data['正文'] ?? '').toString();
  }

  /// 全部章节正文（用于本地索引重建、整本核验、导出）。
  Future<Map<String, String>> bodyMap(WbWork w) async {
    final out = <String, String>{};
    for (final e in w.ofKind('chapter')) {
      out[e.id] = await readBody(w, e);
    }
    return out;
  }

  /// 写章节正文：每次写一个新版本文件，实体只存文件名引用。
  /// 这样 ChangeSet 回退时改回旧文件名，正文也能真正回退，且 work.json 不装百万字。
  Future<String> writeChapterBody(
    WbWork w,
    WbEntity e,
    String text, {
    String summary = '编辑章节正文',
    String source = 'manual',
  }) async {
    await _ensure();
    final dir = Directory(chaptersDir(w.id));
    if (!await dir.exists()) await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final name = '${e.id}_$stamp.txt';
    final f = File(bodyFile(w.id, name));
    await f.writeAsString(text, flush: true);
    final next = e.copy().toJson();
    final data = Map<String, dynamic>.from((next['data'] as Map?) ?? <String, dynamic>{});
    data['正文文件'] = name;
    data['字数'] = '${countWords(text)}';
    data['摘要'] = text.length > 200 ? text.substring(0, 200) : text;
    data['正文'] = ''; // 旧字段清空，避免整份正文写进 work.json
    next['data'] = data;
    await applyEntityChange(w,
        scope: 'chapter',
        entityId: e.id,
        after: next,
        source: source,
        summary: summary);
    return name;
  }

  /// 章末状态快照：本地结构化摘要 + 可选 AI 生成的正文（缓存复用）。
  /// 正文不变就不重算，避免每次都调模型。
  Future<StateCard> rebuildStateCard(
    WbWork w,
    WbEntity e,
    String body, {
    String? aiText,
  }) async {
    final chapters = w.ofKind('chapter');
    final idx = chapters.indexWhere((x) => x.id == e.id);
    final tail = body.length > 600 ? body.substring(body.length - 600) : body;
    final local = StringBuffer()
      ..writeln('章节：${e.title}（第 ${idx + 1} 章）')
      ..writeln('字数：${countWords(body)}')
      ..writeln('结尾片段：$tail');
    StateCard? card;
    for (final s in w.stateCards) {
      if (s.chapterId == e.id) card = s;
    }
    card ??= StateCard(chapterId: e.id);
    if (card.id.isEmpty) card = StateCard(chapterId: e.id, id: e.id);
    card.body = aiText == null
        ? local.toString()
        : '$aiText\n\n── 本地摘要 ──\n${local.toString()}';
    card.aiGenerated = aiText != null;
    card.nextHint = '下一章需接上本章结尾状态；不得重置已发生事件。';
    card.at = DateTime.now();
    if (!w.stateCards.contains(card)) w.stateCards.add(card);
    await persistWork(w);
    return card;
  }

  Future<void> savePacketRecord(WbWork w, ChapterPacket p) async {
    w.packetRecords.add(p.toRecord());
    if (w.packetRecords.length > 200) w.packetRecords.removeAt(0);
    await persistWork(w);
  }

  Future<void> savePacketTemplate(WbWork w, ChapterPacket p) async {
    w.packetTemplates.add({
      'id': p.id,
      'at': DateTime.now().toIso8601String(),
      'name': '第 ${p.chapterOrder} 章写作包',
      'packet': p.toJson(),
    });
    await persistWork(w);
    notifyListeners();
  }

  /// 按作用域查找接入点（用于大纲/核验用强模型、正文分节用便宜模型）。
  Future<List<ProviderConfig>> providerConfigs() => ProviderStore().load();

  Future<ProviderConfig?> activeProviderConfig({String scope = ''}) async {
    final list = await ProviderStore().load();
    if (list.isEmpty) return null;
    String? wanted;
    if (scope.isNotEmpty) {
      for (final w in _works) {
        if (w.id == _activeId) {
          wanted = w.modelByScope[scope];
          break;
        }
      }
    }
    if (wanted != null && wanted.isNotEmpty) {
      for (final c in list) {
        if (c.id == wanted) return c;
      }
    }
    return ProviderStore().active(list);
  }

  /// 旧数据迁移：整份大纲切节点、章节正文拆独立文件、索引可随时重建。
  /// 迁移本身走 writeChapterBody（记 ChangeSet，可回退），不丢旧数据。
  Future<String> migrateLongform(WbWork w) async {
    var nodes = 0, files = 0;
    if (w.outlineNodes.isEmpty) {
      final text = (w.singleton('outline').data['大纲正文'] ?? '').toString();
      w.outlineNodes.addAll(
          _splitForStore(text, w.id));
      nodes = w.outlineNodes.length;
    }
    for (final e in w.ofKind('chapter')) {
      final old = (e.data['正文'] ?? '').toString();
      if (old.isNotEmpty && (e.data['正文文件'] ?? '').toString().isEmpty) {
        await writeChapterBody(w, e, old, summary: '迁移章节正文到独立文件');
        files++;
      }
    }
    await persistWork(w);
    return '大纲节点 $nodes 个｜章节文件 $files 个';
  }

  static List<OutlineNode> _splitForStore(String text, String workId) {
    if (text.trim().isEmpty) return <OutlineNode>[];
    final out = <OutlineNode>[];
    final re = RegExp(
        r'(?:^|\n)\s*(第[零一二三四五六七八九十百千万\d]+[章节卷部幕回]|卷[零一二三四五六七八九十\d]+|【[^】]{1,40}】)\s*',
        multiLine: true);
    final ms = re.allMatches(text).toList();
    if (ms.isEmpty) {
      out.add(OutlineNode(
          id: '${workId}_node_full',
          kind: 'volume',
          title: '全书大纲（自动迁移）',
          body: text,
          summary: text.length > 200 ? text.substring(0, 200) : text,
          status: '进行中'));
      return out;
    }
    for (var i = 0; i < ms.length; i++) {
      final start = ms[i].end;
      final end = i + 1 < ms.length ? ms[i + 1].start : text.length;
      final seg = text.substring(start, end).trim();
      final title = (ms[i].group(1) ?? '节点 ${i + 1}').trim();
      out.add(OutlineNode(
          id: '${workId}_node_$i',
          order: i,
          kind: title.contains('卷') || title.contains('部') ? 'volume' : 'chapter',
          title: title,
          body: seg.isEmpty ? title : '$title\n$seg',
          summary: seg.length > 200 ? seg.substring(0, 200) : seg));
    }
    return out;
  }

  static String _safeFileName(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim().isEmpty
          ? '作品'
          : s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
}
