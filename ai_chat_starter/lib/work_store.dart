import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'outline_store.dart';
import 'writing_store.dart' as writing_module;
import 'work.dart' as work_module;

/// 作品存储服务
class WorkStore {
  static const String _workKey = 'works';
  static const String _currentWorkKey = 'current_work';
  
  final List<work_module.Work> _works = [];
  work_module.Work? _currentWork;

  /// 获取当前作品
  work_module.Work? get currentWork => _currentWork;

  /// 获取所有作品
  List<work_module.Work> get works => List.unmodifiable(_works);

  /// 初始化
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final worksJson = prefs.getStringList(_workKey) ?? [];
    
    _works.clear();

    for (var json in worksJson) {
      _works.add(work_module.Work.fromJson(json));
    }
    
    // 加载当前作品
    final currentWorkId = prefs.getString(_currentWorkKey);
    if (currentWorkId != null) {
      _currentWork = _works.firstWhere(
        (work) => work.id == currentWorkId,
        orElse: () => work_module.Work.empty(),
      );
    }
  }

  /// 保存当前作品
  Future<void> _saveCurrentWork() async {
    if (_currentWork != null) {
      final prefs = await SharedPreferences.getInstance();
      final json = _currentWork!.toJson();
      await prefs.setString(_currentWorkKey, jsonEncode(json));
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
    await _saveWorks();
    
    // 设置为当前作品
    _currentWork = work;
    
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

  /// 创建空作品
  work_module.Work empty() {
    return work_module.Work(
      id: '',
      title: '',
      type: '',
      status: '',
      createdAt: DateTime.now(),
      settings: work_module.WorkSettings.empty(),
      statistics: work_module.WorkStatistics.empty(),
    );
  }

  /// 释放资源
  void dispose() {
    _works.clear();
    _currentWork = null;
  }
}
