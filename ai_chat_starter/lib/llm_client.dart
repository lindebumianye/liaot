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

/// 流式事件：文本块之外附带 usage / 结束标记，用于 TTFT、tok/s、用量统计。
/// 服务端若在末尾块返回 usage（部分网关需 stream_options.include_usage），优先用精确值。
/// 单次调用的生成参数覆盖：默认只作用于当前作品 + 作用域，不写回接入点配置。
/// 高级参数逐项可空（不填就不发送），避免部分网关因未知字段拒收。
class GenerationSettings {
  final double? temperature;
  final double? topP;
  final int? maxTokens;
  final double? presencePenalty;
  final double? frequencyPenalty;
  final int? seed;
  /// 是否尝试向网关请求精确 usage（stream_options.include_usage）。
  /// 这是「生成设置的记忆项」，不是请求体参数，bodyParams 不会发送它。
  final bool includeUsage;
  /// 是否请求模型关闭思考（Qwen3 等的 chat_template_kwargs.enable_thinking=false）。
  /// 同样是记忆项：由请求层转成 chat_template_kwargs，网关不认会自动降级。
  final bool disableThinking;

  const GenerationSettings({
    this.temperature,
    this.topP,
    this.maxTokens,
    this.presencePenalty,
    this.frequencyPenalty,
    this.seed,
    this.includeUsage = false,
    this.disableThinking = false,
  });

  static const empty = GenerationSettings();

  GenerationSettings copyWith({
    double? temperature,
    double? topP,
    int? maxTokens,
    double? presencePenalty,
    double? frequencyPenalty,
    int? seed,
    bool? includeUsage,
    bool? disableThinking,
    bool clearTemperature = false,
    bool clearTopP = false,
    bool clearMaxTokens = false,
    bool clearPresence = false,
    bool clearFrequency = false,
    bool clearSeed = false,
  }) =>
      GenerationSettings(
        temperature:
            clearTemperature ? null : (temperature ?? this.temperature),
        topP: clearTopP ? null : (topP ?? this.topP),
        maxTokens: clearMaxTokens ? null : (maxTokens ?? this.maxTokens),
        presencePenalty:
            clearPresence ? null : (presencePenalty ?? this.presencePenalty),
        frequencyPenalty:
            clearFrequency ? null : (frequencyPenalty ?? this.frequencyPenalty),
        seed: clearSeed ? null : (seed ?? this.seed),
        includeUsage: includeUsage ?? this.includeUsage,
        disableThinking: disableThinking ?? this.disableThinking,
      );

  Map<String, dynamic> toJson() => {
        if (temperature != null) 'temperature': temperature,
        if (topP != null) 'topP': topP,
        if (maxTokens != null) 'maxTokens': maxTokens,
        if (presencePenalty != null) 'presencePenalty': presencePenalty,
        if (frequencyPenalty != null) 'frequencyPenalty': frequencyPenalty,
        if (seed != null) 'seed': seed,
        'includeUsage': includeUsage,
        'disableThinking': disableThinking,
      };

  factory GenerationSettings.fromJson(Map<String, dynamic> j) =>
      GenerationSettings(
        temperature: (j['temperature'] as num?)?.toDouble(),
        topP: (j['topP'] as num?)?.toDouble(),
        maxTokens: (j['maxTokens'] as num?)?.toInt(),
        presencePenalty: (j['presencePenalty'] as num?)?.toDouble(),
        frequencyPenalty: (j['frequencyPenalty'] as num?)?.toDouble(),
        seed: (j['seed'] as num?)?.toInt(),
        includeUsage: j['includeUsage'] == true,
        disableThinking: j['disableThinking'] == true,
      );

  /// 合并进 OpenAI 兼容请求体；空值不发送。
  Map<String, dynamic> bodyParams() => {
        if (temperature != null) 'temperature': temperature,
        if (topP != null) 'top_p': topP,
        if (maxTokens != null) 'max_tokens': maxTokens,
        if (presencePenalty != null) 'presence_penalty': presencePenalty,
        if (frequencyPenalty != null) 'frequency_penalty': frequencyPenalty,
        if (seed != null) 'seed': seed,
      };

  bool get isEmpty =>
      temperature == null &&
      topP == null &&
      maxTokens == null &&
      presencePenalty == null &&
      frequencyPenalty == null &&
      seed == null;
}

