import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// A slim, draggable seek bar with a lime fill and thumb.
///
/// While dragging, the widget keeps a local value so incoming position updates
/// do not fight the gesture. [onSeek] is called once when the gesture ends.
class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.activeColor = AppColors.accentLime,
    this.inactiveColor = AppColors.outline,
    this.thumbColor = AppColors.accentLime,
    this.height = 28,
    this.trackHeight = 4,
    this.thumbSize = 14,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;
  final double height;
  final double trackHeight;
  final double thumbSize;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragValue;

  double get _positionFraction {
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return 0;
    return (widget.position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  double get _fraction => _dragValue ?? _positionFraction;

  void _updateDrag(double dx, double width) {
    if (widget.duration <= Duration.zero || width <= 0) return;
    setState(() {
      _dragValue = (dx / width).clamp(0.0, 1.0);
    });
  }

  void _finishDrag() {
    final value = _dragValue;
    if (value == null) return;

    if (widget.duration > Duration.zero) {
      widget.onSeek(
        Duration(
          milliseconds: (widget.duration.inMilliseconds * value).round(),
        ),
      );
    }

    setState(() => _dragValue = null);
  }

  void _cancelDrag() {
    if (_dragValue == null) return;
    setState(() => _dragValue = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final fraction = _fraction;
        final enabled = widget.duration > Duration.zero;
        final trackTop = (widget.height - widget.trackHeight) / 2;

        return Semantics(
          slider: true,
          label: 'Seek bar',
          value: '${(fraction * 100).round()}%',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled
                ? (details) => _updateDrag(details.localPosition.dx, width)
                : null,
            onTapUp: enabled ? (_) => _finishDrag() : null,
            onTapCancel: enabled ? _cancelDrag : null,
            onHorizontalDragStart: enabled
                ? (details) => _updateDrag(details.localPosition.dx, width)
                : null,
            onHorizontalDragUpdate: enabled
                ? (details) => _updateDrag(details.localPosition.dx, width)
                : null,
            onHorizontalDragEnd: enabled ? (_) => _finishDrag() : null,
            onHorizontalDragCancel: enabled ? _cancelDrag : null,
            child: SizedBox(
              height: widget.height,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: trackTop,
                    height: widget.trackHeight,
                    child: Container(
                      decoration: BoxDecoration(
                        color: widget.inactiveColor.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(widget.trackHeight),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    width: width * fraction,
                    top: trackTop,
                    height: widget.trackHeight,
                    child: Container(
                      decoration: BoxDecoration(
                        color: widget.activeColor,
                        borderRadius: BorderRadius.circular(widget.trackHeight),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment(-1 + 2 * fraction, 0),
                    child: Container(
                      width: widget.thumbSize,
                      height: widget.thumbSize,
                      decoration: BoxDecoration(
                        color: widget.thumbColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
