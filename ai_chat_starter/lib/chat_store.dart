import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class ChatMessage {
  final String role; // user / assistant
  String content;
  ChatMessage(this.role, this.content);

  Map<String, dynamic> toJson() => {'role': role, 'content': content};

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        j['role'] as String? ?? 'user',
        j['content'] as String? ?? '',
      );
}

class ChatSession {
  final String id;
  String title;
  List<ChatMessage> messages;
  final int createdAt;

  ChatSession({
    required this.id,
    required this.title,
    List<ChatMessage>? messages,
    required this.createdAt,
  }) : messages = messages ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt,
        'messages': messages.map((e) => e.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> j) => ChatSession(
        id: j['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
        title: j['title'] as String? ?? '新会话',
        createdAt: j['createdAt'] as int? ?? 0,
        messages: (j['messages'] as List? ?? [])
            .whereType<Map>()
            .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );

  static ChatSession create() => ChatSession(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: '新会话',
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
}

/// 多会话本地持久化：会话列表、消息、当前选中项。
class ChatStore {
  static const _kSessions = 'chat_sessions_v1';
  static const _kActive = 'active_session_id';

  Future<List<ChatSession>> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kSessions);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => ChatSession.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<ChatSession> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kSessions, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  Future<String?> activeId() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kActive);
  }

  Future<void> setActiveId(String? id) async {
    final sp = await SharedPreferences.getInstance();
    if (id == null) {
      await sp.remove(_kActive);
    } else {
      await sp.setString(_kActive, id);
    }
  }

  /// 保证至少有一个会话，返回当前应选中的会话 id。
  Future<String> ensureActive(List<ChatSession> list) async {
    if (list.isEmpty) {
      final s = ChatSession.create();
      list.add(s);
      await save(list);
      await setActiveId(s.id);
      return s.id;
    }
    final id = await activeId();
    for (final s in list) {
      if (s.id == id) return s.id;
    }
    await setActiveId(list.first.id);
    return list.first.id;
  }

  /// 写入某会话的消息；若是默认标题，用第一条用户消息自动生成标题。
  Future<void> updateMessages(String sessionId, List<ChatMessage> messages) async {
    final list = await load();
    for (final s in list) {
      if (s.id != sessionId) continue;
      s.messages = messages.map((e) => ChatMessage(e.role, e.content)).toList();
      if (s.title.isEmpty || s.title == '新会话') {
        for (final m in s.messages) {
          if (m.role == 'user' && m.content.trim().isNotEmpty) {
            s.title = _shortTitle(m.content.trim());
            break;
          }
        }
      }
      break;
    }
    await save(list);
  }

  Future<List<ChatMessage>> loadMessages(String sessionId) async {
    final list = await load();
    for (final s in list) {
      if (s.id == sessionId) return s.messages;
    }
    return [];
  }

  static String _shortTitle(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ');
    // 按 Unicode 码点截断，避免把 emoji / 代理对截成半个字符
    final runes = oneLine.runes.toList();
    if (runes.length <= 14) return oneLine;
    return '${String.fromCharCodes(runes.take(14))}…';
  }
}
