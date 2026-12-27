import 'package:flutter/material.dart';
import 'dart:convert';
import 'outline_store.dart';
import 'writing_store.dart';

/// 作品数据结构
class Work {
  final String id;
  final String title;
  final String type;
  final String status;
  final DateTime createdAt;
  final DateTime? lastUpdated;
  
  // 作品专属大纲
  Outline? outline;
  
  // 作品专属章节
  final List<ChapterContent> chapters;
  
  // 作品专属设置
  final WorkSettings settings;
  
  // 统计信息
  final WorkStatistics statistics;
  
  Work({
    required this.id,
    required this.title,
    required this.type,
    required this.status,
    required this.createdAt,
    this.lastUpdated,
    this.outline,
    this.chapters = const [],
    required this.settings,
    required this.statistics,
  });
  
  /// 从 JSON 字符串创建作品
  factory Work.fromJson(String jsonString) {
    final json = jsonDecode(jsonString);
    return Work(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      type: json['type'] ?? '',
      status: json['status'] ?? '',
      createdAt: DateTime.parse(json['createdAt']),
      lastUpdated: json['lastUpdated'] != null 
          ? DateTime.parse(json['lastUpdated']) 
          : null,
      outline: json['outline'] != null 
          ? Outline.fromJson(json['outline']) 
          : null,
      chapters: (json['chapters'] as List<dynamic>? ?? [])
          .map((c) => ChapterContent.fromJson(c))
          .toList(),
      settings: WorkSettings.fromJson(json['settings'] ?? {}),
      statistics: WorkStatistics.fromJson(json['statistics'] ?? {}),
    );
  }
  
  /// 转换为 JSON 对象
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'type': type,
      'status': status,
      'createdAt': createdAt.toIso8601String(),
      'lastUpdated': lastUpdated?.toIso8601String(),
      'outline': outline?.toJson(),
      'chapters': chapters.map((c) => c.toJson()).toList(),
      'settings': settings.toJson(),
      'statistics': statistics.toJson(),
    };
  }
  
  /// 创建空作品
  factory Work.empty() {
    return Work(
      id: '',
      title: '',
      type: '',
      status: '',
      createdAt: DateTime.now(),
      settings: WorkSettings.empty(),
      statistics: WorkStatistics.empty(),
    );
  }
  
  /// 计算作品总字数
  int get totalWordCount {
    int total = 0;
    for (var chapter in chapters) {
      total += chapter.wordCount;
    }
    return total;
  }
  
  /// 计算章节数量
  int get chapterCount => chapters.length;
  
  /// 计算完成度百分比
  double get completionPercent {
    if (chapters.isEmpty) return 0.0;
    int totalTarget = chapters.fold<int>(0, (sum, c) => sum + c.targetWordCount);
    if (totalTarget == 0) return 0.0;
    return totalWordCount / totalTarget;
  }
  
  /// 获取未完成章节数量
  int get unfinishedChapterCount {
    return chapters.where((c) => c.status != 'completed').length;
  }
  
  @override
  String toString() {
    return 'Work(id: $id, title: $title, type: $type, status: $status)';
  }
}

/// 作品类型枚举
enum WorkType {
  novel,      // 小说
  thesis,     // 论文
  report,     // 报告
  script,     // 剧本
  blog,       // 博客
  other;      // 其他
  
  String get displayName {
    switch (this) {
      case WorkType.novel:
        return '小说';
      case WorkType.thesis:
        return '论文';
      case WorkType.report:
        return '报告';
      case WorkType.script:
        return '剧本';
      case WorkType.blog:
        return '博客';
      case WorkType.other:
        return '其他';
    }
  }
}

/// 作品状态枚举
enum WorkStatus {
  draft,      // 草稿
  in_progress, // 进行中
  completed,  // 已完成
  archived;   // 已归档
  
  String get displayName {
    switch (this) {
      case WorkStatus.draft:
        return '草稿';
      case WorkStatus.in_progress:
        return '进行中';
      case WorkStatus.completed:
        return '已完成';
      case WorkStatus.archived:
        return '已归档';
    }
  }
  
  Color get color {
    switch (this) {
      case WorkStatus.draft:
        return Colors.grey;
      case WorkStatus.in_progress:
        return Colors.orange;
      case WorkStatus.completed:
        return Colors.green;
      case WorkStatus.archived:
        return Colors.blue;
    }
  }
  
  IconData get icon {
    switch (this) {
      case WorkStatus.draft:
        return Icons.book_outlined;
      case WorkStatus.in_progress:
        return Icons.book;
      case WorkStatus.completed:
        return Icons.check_circle;
      case WorkStatus.archived:
        return Icons.archive;
    }
  }
}

/// 作品设置
class WorkSettings {
  final String savePath;
  final String outlineFormat;  // .txt, .md
  final String chapterFormat;  // .txt, .md, .docx
  final double fontSize;
  final Color themeColor;
  final int defaultTargetWordCount;
  final String workingHours;
  final bool enableReminders;
  
  const WorkSettings({
    this.savePath = 'D:/文档/写作/',
    this.outlineFormat = '.txt',
    this.chapterFormat = '.txt',
    this.fontSize = 16.0,
    this.themeColor = Colors.blue,
    this.defaultTargetWordCount = 1000,
    this.workingHours = '9:00-18:00',
    this.enableReminders = false,
  });
  
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkSettings &&
          runtimeType == other.runtimeType &&
          savePath == other.savePath &&
          outlineFormat == other.outlineFormat &&
          chapterFormat == other.chapterFormat &&
          fontSize == other.fontSize &&
          themeColor == other.themeColor &&
          defaultTargetWordCount == other.defaultTargetWordCount;
  