class LlmStreamEvent {
  /// 正式正文（可进 JSON ops 解析 / 聊天气泡）。
  final String content;
  /// 思考内容（reasoning_content / <think>）；只用于进度展示，不进正文与 ops 解析。
  final String reasoning;
  final bool done;
  /// HTTP 连接已建立、准备读 SSE：让界面在思考阶段也有反馈。
  final bool connected;
  /// 本事件对应的原始 SSE 行长度（字节数近似），用于「服务端已输出但还没正式字」的展示。
  final int rawBytes;
  final Map<String, dynamic>? usage;
  const LlmStreamEvent({
    this.content = '',
    this.reasoning = '',
    this.done = false,
    this.connected = false,
    this.rawBytes = 0,
    this.usage,
  });
}

/// 一次调用的实时读数，聊天与工作台共用同一套口径。
class StreamMetrics {
  final DateTime startedAt;
  DateTime? firstTokenAt;
  DateTime? endedAt;
  int outputChars = 0;
  int? promptTokens;
  int? completionTokens;
  int? totalTokens;

  StreamMetrics({DateTime? startedAt})
      : startedAt = startedAt ?? DateTime.now();

  void addContent(String s) => outputChars += s.length;

  void applyUsage(Map<String, dynamic> u) {
    promptTokens = (u['prompt_tokens'] as num?)?.toInt();
    completionTokens = (u['completion_tokens'] as num?)?.toInt();
    totalTokens = (u['total_tokens'] as num?)?.toInt();
  }

  void finish() => endedAt ??= DateTime.now();

  /// 首字延迟（ms）
  int? get ttftMs => firstTokenAt == null
      ? null
      : firstTokenAt!.difference(startedAt).inMilliseconds;

  int? get elapsedMs => endedAt == null
      ? null
      : endedAt!.difference(startedAt).inMilliseconds;

  /// 估算输出 token：中文按 1 字≈1 tok，英文/ASCII 按 4 字符≈1 tok 混合。
  int get estimatedOutputTokens => estimateTokensFromChars(outputChars);

  int get outputTokens => completionTokens ?? estimatedOutputTokens;

  /// 输出速度：输出 token /（首字到结束），无首字时回退到全耗时。
  double? get tokensPerSecond {
    final end = endedAt;
    if (end == null) return null;
    final from = firstTokenAt ?? startedAt;
    final ms = end.difference(from).inMilliseconds;
    if (ms <= 0) return null;
    return outputTokens * 1000.0 / ms;
  }

  bool get hasExactUsage => completionTokens != null;

  static int estimateTokensFromChars(int chars) {
    if (chars <= 0) return 0;
    // 启发式：按中英混合常见的 ~1.6 字符/tok 折算，界面统一标注「估算」
    return (chars / 1.6).round();
  }

  static int estimateTokens(String s) => estimateTokensFromChars(s.length);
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
          receiveTimeout: const Duration(minutes: 30), // SSE 长连接；失焦/最小化时节流不应被主动断开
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

