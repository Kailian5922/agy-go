// Adapted from DSH Go (AGPL-3.0) and Kyant0/AndroidLiquidGlass (Apache-2.0) —
// see THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'liquid_controls.dart';

class PillSegment<T> {
  const PillSegment(this.value, this.label);
  final T value;
  final String label;
}

/// Capsule segmented control with sliding thumb, drag support, single-line CJK safety,
/// and Kyant0/AndroidLiquidGlass crystal magnifying droplet refraction over labels
/// during press, drag, and tap transitions when Liquid Glass material is active.
class SegmentedPill<T> extends StatefulWidget {
  const SegmentedPill({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = true,
    this.height = 36,
    this.onReselect,
  }) : assert(segments.length >= 2);

  final List<PillSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final ValueChanged<T>? onReselect;
  final bool expand;
  final double height;

  static const inset = 3.0;
  static const _labelPadding = 14.0;

  static TextStyle labelStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .labelLarge!
      .copyWith(fontSize: 13.5, height: 1.2, letterSpacing: 0.1);

  static double naturalWidth(BuildContext context, List<String> labels) {
    final style = labelStyle(context).copyWith(fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return labels.length * (widest + 2 * _labelPadding) + 2 * inset;
  }

  @override
  State<SegmentedPill<T>> createState() => _SegmentedPillState<T>();
}

class _SegmentedPillState<T> extends State<SegmentedPill<T>>
    with SingleTickerProviderStateMixin {
  late LiquidDragPhysics _physics;
  bool _dragging = false;
  double _dragIndex = 0.0;
  int _lastTickIndex = 0;

  int get _index {
    final i = widget.segments.indexWhere((s) => s.value == widget.selected);
    return i < 0 ? 0 : i;
  }

  LiquidDragPhysics _createPhysics(int initialIndex, int count) =>
      LiquidDragPhysics(
        vsync: this,
        initialValue: initialIndex.toDouble(),
        minValue: 0.0,
        maxValue: math.max(1, count - 1).toDouble(),
        pressedScaleX: 1.12,
        pressedScaleY: 1.24,
        velocityDivisor: 20.0,
      );

  @override
  void initState() {
    super.initState();
    _lastTickIndex = _index;
    _dragIndex = _index.toDouble();
    _physics = _createPhysics(_index, widget.segments.length);
  }

  @override
  void didUpdateWidget(SegmentedPill<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.segments.length != widget.segments.length) {
      _dragIndex = _index.toDouble();
      _lastTickIndex = _index;
      _physics.reconfigureBounds(
        minValue: 0.0,
        maxValue: math.max(1, widget.segments.length - 1).toDouble(),
        value: _dragIndex,
      );
      return;
    }
    if (!_dragging) {
      final target = _index.toDouble();
      final changed = oldWidget.selected != widget.selected;
      _dragIndex = target;
      _lastTickIndex = _index;
      if ((_physics.targetValue - target).abs() > 1e-4) {
        final allowMotion = !AppMotion.reduced(context);
        final liquid = DshSurfaces.of(context).isLiquidGlass;
        _physics.animateToValue(
          target,
          withDroplet: changed && allowMotion && liquid,
        );
      }
    }
  }

