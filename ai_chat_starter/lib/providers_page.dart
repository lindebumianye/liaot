import 'chinese_text_menu.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'dev_config.dart';
import 'llm_client.dart';
import 'provider_store.dart';
import 'typing_indicator.dart';

/// 接入点管理：所有端点、Key、模型由使用者自行添加，应用零内置。
/// 作为侧边栏外壳里的一个页面，自身不含 Scaffold。
class ProvidersPage extends StatefulWidget {
  final ProviderStore store;
  final VoidCallback onChanged;
  final UiConfig ui;
  const ProvidersPage({super.key, required this.store, required this.onChanged, required this.ui});

  @override
  State<ProvidersPage> createState() => _ProvidersPageState();
}

class _ProvidersPageState extends State<ProvidersPage> {
  List<ProviderConfig> _list = [];
  String? _activeId;
  bool _loading = true;
  final _client = LlmClient();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await widget.store.load();
    final id = await widget.store.activeId();
    if (!mounted) return;
    setState(() {
      _list = list;
      _activeId = id;
      _loading = false;
    });
  }

  Future<void> _persist({String? activeId}) async {
    await widget.store.save(_list);
    if (activeId != null) await widget.store.setActiveId(activeId);
    await _reload();
    widget.onChanged();
  }

  Future<void> _edit([ProviderConfig? existing]) async {
    final result = await Navigator.push<ProviderConfig>(
      context,
      MaterialPageRoute(builder: (_) => ProviderEditPage(initial: existing)),
    );
    if (result == null) return;
    if (existing == null) {
      _list.add(result);
      await _persist(activeId: _activeId ?? result.id);
    } else {
      final i = _list.indexWhere((e) => e.id == existing.id);
      if (i >= 0) _list[i] = result;
      await _persist();
    }
  }

  Future<void> _delete(ProviderConfig c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除接入点'),
        content: Text('将删除「${c.name}」及其本机保存的 API Key。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    _list.removeWhere((e) => e.id == c.id);
    final next = _activeId == c.id ? (_list.isEmpty ? null : _list.first.id) : _activeId;
    await widget.store.save(_list);
    await widget.store.setActiveId(next);
    await _reload();
    widget.onChanged();
  }

  Future<void> _test(ProviderConfig c) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const SoftLoading(label: '正在测试连接…'),
    );
    String msg;
    try {
      msg = await _client.testConnection(c);
    } catch (e) {
      msg = '$e';
    }
    if (!mounted) return;
    Navigator.pop(context);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(msg.startsWith('连通成功') ? '测试成功' : '测试失败'),
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      Container(
        height: widget.ui.headerHeight,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.35))),
        ),
        child: Row(children: [
          Icon(Icons.hub_outlined, size: widget.ui.iconSize + 2, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(widget.ui.label('config_title'),
                style: TextStyle(fontSize: widget.ui.fontSize + 3, fontWeight: FontWeight.w600)),
          ),
          FilledButton.icon(
            onPressed: () => _edit(),
            icon: Icon(Icons.add, size: widget.ui.iconSize),
            label: Text(widget.ui.label('add_provider'),
                style: TextStyle(fontSize: widget.ui.fontSize)),
          ),
        ]),
      ),
      Container(
        width: double.infinity,
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Text(
          '应用不内置任何模型接口。请填入你自己的 OpenAI 兼容服务地址（到 /v1 那一层，或直接填完整 /chat/completions）。\n'
          '编辑页可一键拉取 GET /models 的模型列表；API Key 仅保存在本机。',
          style: TextStyle(fontSize: 12),
        ),
      ),
      Expanded(
        child: _loading
            ? const SoftLoading(label: '正在读取接入点…')
            : (_list.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('还没有接入点，点右上角「添加」建立第一个 👆'),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                    itemCount: _list.length,
                    itemBuilder: (_, i) {
                      final c = _list[i];
                      final active = c.id == _activeId;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Icon(active ? Icons.check_circle : Icons.circle_outlined,
                                    size: 18, color: active ? Colors.green : null),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(c.name,
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                                ),
                                if (active)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Text('使用中',
                                        style: TextStyle(fontSize: 11, color: Colors.green)),
                                  ),
                              ]),
                              const SizedBox(height: 6),
                              Text(c.baseUrl,
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                              Text('模型：${c.model.isEmpty ? "（未填）" : c.model}',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                              Wrap(spacing: 0, children: [
                                if (!active)
                                  TextButton(
                                    onPressed: () => _persist(activeId: c.id),
                                    child: const Text('设为当前'),
                                  ),
                                TextButton(onPressed: () => _test(c), child: const Text('测试连接')),
                                TextButton(onPressed: () => _edit(c), child: const Text('编辑')),
                                TextButton(
                                  onPressed: () => _delete(c),
                                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                                  child: const Text('删除'),
                                ),
                              ]),
                            ],
                          ),
                        ),
                      );
                    },
                  )),
      ),
    ]);
  }
}

/// 新增 / 编辑接入点表单（全屏二级页）
class ProviderEditPage extends StatefulWidget {
  final ProviderConfig? initial;
  const ProviderEditPage({super.key, this.initial});

  @override
  State<ProviderEditPage> createState() => _ProviderEditPageState();
}

