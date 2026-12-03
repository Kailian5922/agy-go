import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Vertical tier of a bottom chat capsule that 极其喵 can stand on
/// (perch registry).
enum PerchKind {
  /// The main message composer capsule.
  composer,

  /// The live activity / permission status strip directly above the composer.
  strip,

  /// Queued messages, voice listening pill, or active virtual-display strip.
  dock,

  /// Alert banners, error cards, and approval cards above the strips.
  banner,
}

/// Resolved perch widget and its current bounding box in stage coordinates.
@immutable
class PerchSpot {
  const PerchSpot(this.perch, this.rect);

  final PetPerchState perch;
  final Rect rect;

  PerchKind get kind => perch.widget.kind;
  LayerLink get link => perch.link;
}

/// Tracks all live perches, avoid areas (e.g. jump-to-bottom button), and
/// cover overlays (e.g. `/` slash palette, `@` mention picker) under a stage.
class PerchRegistry extends ChangeNotifier {
  final List<PetPerchState> _perches = <PetPerchState>[];
  final List<PetAvoidState> _avoids = <PetAvoidState>[];
  final List<PetCoverState> _covers = <PetCoverState>[];

  /// The kind of perch currently occupied by the pet (`null` when hidden).
  final ValueNotifier<PerchKind?> occupied = ValueNotifier<PerchKind?>(null);

  /// Whether perches should composite their [LayerLink] leaders.
  final ValueNotifier<bool> leading = ValueNotifier<bool>(false);

  void _addPerch(PetPerchState p) {
    _perches.add(p);
    notifyListeners();
  }

  void _removePerch(PetPerchState p) {
    _perches.remove(p);
    notifyListeners();
  }

  void _addAvoid(PetAvoidState a) {
    _avoids.add(a);
    notifyListeners();
  }

  void _removeAvoid(PetAvoidState a) {
    _avoids.remove(a);
    notifyListeners();
  }

  void _addCover(PetCoverState c) {
    _covers.add(c);
    notifyListeners();
  }

  void _removeCover(PetCoverState c) {
    _covers.remove(c);
    notifyListeners();
  }

  void notifyGeometryChanged() => notifyListeners();

  /// Active perches with non-trivial rendered size in [stage] coordinates.
  List<PerchSpot> spots(RenderBox stage) => [
    for (final p in _perches)
      if (p.widget.active)
        if (p.rectIn(stage) case final rect?) PerchSpot(p, rect),
  ];

  /// Active keep-out rectangles in [stage] coordinates.
  List<Rect> avoids(RenderBox stage) => [
    for (final a in _avoids)
      if (a.widget.active) ?a.rectIn(stage),
  ];

  /// Whether an overlay panel is currently covering the perch zone.
  bool get covered => _covers.any((c) => c.widget.active);

  @override
  void dispose() {
    occupied.dispose();
    leading.dispose();
    super.dispose();
  }
}

/// Provides a [PerchRegistry] to descendant [PetPerch], [PetAvoid], and
/// [PetCover] widgets.
class PetPerchScope extends InheritedWidget {
  const PetPerchScope({
    super.key,
    required this.registry,
    required super.child,
  });

  final PerchRegistry registry;

  static PerchRegistry? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PetPerchScope>()?.registry;

  @override
  bool updateShouldNotify(PetPerchScope oldWidget) =>
      oldWidget.registry != registry;
}

Rect? _rectOf(BuildContext context, RenderBox stage, {double minSide = 0}) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || !stage.attached) {
    return null;
  }
  if (box.size.shortestSide < minSide) return null;
  try {
    final topLeft = box.localToGlobal(Offset.zero, ancestor: stage);
    return topLeft & box.size;
  } catch (_) {
    return null;
  }
}

/// Marks a bottom chat capsule whose top edge 极其喵 can stand on.
/// Outside a [PetPerchScope] (e.g. standalone widget tests), this is a zero-cost
/// pass-through.
class PetPerch extends StatefulWidget {
  const PetPerch({
    super.key,
    required this.kind,
    this.active = true,
    required this.child,
  });

