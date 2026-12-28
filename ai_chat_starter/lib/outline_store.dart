import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';

/// 大纲章节数据结构
class OutlineSection {
  final String id;
  final String title;
  final int wordCount;
  String status; // 'pending', 'in_progress', 'completed'
  String content;
  final List<String> aiSuggestions;
  DateTime? createdAt;
  DateTime? updatedAt;

  OutlineSection({
    required this.id,
    required this.title,
    this.wordCount = 500,
    this.status = 'pending',
    this.content = '',
    this.aiSuggestions = const [],
    this.createdAt,
    this.updatedAt,
  });

  /// 从 JSON 反序列化
  factory OutlineSection.fromJson(Map<String, dynamic> json) {
    return OutlineSection(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      wordCount: json['word_count'] ?? 500,
      status: json['status'] ?? 'pending',
      content: json['content'] ?? '',
      aiSuggestions: List<String>.from(json['ai_suggestions'] ?? []),
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : null,
    );
  }

  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'word_count': wordCount,
      'status': status,
      'content': content,
      'ai_suggestions': aiSuggestions,
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  /// 创建新的 OutlineSection
  factory OutlineSection.create({
    required String title,
    int wordCount = 500,
  }) {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    return OutlineSection(
      id: id,
      title: title,
      wordCount: wordCount,
    );
  }
}

/// 大纲数据结构
class Outline {
  final String id;
  final String title;
  final int totalWordCount;
  DateTime createdAt;
  String status; // 'draft', 'in_progress', 'completed'
  final List<OutlineSection> sections;
  String userNotes;

  Outline({
    required this.id,
    required this.title,
    required this.totalWordCount,
    required this.createdAt,
    this.status = 'draft',
    required this.sections,
    this.userNotes = '',
  });

  /// 从 JSON 反序列化
  factory Outline.fromJson(Map<String, dynamic> json) {
    return Outline(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      totalWordCount: json['total_word_count'] ?? 0,
      createdAt: DateTime.parse(json['created_at']),
      status: json['status'] ?? 'draft',
      sections: (json['sections'] as List?)
              ?.map((s) => OutlineSection.fromJson(s))
              .toList() ?? [],
      userNotes: json['user_notes'] ?? '',
    );
  }

  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'total_word_count': totalWordCount,
      'created_at': createdAt.toIso8601String(),
      'status': status,
      'sections': sections.map((s) => s.toJson()).toList(),
      'user_notes': userNotes,
    };
  }

  /// 创建新的 Outline
  factory Outline.create({
    required String title,
    required List<OutlineSection> sections,
    int totalWordCount = 2000,
  }) {
    return Outline(
      id: 'outline_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      totalWordCount: totalWordCount,
      createdAt: DateTime.now(),
      sections: sections,
    );
  }

  /// 保存所有大纲到 SharedPreferences
  static Future<void> saveAll(List<Outline> outlines) async {
    final prefs = await SharedPreferences.getInstance();
    final jsonData = json.encode(outlines.map((o) => o.toJson()).toList());
    await prefs.setString('outlines', jsonData);
  }

  /// 获取所有大纲
  static Future<List<Outline>> getAll() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonData = prefs.getString('outlines');
    if (jsonData == null) return [];
    return json.decode(jsonData).map((json) => Outline.fromJson(json)).toList();
  }

  /// 保存单个大纲
  static Future<void> save(Outline outline) async {
    final all = await getAll();
    final index = all.indexWhere((o) => o.id == outline.id);
    if (index >= 0) {
      all[index] = outline;
    } else {
      all.add(outline);
    }
    await saveAll(all);
  }

  /// 删除大纲
  static Future<void> delete(String id) async {
    final all = await getAll();
    all.removeWhere((o) => o.id == id);
    await saveAll(all);
  }

  /// 根据 ID 获取大纲
  static Future<Outline?> getById(String id) async {
    final outlines = await getAll();
    return outlines.firstWhere((o) => o.id == id, orElse: () => Outline(
      id: '',
      title: '',
      totalWordCount: 0,
      createdAt: DateTime.now(),
      sections: [],
    ));
  }
}

