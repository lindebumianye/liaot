import 'dart:convert';
import 'package:dio/dio.dart';

/// 一个「自定义接入点」的全部配置。应用内不预置任何厂商地址或模型。
class ProviderConfig {
  final String id;
  final String name;
  final String baseUrl; // 填到 /v1 那一层，或直接填完整 /chat/completions
  final String apiKey;
  final String model;
  final double temperature;
  final String authScheme; // bearer / none
  final String extraHeaders; // JSON 字符串，自定义请求头，会覆盖默认头

  const ProviderConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.temperature = 0.7,
    this.authScheme = 'bearer',
    this.extraHeaders = '',
  });

  ProviderConfig copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? apiKey,
    String? model,
    double? temperature,
    String? authScheme,
    String? extraHeaders,
  }) =>
      ProviderConfig(
        id: id ?? this.id,
        name: name ?? this.name,
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
        temperature: temperature ?? this.temperature,
        authScheme: authScheme ?? this.authScheme,
        extraHeaders: extraHeaders ?? this.extraHeaders,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'temperature': temperature,
        'authScheme': authScheme,
        'extraHeaders': extraHeaders,
      };

  factory ProviderConfig.fromJson(Map<String, dynamic> j) => ProviderConfig(
        id: j['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: j['name'] as String? ?? '未命名',
        baseUrl: j['baseUrl'] as String? ?? '',
        apiKey: j['apiKey'] as String? ?? '',
        model: j['model'] as String? ?? '',
        temperature: (j['temperature'] as num?)?.toDouble() ?? 0.7,
        authScheme: j['authScheme'] as String? ?? 'bearer',
        extraHeaders: j['extraHeaders'] as String? ?? '',
      );
}

class LlmException implements Exception {
  final String message;
  LlmException(this.message);
  @override
  String toString() => message;
}

class LlmClient {
  final Dio _dio;

