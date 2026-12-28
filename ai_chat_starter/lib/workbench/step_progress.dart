import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../typing_indicator.dart';

/// 生成/修改流程的步骤状态。
enum StepStatus { waiting, running, done, failed, skipped }

class StepItem {
  final String id;
  final String title;
  final String hint;
  StepStatus status;
  String detail;

  StepItem({
    required this.id,
    required this.title,
    this.hint = '',
    this.status = StepStatus.waiting,
    this.detail = '',
  });
}

/// 步骤编排器：告诉使用者「一共多少步、现在第几步、正在干嘛」。
/// 界面只监听它，不关心业务流程细节。
class StepRunner extends ChangeNotifier {
  final List<StepItem> _steps = [];
  int _current = -1;
  bool _finished = false;

  List<StepItem> get steps => List.unmodifiable(_steps);
  int get total => _steps.length;
  int get doneCount =>
      _steps.where((s) => s.status == StepStatus.done || s.status == StepStatus.skipped).length;
  int get currentIndex => _current;
  bool get finished => _finished;
  bool get hasFailure => _steps.any((s) => s.status == StepStatus.failed);
  double get progress => total == 0 ? 0 : doneCount / total;

  StepItem? get current => (_current >= 0 && _current < _steps.length) ? _steps[_current] : null;

  String get headline {
    if (_finished) {
      return hasFailure ? '流程中断（$doneCount / $total 步已完成）' : '全部完成（$total / $total 步）';
    }
    if (_current < 0) return '共 $total 步，准备开始…';
    final c = current!;
    return '第 ${_current + 1} / $total 步 · ${c.title}';
  }

  void setup(List<StepItem> items) {
    _steps
      ..clear()
      ..addAll(items);
    _current = -1;
    _finished = false;
    notifyListeners();
  }

  void addStep(StepItem item) {
    _steps.add(item);
    notifyListeners();
  }

  /// 开始下一步（自动把上一步标为完成）。
  void next({String? detail}) {
    if (_current >= 0 && _current < _steps.length) {
      final s = _steps[_current];
      if (s.status == StepStatus.running) {
        s.status = StepStatus.done;
        if (detail != null) s.detail = detail;
      }
    }
    var i = _current + 1;
    while (i < _steps.length && _steps[i].status != StepStatus.waiting) i++;
    if (i >= _steps.length) {
      _current = _steps.length - 1;
      notifyListeners();
      return;
    }
    _current = i;
    _steps[i].status = StepStatus.running;
    notifyListeners();
  }

  void detail(String text) {
    if (_current < 0 || _current >= _steps.length) return;
    _steps[_current].detail = text;
    notifyListeners();
  }

  void fail(String text) {
    if (_current >= 0 && _current < _steps.length) {
      _steps[_current].status = StepStatus.failed;
      _steps[_current].detail = text;
    }
    _finished = true;
    notifyListeners();
  }

  void skip(String reason) {
    if (_current >= 0 && _current < _steps.length) {
      _steps[_current].status = StepStatus.skipped;
      _steps[_current].detail = reason;
    }
    notifyListeners();
  }

  void finish() {
    if (_current >= 0 && _current < _steps.length &&
        _steps[_current].status == StepStatus.running) {
      _steps[_current].status = StepStatus.done;
    }
    _finished = true;
    notifyListeners();
  }
}

/// 步骤进度面板：默认只占一行，展开走浮层，不挤压正文布局。
/// 等待中 / 制作中 / 已完成打勾的完整列表在浮层里，失败自动展开、完成自动收起。
class StepProgressPanel extends StatefulWidget {
  final StepRunner runner;
  final bool compact;
  /// 折叠条上的关键实时信息，如「已写 1200 / 3000 字」。
  final String? extraInfo;
  const StepProgressPanel({
    super.key,
    required this.runner,
    this.compact = false,
    this.extraInfo,
  });

  @override
  State<StepProgressPanel> createState() => _StepProgressPanelState();
}

class _StepProgressPanelState extends State<StepProgressPanel> {
  static const _kExpanded = 'wb_step_panel_expanded';
  bool _expanded = false;
  OverlayEntry? _overlay;
  Timer? _autoCollapse;

  @override
  void initState() {
    super.initState();
    widget.runner.addListener(_onRunner);
    SharedPreferences.getInstance().then((sp) {
      if (!mounted) return;
      final saved = sp.getBool(_kExpanded) ?? false;
      if (saved != _expanded) {
        _expanded = saved;
        if (_expanded) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _openOverlay());
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant StepProgressPanel old) {
    super.didUpdateWidget(old);
    if (old.runner != widget.runner) {
      old.runner.removeListener(_onRunner);
      widget.runner.addListener(_onRunner);
    }
  }

  @override
  void dispose() {
    _autoCollapse?.cancel();
    widget.runner.removeListener(_onRunner);
    _removeOverlay();
    super.dispose();
  }

  void _onRunner() {
    if (!mounted) return;
    _overlay?.markNeedsBuild();
    // 失败不再自动弹浮层：之前 330 宽的浮层会直接盖住 AI 小窗口的输入框。
    // 改成折叠条变红 + 展开按钮带红点，由使用者自己点开看原因。
    if (widget.runner.finished && !widget.runner.hasFailure && _overlay != null) {
      // 完成后几秒自动收起浮层，正文区始终不被占用
      _autoCollapse?.cancel();
      _autoCollapse = Timer(const Duration(seconds: 3), () {
        _autoCollapse = null;
        _collapse();
      });
    }
    setState(() {});
  }

  Future<void> _toggle() async {
    _autoCollapse?.cancel();
    final next = !_expanded;
    setState(() => _expanded = next);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kExpanded, next);
    if (!mounted) return;
    if (next) {
      _openOverlay();
    } else {
      _removeOverlay();
    }
  }

  void _removeOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  /// 收起浮层并同步写盘，避免「下次启动仍读到 expanded=true」无端弹层。
  Future<void> _collapse() async {
    _autoCollapse?.cancel();
    _removeOverlay();
    if (mounted) setState(() => _expanded = false);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kExpanded, false);
  }