  void _scheduleControlledReconcile() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _dragging) return;
      final target = _index.toDouble();
      if ((_physics.targetValue - target).abs() > 1e-4) {
        _dragIndex = target;
        _lastTickIndex = _index;
        _physics.animateToValue(target, withDroplet: false);
      }
    });
  }

  @override
  void dispose() {
    _physics.dispose();
    super.dispose();
  }

  void _pick(int index, {bool tick = true, bool animateDroplet = true}) {
    final onChanged = widget.onChanged;
    if (onChanged == null) return;
    final clamped = index.clamp(0, widget.segments.length - 1);
    final value = widget.segments[clamped].value;
    final allowMotion = !AppMotion.reduced(context);
    final liquid = DshSurfaces.of(context).isLiquidGlass;
    _dragIndex = clamped.toDouble();
    _lastTickIndex = clamped;
    _physics.animateToValue(
      clamped.toDouble(),
      withDroplet: animateDroplet && allowMotion && liquid,
    );
    if (value != widget.selected) {
      if (tick && allowMotion) HapticFeedback.selectionClick();
      onChanged(value);
      _scheduleControlledReconcile();
    }
  }

  void _tap(int index) {
    final value = widget.segments[index].value;
    if (value == widget.selected && widget.onReselect != null) {
      return widget.onReselect!(value);
    }
    _pick(index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final surfaces = DshSurfaces.of(context);
    final liquid = surfaces.isLiquidGlass;
    final dark = theme.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final n = widget.segments.length;
    final track = liquid
        ? (dark
              ? Colors.white.withValues(alpha: 0.08)
              : colors.onSurface.withValues(alpha: 0.055))
        : (dark
              ? Colors.white.withValues(alpha: 0.07)
              : colors.onSurface.withValues(alpha: 0.06));
    final trackSide = liquid
        ? BorderSide(
            color: dark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.72),
            width: 0.65,
          )
        : BorderSide.none;
    final restThumb = dark ? Colors.white.withValues(alpha: 0.2) : Colors.white;
    final style = SegmentedPill.labelStyle(context);
    final height = math.max(
      widget.height,
      MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height! +
          2 * SegmentedPill.inset +
          14,
    );
    final allowMotion = !AppMotion.reduced(context);
    final isRtl = Directionality.maybeOf(context) == TextDirection.rtl;

    Widget pill(double width) {
      final segment = (width - 2 * SegmentedPill.inset) / n;
      final thumbHeight = height - 2 * SegmentedPill.inset;

      return RepaintBoundary(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: enabled
              ? (d) {
                  _dragging = true;
                  final localX = isRtl
                      ? width - d.localPosition.dx
                      : d.localPosition.dx;
                  final idx = ((localX - SegmentedPill.inset) / segment - 0.5)
                      .clamp(0.0, (n - 1).toDouble());
                  _dragIndex = idx;
                  _lastTickIndex = idx.round().clamp(0, n - 1);
                  if (liquid && allowMotion) {
                    _physics.press();
                  }
                  _physics.dragTo(_dragIndex);
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) {
                  if (!_dragging) return;
                  final dx = isRtl ? -d.delta.dx : d.delta.dx;
                  _dragIndex = (_dragIndex + dx / segment).clamp(
                    0.0,
                    (n - 1).toDouble(),
                  );
                  final under = _dragIndex.round().clamp(0, n - 1);
                  if (allowMotion && under != _lastTickIndex) {
                    _lastTickIndex = under;
                    HapticFeedback.selectionClick();
                  }
                  _physics.dragTo(_dragIndex);
                }
              : null,
          onHorizontalDragEnd: enabled
              ? (_) {
                  if (!_dragging) return;
                  _dragging = false;
                  final target = _dragIndex.round().clamp(0, n - 1);
                  _pick(target, tick: false, animateDroplet: true);
                  if (!liquid || !allowMotion) {
                    _physics.release();
                  }
                }
              : null,
          onHorizontalDragCancel: () {
            if (!_dragging) return;
            _dragging = false;
            _dragIndex = _index.toDouble();
            _physics.animateToValue(_dragIndex, withDroplet: false);
            _physics.release();
          },
          child: Opacity(
            opacity: enabled ? 1 : 0.5,
            child: AnimatedBuilder(
              animation: _physics,
              builder: (context, _) {
              final rawPos = _physics.value.clamp(0.0, (n - 1).toDouble());
              final visualPos = isRtl ? (n - 1) - rawPos : rawPos;
              final left = SegmentedPill.inset + visualPos * segment;
              final current = rawPos.round().clamp(0, n - 1);
              final p = liquid ? _physics.pressProgress : 0.0;
              final restOpacity = (1.0 - p * 0.92).clamp(0.0, 1.0);

              return Container(
                width: width,
                height: height,
                decoration: ShapeDecoration(
                  color: track,
                  shape: StadiumBorder(side: trackSide),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 1. Resting solid/sheen capsule BEHIND labels (dissolves via
                    //    direct alpha scaling without pushing an Opacity saveLayer).
                    if (restOpacity > 0.01)
                      Positioned(
                        left: left,
                        top: SegmentedPill.inset,
                        width: segment,
                        height: thumbHeight,
                        child: DecoratedBox(
                          decoration: liquid
                              ? ShapeDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: dark
                                        ? [
                                            Colors.white.withValues(
                                              alpha: 0.28 * restOpacity,
                                            ),
                                            Colors.white.withValues(
                                              alpha: 0.14 * restOpacity,
                                            ),
                                          ]
                                        : [
                                            Colors.white.withValues(
                                              alpha: 0.96 * restOpacity,
                                            ),
                                            Colors.white.withValues(
                                              alpha: 0.80 * restOpacity,
                                            ),
                                          ],
                                  ),
                                  shape: StadiumBorder(
                                    side: BorderSide(
                                      color: dark
                                          ? Colors.white.withValues(
                                              alpha: 0.34 * restOpacity,
                                            )
                                          : Colors.white.withValues(
                                              alpha: 0.96 * restOpacity,
                                            ),
                                      width: 0.8,
                                    ),
                                  ),
                                  shadows: restOpacity > 0.15
                                      ? [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha:
                                                  (dark ? 0.30 : 0.10) *
                                                  restOpacity,
                                            ),
                                            blurRadius: 8,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                )
                              : ShapeDecoration(
                                  color: restThumb.withValues(
                                    alpha: restThumb.a * restOpacity,
                                  ),
                                  shape: const StadiumBorder(),
                                  shadows: dark || restOpacity <= 0.15
                                      ? null
                                      : [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.08 * restOpacity,
                                            ),
                                            blurRadius: 6,
                                            offset: const Offset(0, 1),
                                          ),
                                        ],
                                ),
                        ),
                      ),
                    // 2. Interactive segment labels
                    Row(
                      children: [
                        for (var i = 0; i < n; i++)
                          Expanded(
                            child: Semantics(
                              button: true,
                              enabled: enabled,
                              onTap: enabled ? () => _tap(i) : null,
                              selected: i == _index,
                              inMutuallyExclusiveGroup: true,
                              label: widget.segments[i].label,
                              excludeSemantics: true,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: enabled ? () => _tap(i) : null,
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        widget.segments[i].label,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: style.copyWith(
                                          fontWeight: i == current
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: i == current
                                              ? (liquid && p > 0.15
                                                    ? colors.primary
                                                    : colors.onSurface)
                                              : colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    // 3. Crystal-clear magnifying water-droplet lens ABOVE labels
                    //    during press/drag/transition so text optically bends &
                    //    prismatically disperses through the glass bubble.
                    if (liquid && p > 0.01)
                      Positioned(
                        left: left,
                        top: SegmentedPill.inset,
                        width: segment,
                        height: thumbHeight,
                        child: IgnorePointer(
                          child: LiquidDropletLens(
                            width: segment,
                            height: thumbHeight,
                            pressProgress: p,
                            scaleX: _physics.effectiveScaleX,
                            scaleY: _physics.effectiveScaleY,
                            repaint: _physics,
                            refractionHeight: 8.5,
                            refractionAmount: 16.0,
                            depthEffect: 0.92,
                            chromaticAberration: 1.18,
                            overlayOnly: true,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        ),
      );
    }

    if (!widget.expand) {
      return pill(
        SegmentedPill.naturalWidth(context, [
          for (final s in widget.segments) s.label,
        ]),
      );
    }
    return LayoutBuilder(builder: (context, c) => pill(c.maxWidth));
  }
}