  LlmClient()
      : _dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(minutes: 5), // SSE 长连接
          sendTimeout: const Duration(seconds: 30),
        ));

  /// 地址规范化：不猜测、不自动补 /v1，避免把非标准路径改错。
  /// 只做「去尾斜杠 → 去掉 /chat/completions 后缀」这一步，得到根地址。
  static String resolveBase(String baseUrl) {
    var u = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (u.isEmpty) throw LlmException('请填写服务地址');
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      throw LlmException('服务地址需以 http:// 或 https:// 开头');
    }
    const suffix = '/chat/completions';
    if (u.endsWith(suffix)) {
      u = u.substring(0, u.length - suffix.length).replaceAll(RegExp(r'/+$'), '');
    }
    return u;
  }

  static String resolveUrl(String baseUrl) => '${resolveBase(baseUrl)}/chat/completions';
  static String resolveModelsUrl(String baseUrl) => '${resolveBase(baseUrl)}/models';

  Map<String, String> _headers(ProviderConfig c, {bool stream = true}) {
    final h = <String, String>{
      'Content-Type': 'application/json',
      if (stream) 'Accept': 'text/event-stream',
      if (c.authScheme == 'bearer' && c.apiKey.isNotEmpty)
        'Authorization': 'Bearer ${c.apiKey}',
    };
    if (c.extraHeaders.trim().isNotEmpty) {
      final parsed = jsonDecode(c.extraHeaders);
      if (parsed is! Map) throw LlmException('自定义请求头需为 JSON 对象');
      parsed.forEach((k, v) => h[k.toString()] = v.toString());
    }
    return h;
  }

  Map<String, dynamic> _body(ProviderConfig c, List<Map<String, String>> messages,
          {bool stream = true, int? maxTokens}) =>
      {
        'model': c.model,
        'messages': messages, // 多轮上下文 = 每次带上完整历史
        'stream': stream,
        'temperature': c.temperature,
        if (maxTokens != null) 'max_tokens': maxTokens,
      };

  /// 拉取模型列表：GET <根地址>/models，取 data[].id。
  /// 用当前接入点的鉴权配置，没保存也能在编辑页先试。
  Future<List<String>> fetchModels(ProviderConfig c) async {
    try {
      final r = await _dio.get(
        resolveModelsUrl(c.baseUrl),
        options: Options(headers: _headers(c, stream: false)),
      );
      if (r.statusCode != 200) throw LlmException('HTTP ${r.statusCode}');
      final d = r.data;
      final data = (d is Map) ? d['data'] : null;
      if (data is! List) {
        throw LlmException('响应里没有 data 数组，确认服务端支持 GET /models');
      }
      final ids = data
          .whereType<Map>()
          .map((e) => e['id']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
      if (ids.isEmpty) throw LlmException('模型列表为空');
      return ids;
    } on DioException catch (e) {
      throw LlmException(_errorText(e));
    }
  }

  /// 连通性测试：发一条最小非流式请求，把服务端错误原文带回来方便排错。
  Future<String> testConnection(ProviderConfig c) async {
    if (c.model.isEmpty) throw LlmException('请填写模型名');
    try {
      final r = await _dio.post(
        resolveUrl(c.baseUrl),
        options: Options(headers: _headers(c, stream: false)),
        data: _body(c, [
          {'role': 'user', 'content': 'hi'}
        ], stream: false, maxTokens: 16),
      );
      if (r.statusCode != 200 && r.statusCode != 201) {
        throw LlmException('HTTP ${r.statusCode}');
      }
      final d = r.data;
      if (d is Map && (d['choices'] as List?)?.isNotEmpty == true) {
        return '连通成功 · 模型 ${c.model}';
      }
      if (d is Map && d['error'] != null) {
        throw LlmException('服务端返回：${d['error']}');
      }
      throw LlmException('响应结构不像 OpenAI 兼容接口，请检查地址');
    } on DioException catch (e) {
      throw LlmException(_errorText(e));
    }
  }

  String _errorText(DioException e) {
    if (e.type == DioExceptionType.cancel) return '已取消';
    final d = e.response?.data;
    if (d is Map) {
      final err = d['error'];
      if (err is Map && err['message'] != null) {
        return 'HTTP ${e.response?.statusCode}：${err['message']}';
      }
      if (err != null) return 'HTTP ${e.response?.statusCode}：$err';
      if (d['message'] != null) return 'HTTP ${e.response?.statusCode}：${d['message']}';
    }
    if (d is String && d.isNotEmpty) {
      return 'HTTP ${e.response?.statusCode}：${d.length > 160 ? d.substring(0, 160) : d}';
    }
    return '网络错误（${e.type.name}）：${e.message}';
  }

  /// 返回逐 token 文本流；取消 CancelToken 即「停止生成」。
  Stream<String> chatStream({
    required ProviderConfig config,
    required List<Map<String, String>> messages,
    CancelToken? cancelToken,
  }) async* {
    if (config.model.isEmpty) throw LlmException('请先在接入点里填模型名');

    late Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        resolveUrl(config.baseUrl),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream, // 关键：拿字节流而非等整段回包
          headers: _headers(config),
        ),
        data: _body(config, messages),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      throw LlmException(_errorText(e));
    } on LlmException {
      rethrow;
    }

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw LlmException('HTTP ${response.statusCode}');
    }
    final body = response.data;
    if (body == null) throw LlmException('空响应');

    // utf8.decoder 处理被 TCP 分片切断的中文；LineSplitter 拼接半行
    final lines =
        utf8.decoder.bind(body.stream).transform(const LineSplitter());

    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue; // 忽略 event: / id: / 注释行
        final data = line.substring(5).trim();
        if (data == '[DONE]') return;
        if (data.isEmpty) continue;

        final json = jsonDecode(data);
        if (json is! Map) continue;
        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final first = choices.first;
        if (first is! Map) continue;

        // 标准流式用 delta；少数自建网关回 message，这里做兜底
        final part = (first['delta'] ?? first['message']);
        if (part is! Map) continue;
        final content = part['content'];
        if (content is String && content.isNotEmpty) {
          yield content;
        } else if (content is List) {
          // 多模态分片：[{"type":"text","text":"..."}]
          for (final seg in content) {
            if (seg is Map && seg['text'] is String) yield seg['text'] as String;
          }
        }
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      throw LlmException(_errorText(e));
    } on FormatException {
      throw LlmException('流式数据解析失败：确认端点兼容 OpenAI 协议');
    }
  }
}
