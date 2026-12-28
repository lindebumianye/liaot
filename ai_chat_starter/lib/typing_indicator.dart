import 'package:flutter/material.dart';

/// 柔和的「正在输入」指示器：三个小圆点错峰呼吸，颜色跟随主题色，
/// 不用系统蓝色大转圈；支持紧凑尺寸（标题栏）与气泡内尺寸。
class TypingDots extends StatefulWidget {
  final double dotSize;
  final Color? color;
  final bool showLabel;
  const TypingDots({
    super.key,
    this.dotSize = 6,
    this.color,
    this.showLabel = false,
  });

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _value(double shift) {
    final t = (_c.value - shift) % 1.0;
    // 0→1→0 的平滑脉冲
    final v = t < 0.5 ? t * 2 : (1 - t) * 2;
    return Curves.easeInOut.transform(v);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = widget.color ??
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        Widget dot(double shift) {
          final v = _value(shift);
          return Container(
            width: widget.dotSize,
            height: widget.dotSize,
            margin: EdgeInsets.only(right: widget.dotSize * 0.55),
            decoration: BoxDecoration(
              color: base.withValues(alpha: 0.28 + 0.62 * v),
              shape: BoxShape.circle,
            ),
          );
        }

        return Row(mainAxisSize: MainAxisSize.min, children: [
          dot(0.0),
          dot(0.18),
          dot(0.36),
          if (widget.showLabel) ...[
            SizedBox(width: widget.dotSize * 0.7),
            Text('正在输入',
                style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant)),
          ],
        ]);
      },
    );
  }
}

/// 轻量加载占位：用于会话内容读取这种短暂等待，同样不用系统转圈。
class SoftLoading extends StatelessWidget {
  final String? label;
  const SoftLoading({super.key, this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: TypingDots(dotSize: 7, color: theme.colorScheme.primary),
        ),
        if (label != null) ...[
          const SizedBox(height: 8),
          Text(label!,
              style: TextStyle(
                  fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant)),
        ],
      ]),
    );
  }
}
