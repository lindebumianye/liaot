import 'workbench/error_text.dart';
import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'ai_commands.dart';
import 'chat_store.dart';
import 'dev_config.dart';
import 'llm_client.dart';
import 'provider_store.dart';
import 'typing_indicator.dart';
import 'workbench/usage_ledger.dart';

/// 聊天页（由侧边栏外壳承载，自身不含 Scaffold）。
/// 消息按 sessionId 存到本地，切换会话由外壳用不同 key 重建本页。
class ChatPage extends StatefulWidget {
  final ProviderStore store;
  final ChatStore chatStore;
  final String sessionId;
  final VoidCallback onTitleChanged;
  final UiConfig ui;
  final bool devMode;
  final String? selectedKey;
  final ValueChanged<String> onSelect;
  final bool controlEnabled;
  final List<ChatSession> sessions;
  final String? providerName;
  final Future<List<String>> Function(List<AiCommand>) onCommands;

  const ChatPage({
    super.key,
    required this.store,
    required this.chatStore,
    required this.sessionId,
    required this.onTitleChanged,
    required this.ui,
    required this.devMode,
    required this.selectedKey,
    required this.onSelect,
    required this.controlEnabled,
    required this.sessions,
    required this.providerName,
    required this.onCommands,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _client = LlmClient();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<ChatMessage> _messages = [];
  bool _streaming = false;
  StreamMetrics? _metrics;
  String _liveStats = '';
  String _stageText = '';
  int _thinkingChars = 0;
  /// 每次清空会话自增；流式循环发现 epoch 变了立刻停止，
  /// 避免取消后尾部 chunk 仍往已脱离列表的局部消息对象里写。
  int _epoch = 0;
  bool _loading = true;
  CancelToken? _token;

  ProviderConfig? _provider;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final list = await widget.store.load();
    final active = await widget.store.active(list);
    final messages = await widget.chatStore.loadMessages(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _provider = active;
      _messages.addAll(messages);
      _loading = false;
    });
    if (active != null && active.id != await widget.store.activeId()) {
      await widget.store.setActiveId(active.id);
    }
    _scrollToBottom();
  }

  Future<void> _persist() async {
    await widget.chatStore.updateMessages(widget.sessionId, _messages);
    widget.onTitleChanged();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final provider = _provider;
    if (text.isEmpty || _streaming) return;
    if (provider == null) return;
    _input.clear();
    // 用局部对象承载逐字追加：流式生成中清空会话不会再访问空的 _messages.last
    final assistant = ChatMessage('assistant', '');
    setState(() {
      _messages.add(ChatMessage('user', text));
      _messages.add(assistant); // 先占位，逐字往里追加
      _streaming = true;
      _metrics = StreamMetrics();
      _liveStats = '';
      _stageText = '请求已发出，等待服务端…';
      _thinkingChars = 0;
    });
    _scrollToBottom();

    final token = CancelToken();
    _token = token;
    // 多轮上下文：把历史消息完整带上（空的占位不算）
    final history = <Map<String, String>>[
      if (widget.controlEnabled) ...[
        {
          'role': 'system',
          'content':
              buildControlPrompt(widget.ui, widget.sessions, widget.providerName),
        }
      ],
      ..._messages
          .where((m) => m.content.isNotEmpty)
          .map((m) => {'role': m.role, 'content': m.content}),
    ];

    final epoch = _epoch;
    final inputPrompt = history.map((m) => m['content'] ?? '').join('\n');
    var result = 'ok';
    String? callError;
    try {
      final metrics = _metrics!;
      await for (final e in _client.chatStreamWithMeta(
        config: provider,
        messages: history,
        cancelToken: token,
      )) {
        if (epoch != _epoch || !mounted) break;
        if (e.usage != null) metrics.applyUsage(e.usage!);
        if (e.connected) {
          setState(() => _stageText = '已连接服务端，等待首个事件…');
        }
        if (e.reasoning.isNotEmpty) {
          metrics.firstTokenAt ??= DateTime.now();
          metrics.addContent(e.reasoning);
          _thinkingChars += e.reasoning.length;
          final ms = DateTime.now()
              .difference(metrics.firstTokenAt ?? metrics.startedAt)
              .inMilliseconds;
          final speed = ms <= 0
              ? '—'
              : (metrics.estimatedOutputTokens * 1000.0 / ms)
                  .toStringAsFixed(1);
          setState(() {
            _stageText = '模型思考中… $_thinkingChars 字';
            _liveStats = '${metrics.outputChars} 字 · $speed tok/s';
          });
        }
        if (e.content.isEmpty) continue;
        metrics.firstTokenAt ??= DateTime.now();
        metrics.addContent(e.content);
        final ms = DateTime.now()
            .difference(metrics.firstTokenAt ?? metrics.startedAt)
            .inMilliseconds;
        final speed = ms <= 0
            ? '—'
            : (metrics.estimatedOutputTokens * 1000.0 / ms)
                .toStringAsFixed(1);
        setState(() {
          assistant.content += e.content;
          _liveStats = '${metrics.outputChars} 字 · $speed tok/s';
        });
        _scrollToBottom();
      }
      metrics.finish();
      if (mounted) setState(() => _stageText = '');

      // 回复结束：剥离命令块、执行命令、把结果摘要写回气泡
      final raw = assistant.content;
      final parsed = parseReply(raw);
      if (parsed.commands.isNotEmpty || parsed.text != raw.trim()) {
        final outcomes = parsed.commands.isEmpty
            ? <String>[]
            : await widget.onCommands(parsed.commands);
        final summary = outcomes.isEmpty ? '' : '\n\n---\n${outcomes.join('\n')}';
        final body = parsed.text.isEmpty
            ? (outcomes.isEmpty ? '（无可见回复）' : '')
            : parsed.text;
        if (mounted) setState(() => assistant.content = body + summary);
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) setState(() => _stageText = '');
      result = token.isCancelled ? 'cancelled' : 'error';
      callError = friendlyError(e).detail;
      if (mounted && epoch == _epoch) {
        setState(() => assistant.content += '\n\n⚠️ ${friendlyError(e).short}');
      }
    } finally {
      final metrics = _metrics;
      if (metrics != null) {
        if (token.isCancelled) result = 'cancelled';
        // 日常聊天没有作品上下文，只进全局账本，不污染任何作品的 tok 统计
        await UsageLedger.log(
          scope: 'chat',
          config: provider,
          metrics: metrics,
          prompt: inputPrompt,
          result: result,
          error: callError,
        );
      }
      await _persist();
      if (mounted && epoch == _epoch) {
        setState(() {
          _streaming = false;
          _token = null;
          if (metrics != null) _liveStats = _metricsLine(metrics);
        });
      }
    }
  }

