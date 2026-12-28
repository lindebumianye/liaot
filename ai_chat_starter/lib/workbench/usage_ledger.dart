import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../llm_client.dart';
import 'entities.dart';
import 'workbench_store.dart';

/// 全局调用账本：所有 AI 调用（含日常聊天、核验、想法速成、AI 面板）都记一条，
/// 存到 SharedPreferences；与作品关联的调用同时写进 WbWork.usages。
/// 这样「记录每次 AI 调用」成立，而作品维度的统计也不会被聊天污染。
class UsageLedger {
  static const _kKey = 'usage_ledger';
  static const _kMax = 500;

  static Future<List<UsageRecord>> all() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kKey);
    if (s == null || s.isEmpty) return [];
    try {
      return (jsonDecode(s) as List)
          .whereType<Map>()
          .map((e) => UsageRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 记一次调用。[work] / [store] 非空时同步写入该作品的 usages。
  static Future<void> log({
    WorkbenchStore? store,
    WbWork? work,
    required String scope,
    ProviderConfig? config,
    required StreamMetrics metrics,
    required String prompt,
    String result = 'ok',
    String? error,
    String? sessionId,
  }) async {
    metrics.finish();
    final r = UsageRecord(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      at: metrics.startedAt,
      providerName: config?.name ?? '',
      model: config?.model ?? '',
      scope: scope,
      inputTokens: metrics.promptTokens ??
          StreamMetrics.estimateTokens(prompt),
      outputTokens: metrics.outputTokens,
      exact: metrics.hasExactUsage,
      ttftMs: metrics.ttftMs,
      elapsedMs: metrics.elapsedMs,
      tokensPerSecond: metrics.tokensPerSecond,
      result: result,
      error: error,
      sessionId: sessionId,
    );
    await _appendGlobal(r);
    if (store != null && work != null) await store.addUsage(work, r);
  }

  static Future<void> _appendGlobal(UsageRecord r) async {
    final sp = await SharedPreferences.getInstance();
    final list = await all();
    list.add(r);
    if (list.length > _kMax) list.removeRange(0, list.length - _kMax);
    await sp.setString(
        _kKey, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  /// 清空全局账本（诊断面板里可手动清）。
  static Future<void> clear() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kKey);
  }
}