class _ProviderEditPageState extends State<ProviderEditPage> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _key;
  late final TextEditingController _model;
  late final TextEditingController _temp;
  late final TextEditingController _headers;
  late bool _bearer;
  String? _error;
  final _client = LlmClient();

  List<String> _models = [];
  bool _fetching = false;
  String? _modelHint;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _name = TextEditingController(text: c?.name ?? '');
    _url = TextEditingController(text: c?.baseUrl ?? '');
    _key = TextEditingController(text: c?.apiKey ?? '');
    _model = TextEditingController(text: c?.model ?? '');
    _temp = TextEditingController(text: (c?.temperature ?? 0.7).toString());
    _headers = TextEditingController(text: c?.extraHeaders ?? '');
    _bearer = (c?.authScheme ?? 'bearer') == 'bearer';
  }

  /// 用表单当前值临时构造配置，供 /models 拉取与连接测试使用（无需先保存）
  ProviderConfig _draft() {
    final extra = _headers.text.trim();
    return ProviderConfig(
      id: widget.initial?.id ?? 'draft',
      name: _name.text.trim().isEmpty ? '草稿' : _name.text.trim(),
      baseUrl: _url.text.trim(),
      apiKey: _key.text.trim(),
      model: _model.text.trim(),
      temperature: double.tryParse(_temp.text.trim()) ?? 0.7,
      authScheme: _bearer ? 'bearer' : 'none',
      extraHeaders: extra.isEmpty
          ? ''
          : (() {
              try {
                final v = jsonDecode(extra);
                return v is Map ? extra : '';
              } catch (_) {
                return '';
              }
            })(),
    );
  }

  Future<void> _fetchModels() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _modelHint = '请先填写服务地址');
      return;
    }
    setState(() {
      _fetching = true;
      _modelHint = null;
    });
    try {
      // 先做地址合法性校验，避免拼出非法 URL
      LlmClient.resolveBase(url);
      final list = await _client.fetchModels(_draft());
      if (!mounted) return;
      setState(() {
        _models = list;
        _modelHint = '拉到 ${list.length} 个模型，可在下方直接选择';
      });
    } catch (e) {
      if (mounted) setState(() => _modelHint = '拉取失败：$e');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  void _submit() {
    final name = _name.text.trim();
    final url = _url.text.trim();
    final model = _model.text.trim();
    final extra = _headers.text.trim();

    if (name.isEmpty || url.isEmpty || model.isEmpty) {
      setState(() => _error = '名称、服务地址、模型名不能为空');
      return;
    }
    try {
      LlmClient.resolveUrl(url);
    } on LlmException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    if (extra.isNotEmpty) {
      try {
        final v = jsonDecode(extra);
        if (v is! Map) throw const FormatException('需为对象');
      } catch (_) {
        setState(() => _error = '自定义请求头不是合法 JSON 对象');
        return;
      }
    }
    final temp = double.tryParse(_temp.text.trim());
    if (temp == null || temp < 0 || temp > 2) {
      setState(() => _error = '温度需为 0 ~ 2 的数字');
      return;
    }

    Navigator.pop(
      context,
      ProviderConfig(
        id: widget.initial?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        baseUrl: url,
        apiKey: _key.text.trim(),
        model: model,
        temperature: temp,
        authScheme: _bearer ? 'bearer' : 'none',
        extraHeaders: extra,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.initial == null ? '添加接入点' : '编辑接入点')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _name,
              decoration: const InputDecoration(
                  labelText: '名称（自定义）', hintText: '例如：我的网关', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '服务地址 *',
              hintText: 'https://你的服务/v1',
              helperText: '填到 /v1 那一层即可，或直接填完整 /chat/completions；/models 会拼在同一根地址下',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
            controller: _key,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'API Key（本地服务可留空）',
              border: OutlineInputBorder(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bearer 鉴权'),
            subtitle: const Text('关闭后用下方自定义请求头自行设置认证'),
            value: _bearer,
            onChanged: (v) => setState(() => _bearer = v),
          ),
          const SizedBox(height: 8),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _model,
              decoration: const InputDecoration(
                  labelText: '模型名 *', hintText: '与服务端模型列表完全一致', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _fetching ? null : _fetchModels,
                icon: _fetching
                    ? const TypingDots(dotSize: 4.5)
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_fetching ? '拉取中…' : '拉取模型列表'),
              ),
            ),
          ]),
          if (_modelHint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_modelHint!,
                  style: TextStyle(
                      fontSize: 12,
                      color: _modelHint!.startsWith('拉到')
                          ? Colors.green
                          : Theme.of(context).colorScheme.error)),
            ),
          if (_models.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _models.contains(_model.text) ? _model.text : null,
                decoration: const InputDecoration(
                    labelText: '从拉取结果中选择（也可继续手填上方输入框）',
                    isDense: true,
                    border: OutlineInputBorder()),
                items: _models
                    .map((m) => DropdownMenuItem(
                        value: m, child: Text(m, overflow: TextOverflow.ellipsis, maxLines: 1)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _model.text = v);
                },
              ),
            ),
          const SizedBox(height: 14),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _temp,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '温度', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
            controller: _headers,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: '自定义请求头（选填，JSON 对象）',
              hintText: '{"X-Api-Key": "xxx"}',
              helperText: '会覆盖默认请求头，适配非标准鉴权或代理要求；拉取模型时同样生效',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 13)),
            ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: _submit, child: const Text('保存')),
          ),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_name, _url, _key, _model, _temp, _headers]) {
      c.dispose();
    }
    super.dispose();
  }
}
