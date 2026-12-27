import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'ai_commands.dart';
import 'chat_store.dart';
import 'dev_config.dart';
import 'llm_client.dart';
import 'provider_store.dart';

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
    setState(() {
      _messages.add(ChatMessage('user', text));
      _messages.add(ChatMessage('assistant', '')); // 先占位，逐字往里追加
      _streaming = true;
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

    try {
      await for (final chunk in _client.chatStream(
        config: provider,
        messages: history,
        cancelToken: token,
      )) {
        if (!mounted) break;
        setState(() => _messages.last.content += chunk);
        _scrollToBottom();
      }

      // 回复结束：剥离命令块、执行命令、把结果摘要写回气泡
      final raw = _messages.last.content;
      final parsed = parseReply(raw);
      if (parsed.commands.isNotEmpty || parsed.text != raw.trim()) {
        final outcomes = parsed.commands.isEmpty
            ? <String>[]
            : await widget.onCommands(parsed.commands);
        final summary = outcomes.isEmpty ? '' : '\n\n---\n${outcomes.join('\n')}';
        final body = parsed.text.isEmpty
            ? (outcomes.isEmpty ? '（无可见回复）' : '')
            : parsed.text;
        if (mounted) setState(() => _messages.last.content = body + summary);
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) setState(() => _messages.last.content += '\n\n⚠️ $e');
    } finally {
      await _persist();
      if (mounted) {
        setState(() {
          _streaming = false;
          _token = null;
        });
      }
    }
  }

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
            child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        DevSelectable(
          devKey: 'chat_clear',
          cfg: widget.ui,
          devMode: widget.devMode,
          selectedKey: widget.selectedKey,
          onSelect: widget.onSelect,
          child: IconButton(
            onPressed: () async {
              setState(_messages.clear);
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
            ? const Center(child: CircularProgressIndicator())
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
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2))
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
              child: TextField(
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