  String _metricsLine(StreamMetrics m) =>
      'TTFT ${m.ttftMs ?? 0}ms · ${m.tokensPerSecond?.toStringAsFixed(1) ?? '—'} tok/s · '
      '${m.hasExactUsage ? '' : '预计 '}输出 ${m.outputTokens} tok';

  void _stop() => _token?.cancel();

  Widget _header(ThemeData theme) {
    final p = _provider;
    return Container(
      height: widget.ui.headerHeight,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.35))),
      ),
      child: Row(children: [
        Icon(Icons.chat_bubble_outline,
            size: widget.ui.iconSize + 2, color: theme.colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p?.name ?? '未配置接入点',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: widget.ui.fontSize + 3, fontWeight: FontWeight.w600)),
              if (p != null)
                Text(p.model,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: widget.ui.fontSize - 1,
                        color: theme.colorScheme.onSurfaceVariant)),
              if (_liveStats.isNotEmpty)
                Text(_liveStats,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
        if (widget.controlEnabled)
          Tooltip(
            message: '可直接用自然语言让 AI 调整界面、主题与会话',
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.auto_awesome,
                  size: widget.ui.iconSize, color: theme.colorScheme.tertiary),
            ),
          ),
        if (_streaming)
          const Padding(
            padding: EdgeInsets.only(right: 6),
            child: TypingDots(dotSize: 4.5),
          ),
        DevSelectable(
          devKey: 'chat_clear',
          cfg: widget.ui,
          devMode: widget.devMode,
          selectedKey: widget.selectedKey,
          onSelect: widget.onSelect,
          child: IconButton(
            onPressed: () async {
              _token?.cancel(); // 先停掉流式，避免后续 chunk 继续追加
              _epoch++; // 让在途的流式循环立刻退出
              setState(() {
                _streaming = false;
                _liveStats = '';
                _messages.clear();
              });
              await _persist();
            },
            icon: Icon(Icons.delete_outline, size: widget.ui.iconSize + 2),
            tooltip: widget.ui.label('clear_chat'),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _provider;
    return Column(children: [
      _header(theme),
      if (p == null)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          color: theme.colorScheme.errorContainer,
          child: Text(widget.ui.label('no_provider'),
              style: TextStyle(fontSize: widget.ui.fontSize)),
        ),
      Expanded(
        child: _loading
            ? const SoftLoading(label: '正在读取会话…')
            : (_messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(widget.ui.label('empty_chat'), textAlign: TextAlign.center),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length,
                    itemBuilder: (_, i) {
                      final m = _messages[i];
                      final isUser = m.role == 'user';
                      return Align(
                        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          constraints:
                              BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
                          decoration: BoxDecoration(
                            color: isUser
                                ? theme.colorScheme.primaryContainer
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: isUser
                              ? Text(m.content)
                              : (m.content.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 3),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const TypingDots(dotSize: 6, showLabel: true),
                                          if (_stageText.isNotEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 5),
                                              child: Text(_stageText,
                                                  style: TextStyle(
                                                      fontSize: 10.5,
                                                      color: theme.colorScheme
                                                          .onSurfaceVariant)),
                                            ),
                                        ],
                                      ))
                                  : MarkdownBody(data: m.content, shrinkWrap: true)),
                        ),
                      );
                    },
                  )),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Row(children: [
            Expanded(
              child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                controller: _input,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                enabled: p != null,
                decoration: InputDecoration(
                  hintText: widget.ui.label('input_hint'),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            DevSelectable(
              devKey: 'chat_send',
              cfg: widget.ui,
              devMode: widget.devMode,
              selectedKey: widget.selectedKey,
              onSelect: widget.onSelect,
              child: IconButton.filled(
                onPressed: p == null ? null : (_streaming ? _stop : _send),
                icon: Icon(_streaming ? Icons.stop : Icons.send,
                    size: widget.ui.iconSize + 2),
                tooltip: _streaming
                    ? widget.ui.label('stop')
                    : widget.ui.label('send'),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }

  @override
  void dispose() {
    _token?.cancel();
    _input.dispose();
    _scroll.dispose();
    // 切走时兜底保存（正常流程已在 _send 的 finally 里写盘）
    widget.chatStore.updateMessages(widget.sessionId, _messages);
    super.dispose();
  }
}
