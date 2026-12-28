import '../llm_client.dart';

/// 给用户看的错误信息：一句短中文 + 可展开的技术原文。
class FriendlyError {
  final String short;
  final String detail;
  const FriendlyError(this.short, this.detail);
}

/// 把任意异常翻成「看不懂英文也能知道哪出了问题」的短中文。
/// 原文完整保留在 detail 里，需要排错时点「查看详情」。
FriendlyError friendlyError(Object e) {
  final raw = e.toString();
  final s = e is LlmException ? e.message : raw;
  final lower = s.toLowerCase();

  // 1) LlmClient 已经翻好的中文提示，取第一句即可，避免太长
  if (e is LlmException) {
    final first = s.split(RegExp(r'[。；\n]')).firstWhere(
        (x) => x.trim().isNotEmpty, orElse: () => s);
    return FriendlyError(_soft(first), s);
  }
  if (e is FormatException || lower.contains('formatexception') ||
      lower.contains('unexpected character') ||
      lower.contains('unexpected end of input') ||
      lower.contains('unterminated string') ||
      lower.contains('unterminated')) {
    return FriendlyError(
        '模型返回的内容格式不对，本次修改没有应用；可重试或换一个模型', raw);
  }
  if (lower.contains('connectionerror') || lower.contains('connection errored') ||
      lower.contains('connection refused') || lower.contains('socketexception') ||
      lower.contains('failed host lookup') || lower.contains('connection reset')) {
    return FriendlyError(
        '连不上模型服务：请确认本地服务已启动，或检查接入点地址', raw);
  }
  if (lower.contains('timeout') || lower.contains('超时')) {
    return FriendlyError('等待超时：模型生成太久或连接中断，可点停止后重试', raw);
  }
  if (lower.contains('401') || lower.contains('403') ||
      lower.contains('unauthorized')) {
    return FriendlyError('鉴权失败：请检查 API Key 与 Bearer 开关', raw);
  }
  if (lower.contains('404') || lower.contains('not found')) {
    return FriendlyError('找不到接口或模型：请检查服务地址与模型名', raw);
  }
  if (lower.contains('429')) {
    return FriendlyError('请求太频繁或额度不足，稍等片刻再试', raw);
  }
  if (lower.contains('cancel') || lower.contains('已取消')) {
    return FriendlyError('已停止，未修改任何内容', raw);
  }
  if (lower.contains('500') || lower.contains('502') ||
      lower.contains('503') || lower.contains('504')) {
    return FriendlyError('模型服务端出错，稍后重试或换一个接入点', raw);
  }
  return FriendlyError('生成失败，请重试或到「请求诊断」查看原因', s);
}

String _soft(String s) => s.trim().isEmpty ? '生成失败，请重试' : s.trim();