  @override
  int get hashCode =>
      savePath.hashCode ^
      outlineFormat.hashCode ^
      chapterFormat.hashCode ^
      fontSize.hashCode ^
      themeColor.hashCode ^
      defaultTargetWordCount.hashCode;
  
  /// 获取工厂方法创建的空设置
  static WorkSettings empty() {
    return WorkSettings(
      savePath: 'D:/文档/写作/',
      outlineFormat: '.txt',
      chapterFormat: '.txt',
      fontSize: 16.0,
      themeColor: Colors.blue,
      defaultTargetWordCount: 1000,
      workingHours: '9:00-18:00',
      enableReminders: false,
    );
  }
  
  Map<String, dynamic> toJson() {
    return {
      'savePath': savePath,
      'outlineFormat': outlineFormat,
      'chapterFormat': chapterFormat,
      'fontSize': fontSize,
      'themeColor': themeColor.value,
      'defaultTargetWordCount': defaultTargetWordCount,
      'workingHours': workingHours,
      'enableReminders': enableReminders,
    };
  }
  
  factory WorkSettings.fromJson(Map<String, dynamic> json) {
    return WorkSettings(
      savePath: json['savePath'] ?? 'D:/文档/写作/',
      outlineFormat: json['outlineFormat'] ?? '.txt',
      chapterFormat: json['chapterFormat'] ?? '.txt',
      fontSize: (json['fontSize'] ?? 16.0).toDouble(),
      themeColor: Color(json['themeColor'] ?? Colors.blue.value),
      defaultTargetWordCount: json['defaultTargetWordCount'] ?? 1000,
      workingHours: json['workingHours'] ?? '9:00-18:00',
      enableReminders: json['enableReminders'] ?? false,
    );
  }
}

/// 作品统计信息
class WorkStatistics {
  final int totalWordCount;
  final int targetWordCount;
  final double completionPercent;
  final int chapterCount;
  final int unfinishedChapterCount;
  final DateTime? firstWriteTime;
  final DateTime? lastWriteTime;
  final double avgWritingSpeed;
  
  const WorkStatistics({
    this.totalWordCount = 0,
    this.targetWordCount = 0,
    this.completionPercent = 0.0,
    this.chapterCount = 0,
    this.unfinishedChapterCount = 0,
    this.firstWriteTime,
    this.lastWriteTime,
    this.avgWritingSpeed = 0.0,
  });
  
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkStatistics &&
          runtimeType == other.runtimeType &&
          totalWordCount == other.totalWordCount &&
          targetWordCount == other.targetWordCount &&
          completionPercent == other.completionPercent;
  
  @override
  int get hashCode =>
      totalWordCount.hashCode ^
      targetWordCount.hashCode ^
      completionPercent.hashCode;
  
  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'totalWordCount': totalWordCount,
      'targetWordCount': targetWordCount,
      'completionPercent': completionPercent,
      'chapterCount': chapterCount,
      'unfinishedChapterCount': unfinishedChapterCount,
      'firstWriteTime': firstWriteTime?.toIso8601String(),
      'lastWriteTime': lastWriteTime?.toIso8601String(),
      'avgWritingSpeed': avgWritingSpeed,
    };
  }
  
  /// 获取工厂方法创建的空统计
  static WorkStatistics empty() {
    return WorkStatistics(
      totalWordCount: 0,
      targetWordCount: 0,
      completionPercent: 0.0,
      chapterCount: 0,
      unfinishedChapterCount: 0,
      firstWriteTime: null,
      lastWriteTime: null,
      avgWritingSpeed: 0.0,
    );
  }
  
  /// 从 JSON 反序列化
  factory WorkStatistics.fromJson(Map<String, dynamic> json) {
    return WorkStatistics(
      totalWordCount: json['totalWordCount'] ?? 0,
      targetWordCount: json['targetWordCount'] ?? 0,
      completionPercent: json['completionPercent'] ?? 0.0,
      chapterCount: json['chapterCount'] ?? 0,
      unfinishedChapterCount: json['unfinishedChapterCount'] ?? 0,
      firstWriteTime: json['firstWriteTime'] != null
          ? DateTime.parse(json['firstWriteTime'])
          : null,
      lastWriteTime: json['lastWriteTime'] != null
          ? DateTime.parse(json['lastWriteTime'])
          : null,
      avgWritingSpeed: json['avgWritingSpeed'] ?? 0.0,
    );
  }
}

/// 章节内容数据结构
class ChapterContent {
  final String id;
  final String title;
  final String content;
  final int wordCount;
  final String status;  // draft, in_progress, completed
  final int targetWordCount;
  
  ChapterContent({
    required this.id,
    required this.title,
    required this.content,
    required this.wordCount,
    required this.status,
    required this.targetWordCount,
  });
  
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChapterContent &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          wordCount == other.wordCount &&
          status == other.status;
  
  @override
  int get hashCode =>
      id.hashCode ^
      title.hashCode ^
      wordCount.hashCode ^
      status.hashCode;
  
  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'wordCount': wordCount,
      'status': status,
      'targetWordCount': targetWordCount,
    };
  }
  
  /// 从 JSON 反序列化
  factory ChapterContent.fromJson(Map<String, dynamic> json) {
    return ChapterContent(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      content: json['content'] ?? '',
      wordCount: json['wordCount'] ?? 0,
      status: json['status'] ?? 'draft',
      targetWordCount: json['targetWordCount'] ?? 0,
    );
  }
}

/// 转换为 JSON 字符串
String toJson(Work work) {
  final json = work.toJson();
  return jsonEncode(json);
}
