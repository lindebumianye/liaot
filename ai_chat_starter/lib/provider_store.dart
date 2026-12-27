import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'llm_client.dart';

/// 所有接入点由使用者自己添加，本地保存，应用不内置任何默认端点。
class ProviderStore {
  static const _kList = 'custom_providers';
  static const _kActive = 'active_provider_id';

  Future<List<ProviderConfig>> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kList);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => ProviderConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<ProviderConfig> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _kList, jsonEncode(list.map((e) => e.toJson()).toList()));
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

  /// 取当前生效的接入点；没有配置或选中项失效时返回 null。
  Future<ProviderConfig?> active(List<ProviderConfig> list) async {
    if (list.isEmpty) return null;
    final id = await activeId();
    for (final c in list) {
      if (c.id == id) return c;
    }
    return list.first;
  }
}
