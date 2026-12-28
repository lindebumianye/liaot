import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';

/// 章节内容数据结构
class ChapterContent {
  final String id;
  final String title;
  final String sectionTitle; // 所属章节标题
  final String content;
  final int wordCount;
  final int targetWordCount;
  String status; // 'draft', 'completed'
  DateTime? createdAt;
  DateTime? updatedAt;
  
  final String? savePath;
  final String? fileName;
  final String? fileType;

  ChapterContent({
    required this.id,
    required this.title,
    required this.sectionTitle,
    this.content = '',
    this.wordCount = 0,
    this.targetWordCount = 500,
    this.status = 'draft',
    this.createdAt,
    this.updatedAt,
    this.savePath,
    this.fileName,
    this.fileType = '.txt',
  });

  /// 从 JSON 反序列化
  factory ChapterContent.fromJson(Map<String, dynamic> json) {
    return ChapterContent(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      sectionTitle: json['section_title'] ?? '',
      content: json['content'] ?? '',
      wordCount: json['word_count'] ?? 0,
      targetWordCount: json['target_word_count'] ?? 500,
      status: json['status'] ?? 'draft',
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : null,
      savePath: json['save_path'],
      fileName: json['file_name'],
      fileType: json['file_type'] ?? '.txt',
    );
  }

  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'section_title': sectionTitle,
      'content': content,
      'word_count': wordCount,
      'target_word_count': targetWordCount,
      'status': status,
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
      'save_path': savePath,
      'file_name': fileName,
      'file_type': fileType,
    };
  }

  /// 创建新的 ChapterContent
  factory ChapterContent.create({
    required String sectionTitle,
    int targetWordCount = 500,
    String? savePath,
  }) {
    final id = 'chapter_${DateTime.now().millisecondsSinceEpoch}';
    return ChapterContent(
      id: id,
      title: sectionTitle,
      sectionTitle: sectionTitle,
      targetWordCount: targetWordCount,
      savePath: savePath,
    );
  }
}

/// WritingStore - 写作状态管理（全局单例：所有页面共享同一份数据）
class WritingStore extends ChangeNotifier {
  static final WritingStore _instance = WritingStore._();
  factory WritingStore() => _instance;
  WritingStore._() {
    _loadData();
  }

  static String _fallbackSavePath() {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final sep = Platform.pathSeparator;
    return home + sep + 'Documents' + sep + '写作' + sep;
  }

  final List<ChapterContent> _contents = [];
  ChapterContent? _currentContent;
  bool _isLoading = true;

  /// 保存路径配置（默认可移植：我的文档/写作/，可在设置里改为任意目录）
  String _defaultSavePath = _fallbackSavePath();
  String _fileFormat = '.txt';

  List<ChapterContent> get contents => List.unmodifiable(_contents);
  ChapterContent? get currentContent => _currentContent;
  bool get isLoading => _isLoading;

  String get defaultSavePath => _defaultSavePath;
  String get fileFormat => _fileFormat;

