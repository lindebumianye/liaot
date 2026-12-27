import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'outline_store.dart';
import 'work.dart' as work_module;

/// 作品存储服务（全局单例：所有页面共享同一份内存缓存与写盘逻辑）
class WorkStore {
  static const String _workKey = 'works';
  static const String _currentWorkKey = 'current_work';

  static final WorkStore _instance = WorkStore._();
  factory WorkStore() => _instance;
  WorkStore._();

  final List<work_module.Work> _works = [];
  work_module.Work? _currentWork;

  /// 获取当前作品
  work_module.Work? get currentWork => _currentWork;

  /// 获取所有作品
  List<work_module.Work> get works => List.unmodifiable(_works);

  /// 初始化（从 SharedPreferences 重新加载，可重复调用）
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final worksJson = prefs.getStringList(_workKey) ?? [];

    _works.clear();

    for (var json in worksJson) {
      _works.add(work_module.Work.fromJson(json));
    }

    // 加载当前作品：新格式存 id，兼容旧格式（整段作品 JSON 字符串）
    var currentWorkId = prefs.getString(_currentWorkKey);
    if (currentWorkId != null && currentWorkId.trimLeft().startsWith('{')) {
      try {
        final decoded = jsonDecode(currentWorkId);
        if (decoded is Map && decoded['id'] is String) {
          currentWorkId = decoded['id'] as String;
        }
      } catch (_) {
        // 无效旧数据，忽略
      }
    }
    _currentWork = null;
    if (currentWorkId != null && currentWorkId.isNotEmpty) {
      final idx = _works.indexWhere((work) => work.id == currentWorkId);
      if (idx >= 0) _currentWork = _works[idx];
    }
  }

  /// 保存当前作品（只存 id，避免整份 JSON 与读取端不匹配）
  Future<void> _saveCurrentWork() async {
    final prefs = await SharedPreferences.getInstance();
    if (_currentWork != null) {
      await prefs.setString(_currentWorkKey, _currentWork!.id);
    } else {
      await prefs.remove(_currentWorkKey);
    }
  }

  /// 保存所有作品
  Future<void> _saveWorks() async {
    final prefs = await SharedPreferences.getInstance();
    final worksJson = _works.map((work) => work_module.toJson(work)).toList();
    await prefs.setStringList(_workKey, worksJson);
    await _saveCurrentWork();
  }

  /// 创建新作品
  Future<work_module.Work> createWork({
    required String title,
    required work_module.WorkType type,
    work_module.WorkStatus status = work_module.WorkStatus.in_progress,
    Outline? outline,
    List<work_module.ChapterContent> chapters = const [],
    work_module.WorkSettings? settings,
  }) async {
    final work = work_module.Work(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      type: type.name,
      status: status.name,
      createdAt: DateTime.now(),
      outline: outline,
      chapters: chapters,
      settings: settings ?? work_module.WorkSettings(),
      statistics: work_module.WorkStatistics(
        totalWordCount: chapters.fold<int>(0, (sum, c) => sum + c.wordCount),
        targetWordCount: chapters.fold<int>(0, (sum, c) => sum + c.targetWordCount),
        chapterCount: chapters.length,
      ),
    );
    
    _works.add(work);

    // 先设为当前作品再落盘，否则 current_work 存不到新作品
    _currentWork = work;
    await _saveWorks();

    return work;
  }

  /// 更新作品
  Future<work_module.Work> updateWork(String workId, {
    String? type,
    String? title,
    String? status,
    Outline? outline,
    List<work_module.ChapterContent>? chapters,
    work_module.WorkSettings? settings,
  }) async {
    final index = _works.indexWhere((work) => work.id == workId);
    if (index == -1) return _currentWork ?? work_module.Work.empty();
    
    final work = _works[index];
    _works[index] = work_module.Work(
      id: work.id,
      title: title ?? work.title,
      type: type ?? work.type,
      status: (status != null) ? status : work.status,
      createdAt: work.createdAt,
      lastUpdated: DateTime.now(),
      outline: outline ?? work.outline,
      chapters: chapters ?? work.chapters,
      settings: settings ?? work.settings,
      statistics: work.statistics,
    );
    
    await _saveWorks();
    return _works[index];
  }

  /// 获取草稿作品列表
  List<work_module.Work> getDraftWorks() {
    return _works.where((work) => work.status == work_module.WorkStatus.draft.name).toList();
  }
  
  /// 获取进行中的作品列表
  List<work_module.Work> getInProgressWorks() {
    return _works.where((work) => work.status == work_module.WorkStatus.in_progress.name).toList();
  }
  
  /// 获取已完成的作品列表
  List<work_module.Work> getCompletedWorks() {
    return _works.where((work) => work.status == work_module.WorkStatus.completed.name).toList();
  }

  /// 删除作品
  Future<void> deleteWork(String workId) async {
    final index = _works.indexWhere((work) => work.id == workId);
    if (index != -1) {
      _works.removeAt(index);
      if (_currentWork?.id == workId) {
        _currentWork = null;
      }
      await _saveWorks();
    }
  }

  /// 设置当前作品
  Future<void> setCurrentWork(work_module.Work work) async {
    _currentWork = work;
    await _saveCurrentWork();
  }

  /// 释放资源：本类是全局单例，页面销毁时不得清空共享缓存，保留为空操作
  void dispose() {}
}