  final PerchKind kind;
  final bool active;
  final Widget child;

  @override
  State<PetPerch> createState() => PetPerchState();
}

class PetPerchState extends State<PetPerch> {
  final LayerLink link = LayerLink();
  PerchRegistry? _registry;

  Rect? rectIn(RenderBox stage) => _rectOf(context, stage, minSide: 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._removePerch(this);
    _registry = registry;
    registry?._addPerch(this);
  }

  @override
  void didUpdateWidget(covariant PetPerch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active || oldWidget.kind != widget.kind) {
      _registry?.notifyGeometryChanged();
    }
  }

  @override
  void dispose() {
    _registry?._removePerch(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final registry = _registry;
    if (registry == null) return widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: registry.leading,
      builder: (context, leading, child) => _PetLeader(
        link: link,
        active: leading,
        onLayoutChanged: registry.notifyGeometryChanged,
        child: child,
      ),
      child: widget.child,
    );
  }
}

/// Lightweight [CompositedTransformTarget] equivalent that only creates a
/// [LeaderLayer] when the pet is active.
class _PetLeader extends SingleChildRenderObjectWidget {
  const _PetLeader({
    required this.link,
    required this.active,
    this.onLayoutChanged,
    super.child,
  });

  final LayerLink link;
  final bool active;
  final VoidCallback? onLayoutChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPetLeader(link, active, onLayoutChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderPetLeader renderObject,
  ) {
    renderObject
      ..link = link
      ..active = active
      ..onLayoutChanged = onLayoutChanged;
  }
}

class _RenderPetLeader extends RenderProxyBox {
  _RenderPetLeader(this._link, this._active, this._onLayoutChanged);

  LayerLink _link;
  set link(LayerLink value) {
    if (value == _link) return;
    _link = value;
    markNeedsPaint();
  }

  bool _active;
  set active(bool value) {
    if (value == _active) return;
    _active = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  VoidCallback? _onLayoutChanged;
  set onLayoutChanged(VoidCallback? value) {
    _onLayoutChanged = value;
  }

  Size? _lastSize;

  @override
  bool get alwaysNeedsCompositing => _active;

  @override
  void performLayout() {
    super.performLayout();
    _link.leaderSize = size;
    if (_lastSize != size) {
      _lastSize = size;
      _onLayoutChanged?.call();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_active) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final existing = layer;
    if (existing is LeaderLayer) {
      existing
        ..link = _link
        ..offset = offset;
    } else {
      layer = LeaderLayer(link: _link, offset: offset);
    }
    context.pushLayer(layer!, super.paint, Offset.zero);
  }
}

/// Marks a floating control (e.g. jump-to-bottom button) that 极其喵
/// steps aside from rather than standing over.
class PetAvoid extends StatefulWidget {
  const PetAvoid({super.key, this.active = true, required this.child});

  final bool active;
  final Widget child;

  @override
  State<PetAvoid> createState() => PetAvoidState();
}

class PetAvoidState extends State<PetAvoid> {
  PerchRegistry? _registry;

  Rect? rectIn(RenderBox stage) => _rectOf(context, stage, minSide: 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._removeAvoid(this);
    _registry = registry;
    registry?._addAvoid(this);
  }

  @override
  void didUpdateWidget(covariant PetAvoid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _registry?.notifyGeometryChanged();
    }
  }

  @override
  void dispose() {
    _registry?._removeAvoid(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Marks a floating popover (`/` slash palette, `@` mention picker) while open
/// so 极其喵 smoothly fades out and passes touches straight through.
class PetCover extends StatefulWidget {
  const PetCover({super.key, this.active = true, required this.child});

  final bool active;
  final Widget child;

  @override
  State<PetCover> createState() => PetCoverState();
}

class PetCoverState extends State<PetCover> {
  PerchRegistry? _registry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._removeCover(this);
    _registry = registry;
    registry?._addCover(this);
  }

  @override
  void didUpdateWidget(covariant PetCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _registry?.notifyGeometryChanged();
    }
  }

  @override
  void dispose() {
    _registry?._removeCover(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