  /// 加载所有数据
  Future<void> _loadData() async {
    _isLoading = true;
    notifyListeners();
    
    try {
      // 加载章节内容
      final contentsJson = await _loadChapterContents();
      _contents.clear();
      _contents.addAll(contentsJson);
      notifyListeners();
      
      // 加载保存路径配置
      await _loadConfig();
    } catch (e) {
      debugPrint('加载写作数据失败：$e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// 加载章节内容列表
  Future<List<ChapterContent>> _loadChapterContents() async {
    final prefs = await SharedPreferences.getInstance();
    final contentsJson = prefs.getString('chapter_contents');
    if (contentsJson == null) return [];
    return json.decode(contentsJson).map((json) => ChapterContent.fromJson(json)).toList();
  }

  /// 加载配置
  Future<void> _loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPath = prefs.getString('default_save_path');
    _defaultSavePath = (savedPath == null || savedPath.trim().isEmpty)
        ? _fallbackSavePath()
        : savedPath.trim();
    // 迁移旧版硬编码路径：无 D 盘的机器会写盘失败
    if (_defaultSavePath.startsWith('D:/文档/写作/') ||
        _defaultSavePath.startsWith('D:\\文档\\写作\\')) {
      _defaultSavePath = _fallbackSavePath();
      await prefs.setString('default_save_path', _defaultSavePath);
    }
    _fileFormat = prefs.getString('file_format') ?? '.txt';
    notifyListeners();
  }

  /// 刷新数据
  Future<void> refresh() async {
    await _loadData();
  }

  /// 获取所有章节内容
  List<ChapterContent> getAllContents() {
    return List.unmodifiable(_contents);
  }

  /// 获取当前选中的内容
  ChapterContent? getCurrentContent() {
    return _currentContent;
  }

  /// 设置当前内容
  void setCurrentContent(ChapterContent? content) {
    _currentContent = content;
    notifyListeners();
  }

  /// 创建新的章节内容
  Future<ChapterContent> createContent({
    required String sectionTitle,
    int targetWordCount = 500,
    String? savePath,
  }) async {
    final newContent = ChapterContent.create(
      sectionTitle: sectionTitle,
      targetWordCount: targetWordCount,
      savePath: savePath,
    );
    
    _contents.add(newContent);
    await _saveChapterContents();
    
    _currentContent = newContent;
    notifyListeners();
    
    return newContent;
  }

  /// 更新当前内容
  Future<void> updateCurrentContent({
    String? title,
    String? sectionTitle,
    String? content,
    int? targetWordCount,
    String? status,
    String? savePath,
    String? fileName,
  }) async {
    if (_currentContent == null) return;
    
    final updated = ChapterContent(
      id: _currentContent!.id,
      title: title ?? _currentContent!.title,
      sectionTitle: sectionTitle ?? _currentContent!.sectionTitle,
      content: content ?? _currentContent!.content,
      wordCount: _calculateWordCount(content ?? _currentContent!.content),
      targetWordCount: targetWordCount ?? _currentContent!.targetWordCount,
      status: status ?? _currentContent!.status,
      createdAt: _currentContent!.createdAt,
      updatedAt: DateTime.now(),
      savePath: savePath ?? _currentContent!.savePath,
      fileName: fileName ?? _currentContent!.fileName,
      fileType: _currentContent!.fileType,
    );
    
    final index = _contents.indexWhere((c) => c.id == updated.id);
    if (index >= 0) {
      _contents[index] = updated;
    } else {
      _contents.add(updated);
    }
    
    await _saveChapterContents();
    _currentContent = updated;
    notifyListeners();
  }

  /// 删除当前内容
  Future<void> deleteCurrentContent() async {
    if (_currentContent == null) return;
    
    _contents.removeWhere((c) => c.id == _currentContent!.id);
    _currentContent = null;
    await _saveChapterContents();
    notifyListeners();
  }

  /// 选择内容
  void selectContent(ChapterContent content) {
    _currentContent = content;
    notifyListeners();
  }

  /// 计算字数
  int _calculateWordCount(String content) {
    if (content.isEmpty) return 0;
    // 简单计算：中文字符、英文字母、数字都算一个字
    return content.length;
  }

  /// 保存章节内容列表
  Future<void> _saveChapterContents() async {
    final prefs = await SharedPreferences.getInstance();
    final contentsJson = json.encode(_contents.map((c) => c.toJson()).toList());
    await prefs.setString('chapter_contents', contentsJson);
  }

  /// 更新保存路径配置
  Future<void> updateSavePath(String path) async {
    _defaultSavePath = path;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_save_path', path);
    notifyListeners();
  }

  /// 更新文件格式配置
  Future<void> updateFileFormat(String format) async {
    _fileFormat = format;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('file_format', format);
    notifyListeners();
  }

  /// 获取当前内容所属的章节标题
  String getCurrentSectionTitle() {
    return _currentContent?.sectionTitle ?? '';
  }

  /// 获取当前内容的字数
  int getCurrentWordCount() {
    return _currentContent?.wordCount ?? 0;
  }

  /// 获取当前内容的目标字数
  int getCurrentTargetWordCount() {
    return _currentContent?.targetWordCount ?? 500;
  }

  /// 获取当前内容是否完成
  bool isCurrentContentCompleted() {
    return _currentContent?.status == 'completed';
  }

  /// 保存内容为 TXT 文件（真正写盘，返回完整路径）
  Future<Map<String, dynamic>> saveAsTxt() async {
    if (_currentContent == null) {
      throw Exception('没有选中的内容');
    }

    final content = _currentContent!;

    // 生成文件内容
    final fileContent = '''
# ${content.title}
## ${content.sectionTitle}

${content.content}

---
字数：${content.wordCount}
目标字数：${content.targetWordCount}
状态：${content.status}
生成时间：${content.updatedAt != null ? content.updatedAt!.toString().replaceAll('T', ' ').replaceAll('Z', '') : ''}
''';

    // 构建保存路径（目录不存在自动创建）
    var savePath = (content.savePath ?? _defaultSavePath).trim();
    if (savePath.isEmpty) savePath = _defaultSavePath;
    final dir = Directory(savePath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final sep = Platform.pathSeparator;
    final dirPath =
        savePath.endsWith('/') || savePath.endsWith('\\') ? savePath : '$savePath$sep';

    // 文件名去掉 Windows 非法字符
    final rawName = (content.fileName ?? content.title).trim();
    final safeName = rawName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final fileName = '${safeName.isEmpty ? '章节内容' : safeName}_${content.id}${content.fileType ?? _fileFormat}';
    final file = File('$dirPath$fileName');
    await file.writeAsString(fileContent, flush: true);

    return {
      'fullPath': file.path,
      'fileName': fileName,
      'savePath': dirPath,
      'fileType': content.fileType,
      'wordCount': content.wordCount,
    };
  }

  /// 添加 AI 建议
  Future<void> addAISuggestion(String suggestion) async {
    if (_currentContent == null) return;
    
    // 注意：这里需要扩展 ChapterContent 来支持 AI 建议
    // 暂时简化处理
    notifyListeners();
  }

  /// 续写功能
  Future<void> continueWriting(String prompt) async {
    if (_currentContent == null) return;
    
    // TODO: 实现 AI 续写功能
    // 这里应该调用 LLM 生成续写内容
    
    notifyListeners();
  }

  /// 润色功能
  Future<void> polish(String prompt) async {
    if (_currentContent == null) return;
    
    // TODO: 实现 AI 润色功能
    notifyListeners();
  }

  /// 重写功能
  Future<void> rewrite(String prompt) async {
    if (_currentContent == null) return;
    
    // TODO: 实现 AI 重写功能
    notifyListeners();
  }
}