/// OutlineStore - 大纲状态管理（全局单例：所有页面共享同一份数据）
class OutlineStore extends ChangeNotifier {
  static final OutlineStore _instance = OutlineStore._();
  factory OutlineStore() => _instance;
  OutlineStore._() {
    _loadOutlines();
  }

  final List<Outline> _outlines = [];
  Outline? _currentOutline;
  bool _isLoading = true;

  List<Outline> get outlines => List.unmodifiable(_outlines);
  Outline? get currentOutline => _currentOutline;
  bool get isLoading => _isLoading;

  /// 加载所有大纲
  Future<void> _loadOutlines() async {
    _isLoading = true;
    notifyListeners();
    
    try {
      final outlines = await Outline.getAll();
      _outlines.clear();
      _outlines.addAll(outlines);
      notifyListeners();
    } catch (e) {
      debugPrint('加载大纲失败：$e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// 刷新大纲列表
  Future<void> refresh() async {
    await _loadOutlines();
  }

  /// 获取所有大纲
  List<Outline> getAllOutlines() {
    return List.unmodifiable(_outlines);
  }

  /// 获取当前选中的大纲
  Outline? getCurrentOutline() {
    return _currentOutline;
  }

  /// 设置当前大纲
  void setCurrentOutline(Outline? outline) {
    _currentOutline = outline;
    notifyListeners();
  }

  /// 创建新大纲
  Future<Outline> createOutline({
    required String title,
    required List<OutlineSection> sections,
    int totalWordCount = 2000,
  }) async {
    final newOutline = Outline.create(
      title: title,
      sections: sections,
      totalWordCount: totalWordCount,
    );
    
    _outlines.add(newOutline);
    await Outline.save(newOutline);
    
    _currentOutline = newOutline;
    notifyListeners();
    
    return newOutline;
  }

  /// 更新当前大纲
  Future<void> updateCurrentOutline({
    String? title,
    List<OutlineSection>? sections,
    String? status,
    String? userNotes,
    int? totalWordCount,
  }) async {
    if (_currentOutline == null) return;
    
    int calculatedTotalWordCount = sections != null 
        ? sections.map((s) => s.wordCount).reduce((a, b) => a + b) 
        : _currentOutline!.totalWordCount;
    
    final updated = Outline(
      id: _currentOutline!.id,
      title: title ?? _currentOutline!.title,
      totalWordCount: totalWordCount ?? calculatedTotalWordCount,
      createdAt: _currentOutline!.createdAt,
      status: status ?? _currentOutline!.status,
      sections: sections ?? _currentOutline!.sections,
      userNotes: userNotes ?? _currentOutline!.userNotes,
    );
    
    _currentOutline = updated;
    // 同步回写内存列表：页面下次刷新前也能读到最新值
    final idx = _outlines.indexWhere((o) => o.id == updated.id);
    if (idx >= 0) {
      _outlines[idx] = updated;
    } else {
      _outlines.add(updated);
    }
    await Outline.save(updated);

    notifyListeners();
  }

  /// 按 id 删除大纲（不依赖先选中，列表页删除用这个）
  Future<void> deleteOutlineById(String id) async {
    await Outline.delete(id);
    _outlines.removeWhere((o) => o.id == id);
    if (_currentOutline?.id == id) _currentOutline = null;
    notifyListeners();
  }

  /// 删除当前大纲
  Future<void> deleteCurrentOutline() async {
    if (_currentOutline == null) return;
    await deleteOutlineById(_currentOutline!.id);
  }

  /// 选择大纲
  Future<void> selectOutline(Outline outline) async {
    _currentOutline = outline;
    notifyListeners();
  }

  /// 获取大纲章节列表
  List<OutlineSection> getSections() {
    return _currentOutline?.sections ?? [];
  }

  /// 更新章节
  Future<void> updateSection(OutlineSection section) async {
    if (_currentOutline == null) return;
    
    final sections = List<OutlineSection>.from(_currentOutline!.sections);
    final index = sections.indexWhere((s) => s.id == section.id);
    if (index >= 0) {
      sections[index] = section;
      _currentOutline = Outline(
        id: _currentOutline!.id,
        title: _currentOutline!.title,
        totalWordCount: sections.map((s) => s.wordCount).reduce((a, b) => a + b),
        createdAt: _currentOutline!.createdAt,
        status: _currentOutline!.status,
        sections: sections,
        userNotes: _currentOutline!.userNotes,
      );
      await Outline.save(_currentOutline!);
      notifyListeners();
    }
  }

  /// 添加章节
  Future<void> addSection({
    required String title,
    int wordCount = 500,
  }) async {
    if (_currentOutline == null) return;
    
    final sections = List<OutlineSection>.from(_currentOutline!.sections);
    final newSection = OutlineSection.create(
      title: title,
      wordCount: wordCount,
    );
    sections.add(newSection);
    
    _currentOutline = Outline(
      id: _currentOutline!.id,
      title: _currentOutline!.title,
      totalWordCount: sections.map((s) => s.wordCount).reduce((a, b) => a + b),
      createdAt: _currentOutline!.createdAt,
      status: _currentOutline!.status,
      sections: sections,
      userNotes: _currentOutline!.userNotes,
    );
    await Outline.save(_currentOutline!);
    notifyListeners();
  }

  /// 删除章节
  Future<void> removeSection(String sectionId) async {
    if (_currentOutline == null) return;
    
    final sections = List<OutlineSection>.from(_currentOutline!.sections);
    sections.removeWhere((s) => s.id == sectionId);
    
    _currentOutline = Outline(
      id: _currentOutline!.id,
      title: _currentOutline!.title,
      totalWordCount: sections.map((s) => s.wordCount).reduce((a, b) => a + b),
      createdAt: _currentOutline!.createdAt,
      status: _currentOutline!.status,
      sections: sections,
      userNotes: _currentOutline!.userNotes,
    );
    await Outline.save(_currentOutline!);
    notifyListeners();
  }

  /// 保存大纲为 TXT 文件（真正写盘，返回完整路径）
  Future<String> saveAsTxt() async {
    if (_currentOutline == null) {
      throw Exception('没有选中的大纲');
    }

    final outline = _currentOutline!;
    final safeTitle = outline.title
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final timestamp = DateTime.now().toString().replaceAll(':', '-');
    final fileName = '${safeTitle.isEmpty ? '未命名大纲' : safeTitle}_$timestamp.txt';

    // 构建文件内容
    final content = '''
# 大纲文件：$fileName

## 基本信息
- 标题：${outline.title}
- 创建时间：${outline.createdAt.toString().replaceAll('T', ' ').replaceAll('Z', '')}
- 总字数要求：${outline.totalWordCount} 字
- 状态：${outline.status}
- 备注：${outline.userNotes.isNotEmpty ? outline.userNotes : '无'}

---

## 章节结构

${outline.sections.isEmpty ? '暂无章节' : ''}
${outline.sections.map((section) => '''
### ${section.title}
- 字数要求：${section.wordCount} 字
- 状态：${section.status}
${section.content.isNotEmpty ? '- 内容：${section.content}' : ''}
${section.aiSuggestions.isNotEmpty ? '- AI 建议：${section.aiSuggestions.join(', ')}' : ''}
''').join('\n')}

---
生成时间：${DateTime.now().toString().replaceAll('T', ' ').replaceAll('Z', '')}
''';

    // 写到 文档/写作/大纲/（目录不存在自动创建）
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final sep = Platform.pathSeparator;
    final dir = Directory('$home${sep}Documents${sep}写作${sep}大纲$sep');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File('${dir.path}$fileName');
    await file.writeAsString(content, flush: true);
    return file.path;
  }
}