  void _openOverlay() {
    _removeOverlay();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null || !mounted) return;
    RenderBox? box;
    try {
      box = context.findRenderObject() as RenderBox?;
    } catch (_) {
      return;
    }
    if (box == null || !box.hasSize) return;
    final size = MediaQuery.of(context).size;
    final anchor = box.localToGlobal(Offset.zero);
    final left = anchor.dx.clamp(12.0, (size.width - 340).clamp(12.0, double.infinity));
    var top = anchor.dy + box.size.height + 4;
    if (top + 400 > size.height) top = (anchor.dy - 400).clamp(12.0, double.infinity);
    final entry = OverlayEntry(builder: (_) => _floating(context, left, top));
    _overlay = entry;
    overlay.insert(entry);
  }

  Widget _floating(BuildContext context, double left, double top) {
    final theme = Theme.of(context);
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _collapse,
        ),
      ),
      Positioned(
        left: left,
        top: top,
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          color: theme.colorScheme.surface,
          child: Container(
            width: 330,
            constraints: const BoxConstraints(maxHeight: 390),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                    child: Text('完整步骤 · ${widget.runner.headline}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                IconButton(
                    onPressed: _collapse,
                    icon: const Icon(Icons.close, size: 15),
                    tooltip: '收起步骤'),
              ]),
              const SizedBox(height: 6),
              Flexible(
                child: AnimatedBuilder(
                  animation: widget.runner,
                  builder: (_, __) => SingleChildScrollView(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: widget.runner.steps.map(_row).toList()),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: widget.runner,
      builder: (context, _) {
        final runner = widget.runner;
        final running = !runner.finished && runner.current?.status == StepStatus.running;
        final pct = (runner.progress * 100).toStringAsFixed(0);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            if (running)
              const Padding(
                  padding: EdgeInsets.only(right: 8), child: TypingDots(dotSize: 4)),
            Expanded(
              child: Text(
                '${runner.headline} · $pct%'
                '${widget.extraInfo == null ? '' : ' · ${widget.extraInfo}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: widget.compact ? 11 : 12,
                    fontWeight: FontWeight.w600,
                    color: runner.hasFailure
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary),
              ),
            ),
            SizedBox(
              width: 64,
              child: LinearProgressIndicator(value: runner.progress, minHeight: 4),
            ),
            const SizedBox(width: 6),
            TextButton.icon(
              onPressed: _toggle,
              icon: Stack(clipBehavior: Clip.none, children: [
                Icon(_expanded ? Icons.expand_less : Icons.expand_more, size: 15),
                if (runner.hasFailure && !_expanded)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          color: theme.colorScheme.error,
                          shape: BoxShape.circle),
                    ),
                  ),
              ]),
              label: Text(_expanded ? '收起' : '展开步骤',
                  style: TextStyle(
                      fontSize: 10.5,
                      color: runner.hasFailure && !_expanded
                          ? theme.colorScheme.error
                          : null)),
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            ),
          ]),
        );
      },
    );
  }

  Widget _row(StepItem s) {
    final theme = Theme.of(context);
    final running = s.status == StepStatus.running;
    final done = s.status == StepStatus.done;
    final failed = s.status == StepStatus.failed;
    final skipped = s.status == StepStatus.skipped;
    final color = done
        ? Colors.green
        : failed
            ? theme.colorScheme.error
            : running
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 20,
          height: 20,
          child: running
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: TypingDots(dotSize: 3.6, color: theme.colorScheme.primary))
              : Icon(
                  done
                      ? Icons.check_circle
                      : failed
                          ? Icons.error_outline
                          : skipped
                              ? Icons.remove_circle_outline
                              : Icons.radio_button_unchecked,
                  size: 15,
                  color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(s.title,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: running ? FontWeight.w700 : FontWeight.w500,
                        color: running || done || failed
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant)),
              ),
              Text(
                running ? '制作中' : done ? '已完成' : failed ? '失败' : skipped ? '跳过' : '等待中',
                style: TextStyle(fontSize: 10, color: color),
              ),
            ]),
            if (s.hint.isNotEmpty || s.detail.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(s.detail.isNotEmpty ? s.detail : s.hint,
                    style: TextStyle(
                        fontSize: 10,
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
          ]),
        ),
      ]),
    );
  }
}