  Map<String, dynamic> _body(
    ProviderConfig c,
    List<Map<String, String>> messages, {
    bool stream = true,
    int? maxTokens,
    GenerationSettings? settings,
  }) =>
      {
        'model': c.model,
        'messages': messages, // 多轮上下文 = 每次带上完整历史
        'stream': stream,
        'temperature': settings?.temperature ?? c.temperature,
        if (maxTokens != null) 'max_tokens': maxTokens,
        if (settings != null) ...settings.bodyParams(),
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
    final code = e.response?.statusCode;
    final d = e.response?.data;
    var body = '';
    if (d is Map) {
      final err = d['error'];
      if (err is Map && err['message'] != null) {
        body = err['message'].toString();
      } else if (err != null) {
        body = err.toString();
      } else if (d['message'] != null) {
        body = d['message'].toString();
      }
    } else if (d is String && d.isNotEmpty) {
      body = d.length > 160 ? d.substring(0, 160) : d;
    }
    final raw = 'HTTP $code：$body';
    // 把高频错误翻成可操作的中文提示，服务端原文仍保留
    if (code == 429) return '限流（429）：接入点请求太频繁或额度不足，稍等片刻再试。$raw';
    if (code == 401 || code == 403) return '鉴权失败（$code）：检查 Bearer 开关、API Key 与自定义请求头。$raw';
    if (code == 404) return '找不到接口或模型（404）：检查服务地址是否填到 /v1 那一层、模型名是否正确。$raw';
    if (code == 400) return '请求被拒绝（400）：可能是网关不支持某个生成参数，可在「生成设置」里清空高级参数。$raw';
    if (code != null && code >= 500) return '服务端错误（$code）：稍后重试，或换一个接入点。$raw';
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return '连接超时：检查服务地址与本机网络，或到「接入点」页点「测试连接」。$raw';
    }
    if (e.type == DioExceptionType.receiveTimeout) {
      return '等待回复超时：模型生成时间过长或中间代理断了流，可点「停止」后重试。$raw';
    }
    return body.isEmpty ? '网络错误（${e.type.name}）：${e.message}' : raw;
  }

  /// 原有文本流：保持签名不变，聊天页、核验、速成等旧调用方无需改动。
  Stream<String> chatStream({
    required ProviderConfig config,
    required List<Map<String, String>> messages,
    CancelToken? cancelToken,
  }) async* {
    await for (final e in chatStreamWithMeta(
      config: config,
      messages: messages,
      cancelToken: cancelToken,
    )) {
      if (e.content.isNotEmpty) yield e.content;
    }
  }

  /// 带元数据的事件流：content 逐块、usage 精确值（若有）、done 结束标记。
  /// 取消 CancelToken 即「停止生成」。
  Stream<LlmStreamEvent> chatStreamWithMeta({
    required ProviderConfig config,
    required List<Map<String, String>> messages,
    CancelToken? cancelToken,
    GenerationSettings? settings,
    // 默认关闭：部分网关见到未知字段 stream_options 会直接 400，
    // 需要精确用量时在「生成设置」里显式开启（失败自动回退到估算）
    bool includeUsage = false,
    bool disableThinking = false,
  }) async* {
    if (config.model.isEmpty) throw LlmException('请先在接入点里填模型名');

    late Response<ResponseBody> response;
    Future<Response<ResponseBody>> post(bool withUsage, bool withNoThinking,
            {bool withReasoningEffort = false}) =>
        _dio.post<ResponseBody>(
          resolveUrl(config.baseUrl),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream, // 关键：拿字节流而非等整段回包
            headers: _headers(config),
          ),
          data: {
            ..._body(config, messages, settings: settings),
            if (withUsage) 'stream_options': {'include_usage': true},
            // Qwen3 等 thinking 模型：允许使用者在生成设置里关掉思考，
            // 网关不认这个字段会 400，下面自动降级重试。
            if (withNoThinking)
              'chat_template_kwargs': {'enable_thinking': false},
            // LM Studio 等网关用这个字段真正关闭思考（实测 qwen3.5-9b-mtp 有效）。
            if (withReasoningEffort) 'reasoning_effort': 'none',
          },
        );

    // 按「网关兼容性」逐级降级：全开 → 去 stream_options → 去 chat_template_kwargs
    // （保留 reasoning_effort）→ 全去。只有 400 才降级，其它错误直接抛。
    // 背景：LM Studio + qwen3.5-9b-mtp 实测只认 reasoning_effort:'none'，
    // 对 chat_template_kwargs 会返回 200 但照常思考（烧光 max_tokens 正文 0 字）。
    final attempts = <List<bool>>[
      [includeUsage, disableThinking, disableThinking],
      if (includeUsage || disableThinking)
        [false, disableThinking, disableThinking],
      if (disableThinking) [false, false, true],
      if (includeUsage || disableThinking) [false, false, false],
    ];
    try {
      for (var i = 0; i < attempts.length; i++) {
        final a = attempts[i];
        try {
          response = await post(a[0], a[1], withReasoningEffort: a[2]);
          break;
        } on DioException catch (e) {
          if (e.response?.statusCode == 400 && i < attempts.length - 1) {
            continue;
          }
          rethrow;
        }
      }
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

    // 连接已建立：此时服务端可能还在预填充 prompt 或输出 thinking token，
    // 先给界面一个明确事件，避免只转圈「等首字」。
    yield const LlmStreamEvent(connected: true);

    // utf8.decoder 处理被 TCP 分片切断的中文；LineSplitter 拼接半行
    final lines =
        utf8.decoder.bind(body.stream).transform(const LineSplitter());

    final splitter = _ThinkSplitter();
    try {
      var pendingData = StringBuffer();
      await for (final rawLine in lines) {
        final line = rawLine.trimRight();
        if (line.isEmpty) {
          if (pendingData.isNotEmpty) {
            yield* _parseSseData(pendingData.toString(), line.length, splitter);
            pendingData.clear();
          }
          continue;
        }
        if (line.startsWith(':')) continue; // SSE 注释/心跳
        String data;
        if (line.startsWith('data:')) {
          data = line.substring(5).trim();
        } else if (line.startsWith('{')) {
          // 少数自建网关直接吐裸 JSON 行，没有 data: 前缀
          data = line;
        } else {
          continue; // event: / id: / retry: 等
        }
        if (pendingData.isNotEmpty) pendingData.write('\n');
        pendingData.write(data);
        // 标准 SSE：一行就是一个完整事件，立刻解析并 yield，保证实时性
        if (data == '[DONE]') {
          // 绝大多数 OpenAI 兼容服务端以 [DONE] 正常结束；
          // 不能在这里 return，必须 break 走下面统一的 flush 收尾，
          // 否则状态机 carry 里最后 7/8 个字符（含 JSON 尾部）会永久丢失。
          pendingData.clear();
          break;
        }
        // 用能否完整解析判断事件是否收齐，避免多行 data: 的半截 JSON 被吞掉
        if (data.isNotEmpty) {
          var complete = false;
          try {
            jsonDecode(pendingData.toString());
            complete = true;
          } on FormatException {
            complete = false;
          }
          if (complete) {
            yield* _parseSseData(
                pendingData.toString(), data.length, splitter);
            pendingData.clear();
          }
        }
      }
      if (pendingData.isNotEmpty) {
        yield* _parseSseData(pendingData.toString(), 0, splitter);
      }
      // 关键收尾：splitThink 为跨块标签最多留了 7/8 个字符在 thinkCarry，
      // 流结束必须 flush，否则每次回复都会永久丢失最后几个字符（JSON 会被截断）。
      final carry = splitter.split('', flush: true);
      if (carry.$1.isNotEmpty || carry.$2.isNotEmpty) {
        yield LlmStreamEvent(reasoning: carry.$1, content: carry.$2);
      }
      yield const LlmStreamEvent(done: true);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      throw LlmException(_errorText(e));
    } on FormatException {
      throw LlmException('流式数据解析失败：确认端点兼容 OpenAI 协议');
    }
  }

  /// 解析一条 SSE data，产出单个事件（含正文/思考/用量/原始字节数）。
  Stream<LlmStreamEvent> _parseSseData(
    String data,
    int rawBytes,
    _ThinkSplitter splitter,
  ) async* {
    if (data.trim().isEmpty || data == '[DONE]') return;
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map) return;
      json = Map<String, dynamic>.from(decoded);
    } on FormatException {
      return; // 半行/非 JSON 心跳，跳过而不是整条流崩掉
    }
    Map<String, dynamic>? usage;
    if (json['usage'] is Map) {
      usage = Map<String, dynamic>.from(json['usage'] as Map);
    }
    final content = StringBuffer();
    final reasoning = StringBuffer();
    final choices = json['choices'] as List?;
    if (choices != null && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        // 标准流式用 delta；少数自建网关回 message
        final part = (first['delta'] ?? first['message']);
        if (part is Map) {
          void addText(dynamic v, StringBuffer target) {
            if (v is String) {
              target.write(v);
            } else if (v is List) {
              // 多模态分片：[{"type":"text","text":"..."}]
              for (final seg in v) {
                if (seg is Map && seg['text'] is String) {
                  target.write(seg['text'] as String);
                }
              }
            }
          }
          // Qwen3 / DeepSeek 等 thinking 模型把推理放在这些字段里，
          // 只取 delta.content 会导致「服务端在出 tok、界面一直等首字」。
          for (final key in [
            'reasoning_content',
            'reasoning',
            'thought',
            'thinking',
            'reasoning_content_chunks'
          ]) {
            addText(part[key], reasoning);
          }
          addText(part['content'], content);
        }
      }
    }
    final split = splitter.split(content.toString());
    reasoning.write(split.$1);
    final real = split.$2;
    if (usage == null && reasoning.isEmpty && real.isEmpty) return;
    yield LlmStreamEvent(
      content: real,
      reasoning: reasoning.toString(),
      usage: usage,
      rawBytes: rawBytes,
    );
  }

}


/// <think> 标签跨 chunk 切分状态机。
/// 正常块末尾最多留 7/8 个字符等下一块，避免标签被切断；流结束用 flush=true 收尾补齐。
class _ThinkSplitter {
  bool inThink = false;
  String carry = '';

  (String, String) split(String text, {bool flush = false}) {
    final think = StringBuffer();
    final normal = StringBuffer();
    var buf = carry + text;
    carry = '';
    while (buf.isNotEmpty) {
      if (inThink) {
        final i = buf.indexOf('</think>');
        if (i < 0) {
          final keep =
              flush || buf.length <= 8 ? 0 : buf.length - 8;
          think.write(buf.substring(0, buf.length - keep));
          carry = buf.substring(buf.length - keep);
          buf = '';
        } else {
          think.write(buf.substring(0, i));
          inThink = false;
          buf = buf.substring(i + 8);
        }
      } else {
        final i = buf.indexOf('<think>');
        if (i < 0) {
          final keep =
              flush || buf.length <= 7 ? 0 : buf.length - 7;
          normal.write(buf.substring(0, buf.length - keep));
          carry = buf.substring(buf.length - keep);
          buf = '';
        } else {
          normal.write(buf.substring(0, i));
          inThink = true;
          buf = buf.substring(i + 7);
        }
      }
    }
    return (think.toString(), normal.toString());
  }
}
