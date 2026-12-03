import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/pet_state.dart';
import '../theme/theme.dart';
import 'pet_perch.dart';
import 'starling_pet.dart';

/// Shared geometry and animation constants matching DSH Go's perch system.
abstract final class PetPerchMetrics {
  /// Minimum inset from either rounded end of the active perch capsule.
  static const double endInset = 14.0;

  /// Horizontal expansion on each side of a [PetAvoid] control (e.g. jump pill).
  static const double avoidGap = 8.0;

  /// Parabolic hop arc peak height when switching between stacked perches.
  static const double hopHeight = 18.0;
  static const Duration hopDuration = Duration(milliseconds: 360);

  /// Calm stroll speed along the active perch capsule (logical dp/sec).
  static const double walkSpeed = 30.0;

  /// Pulling higher than this above the perch triggers the slow floaty landing.
  static const double liftFallThreshold = 26.0;
  static const double maxLift = 150.0;

  /// Exact bottom-padding alignment measured from the v13 `72×72` sprite cells
  /// so Gemini-chan's boots & star-pillow sit flush on the glass top edge.
  static const double baselineOffsetFraction = 0.075;
}

/// Returns the valid horizontal `(lo, hi)` foot-center range in perch-local
/// coordinates for a perch of [perchWidth] and sprite of [petSize].
(double, double) perchHorizontalRange({
  required double perchWidth,
  required double petSize,
  double endInset = PetPerchMetrics.endInset,
}) {
  final halfBody = petSize * 0.34;
  final lo = endInset + halfBody;
  final hi = perchWidth - endInset - halfBody;
  if (hi <= lo) {
    final mid = perchWidth / 2;
    return (mid, mid);
  }
  return (lo, hi);
}

/// Clamps [desiredX] (in perch-local coordinates) inside the perch's rounded
/// ends and steps cleanly outside any overlapping [PetAvoid] rectangles
/// (inflated by [avoidGap] on each side, picking the nearer valid side).
double resolvePerchFootX({
  required double desiredX,
  required double perchWidth,
  required double perchLeftInStage,
  required double perchTopInStage,
  required double petSize,
  List<Rect> avoidRectsInStage = const [],
  double endInset = PetPerchMetrics.endInset,
  double avoidGap = PetPerchMetrics.avoidGap,
}) {
  final (lo, hi) = perchHorizontalRange(
    perchWidth: perchWidth,
    petSize: petSize,
    endInset: endInset,
  );
  var x = desiredX.clamp(lo, hi);
  if (hi <= lo || avoidRectsInStage.isEmpty) return x;

  final halfBody = petSize * 0.34;
  for (final avoid in avoidRectsInStage) {
    // Only step aside from controls that vertically overlap Gemini-chan's body.
    if (avoid.bottom <= perchTopInStage - petSize ||
        avoid.top >= perchTopInStage + 4.0) {
      continue;
    }
    final forbidLeft = avoid.left - perchLeftInStage - avoidGap - halfBody;
    final forbidRight = avoid.right - perchLeftInStage + avoidGap + halfBody;
    if (x > forbidLeft && x < forbidRight) {
      final canLeft = forbidLeft >= lo;
      final canRight = forbidRight <= hi;
      if (canLeft && canRight) {
        x = (x - forbidLeft).abs() <= (forbidRight - x).abs()
            ? forbidLeft
            : forbidRight;
      } else if (canLeft) {
        x = forbidLeft;
      } else if (canRight) {
        x = forbidRight;
      }
    }
  }
  return x.clamp(lo, hi);
}

/// Wraps the chat page so bottom capsules (`ComposerBar`, status strip, banners)
/// register via [PetPerch], jump-to-bottom buttons register via [PetAvoid], and
/// popovers (`/` slash menu, `@` mention picker) register via [PetCover].
class PetStage extends StatefulWidget {
  const PetStage({super.key, required this.child});

  final Widget child;

  @override
  State<PetStage> createState() => _PetStageState();
}

class _PetStageState extends State<PetStage> {
  final PerchRegistry _registry = PerchRegistry();
  final ValueNotifier<bool> _scrolling = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _registry.dispose();
    _scrolling.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PetPerchScope(
      registry: _registry,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollStartNotification) {
            _scrolling.value = true;
          } else if (n is ScrollEndNotification) {
            _scrolling.value = false;
          }
          return false;
        },
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _registry.notifyGeometryChanged();
            return false;
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              SizeChangedLayoutNotifier(child: widget.child),
              Positioned.fill(
                child: PetPerchLayer(
                  registry: _registry,
                  scrolling: _scrolling,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders Gemini-chan glued via [CompositedTransformFollower] to the topmost
/// active [PetPerch] in [registry], handling parabolic hops between perches,
/// avoid-zone stepping, cover fading, perch-bounded idle walks, and floaty
/// drag-lift/landing interruption recovery.
class PetPerchLayer extends ConsumerStatefulWidget {
  const PetPerchLayer({
    super.key,
    required this.registry,
    this.scrolling,
  });

  final PerchRegistry registry;
  final ValueNotifier<bool>? scrolling;

  @override
  ConsumerState<PetPerchLayer> createState() => PetPerchLayerState();
}

class PetPerchLayerState extends ConsumerState<PetPerchLayer>
    with TickerProviderStateMixin {
  PerchSpot? _spot;
  List<Rect> _avoids = const [];
  bool _covered = false;
  bool _polling = false;
  Offset? _lastFootInStage;

  // Parabolic hop between stacked perches (e.g. composer <-> status strip).
  late final AnimationController _hop = AnimationController(
    vsync: this,
    value: 1.0,
    duration: PetPerchMetrics.hopDuration,
  )..addListener(_onHopTick);
  Offset _hopFrom = Offset.zero;

  // Perch-bounded drag, slow floaty landing, walk stroll, and micro-fx.
  double? _activeFootX;
  double _dragLiftY = 0.0; // negative = lifted above perch
  double _fallVy = 0.0;
  bool _bouncedOnce = false;
  double _landSquash = 0.0;
  double _pokeBounce = 0.0;
  bool _facingRight = true;
  bool _showLabel = false;

  Ticker? _physicsTicker;
  Duration _lastTick = Duration.zero;

  int _lastSeenBubbleSeq = 0;
  String? _activeBubble;
  double _bubbleRemainingSec = 0.0;

  @visibleForTesting
  PerchKind? get activePerchKind => _spot?.kind;

  @visibleForTesting
  bool get isCovered => _covered;

  @visibleForTesting
  double? get resolvedFootX => _spot == null ? null : _currentFootX(_spot!);

  @override
  void initState() {
    super.initState();
    widget.registry.addListener(_schedulePoll);
    _schedulePoll();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-poll when screen size or keyboard viewInsets change.
    MediaQuery.sizeOf(context);
    MediaQuery.viewInsetsOf(context);
    _schedulePoll();
  }

  @override
  void didUpdateWidget(covariant PetPerchLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.removeListener(_schedulePoll);
      widget.registry.addListener(_schedulePoll);
      _schedulePoll();
    }
  }

  @override
  void dispose() {
    widget.registry.removeListener(_schedulePoll);
    widget.registry.occupied.value = null;
    widget.registry.leading.value = false;
    _hop.removeListener(_onHopTick);
    _hop.dispose();
    _physicsTicker?.dispose();
    super.dispose();
  }

  void _onHopTick() {
    if (mounted) setState(() {});
  }

  void _schedulePoll() {
    if (_polling || !mounted) return;
    _polling = true;
    SchedulerBinding.instance.addPostFrameCallback(_poll);
  }

  void _poll(Duration _) {
    _polling = false;
    if (!mounted) return;
    final stageBox = context.findRenderObject();
    if (stageBox is! RenderBox || !stageBox.hasSize || !stageBox.attached) {
      return;
    }

    final settings = ref.read(petSettingsProvider);
    final spots = widget.registry.spots(stageBox);
    PerchSpot? topmost;
    for (final s in spots) {
      if (topmost == null || s.rect.top < topmost.rect.top - 0.5) {
        topmost = s;
      }
    }
    final avoids = widget.registry.avoids(stageBox);
    final covered = widget.registry.covered;

    final oldSpot = _spot;
    final perchSwitched = topmost?.perch != oldSpot?.perch;
    final geometryChanged = perchSwitched ||
        (topmost != null &&
            oldSpot != null &&
            ((topmost.rect.width - oldSpot.rect.width).abs() > 0.5 ||
                (topmost.rect.left - oldSpot.rect.left).abs() > 0.5 ||
                (topmost.rect.top - oldSpot.rect.top).abs() > 0.5)) ||
        covered != _covered ||
        !_sameRects(avoids, _avoids);

    final showPet = settings.showInApp && topmost != null;
    if (widget.registry.leading.value != showPet) {
      widget.registry.leading.value = showPet;
    }
    final occupiedKind = (showPet && !covered) ? topmost.kind : null;
    if (widget.registry.occupied.value != occupiedKind) {
      widget.registry.occupied.value = occupiedKind;
    }

    final petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);
    ref
        .read(petHeadroomProvider.notifier)
        .set((showPet && !covered) ? petSize * 0.82 : 0.0);

    if (perchSwitched &&
        topmost != null &&
        oldSpot != null &&
        _lastFootInStage != null) {
      final newFootX = _computeFootXFor(
        topmost,
        avoids: avoids,
        petSize: petSize,
        positionFraction: settings.perchPosition,
      );
      final newFootInStage = topmost.rect.topLeft + Offset(newFootX, 0);
      _hopFrom = _lastFootInStage! - newFootInStage;
      if (AppMotion.reduced(context) ||
          _hopFrom.distance < 1.0 ||
          covered ||
          !settings.showInApp) {
        _hop.value = 1.0;
      } else {
        unawaited(_hop.forward(from: 0.0));
      }
      // Clear local walk offset when hopping to a differently-sized perch.
      if (!ref.read(petActionProvider).isDragging &&
          !ref.read(petActionProvider).isFalling) {
        _activeFootX = null;
      }
    }

    if (geometryChanged) {
      setState(() {
        _spot = topmost;
        _avoids = avoids;
        _covered = covered;
      });
    }

    final active = _spot;
    if (active != null) {
      final fx = _computeFootXFor(
        active,
        avoids: _avoids,
        petSize: petSize,
        positionFraction: settings.perchPosition,
      );
      _lastFootInStage = active.rect.topLeft + Offset(fx, 0);
    } else {
      _lastFootInStage = null;
    }
  }

  static bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i].topLeft - b[i].topLeft).distance > 0.5 ||
          a[i].size != b[i].size) {
        return false;
      }
    }
    return true;
  }

  double _computeFootXFor(
    PerchSpot spot, {
    required List<Rect> avoids,
    required double petSize,
    required double positionFraction,
  }) {
    final desired = _activeFootX ?? (spot.rect.width * positionFraction);
    return resolvePerchFootX(
      desiredX: desired,
      perchWidth: spot.rect.width,
      perchLeftInStage: spot.rect.left,
      perchTopInStage: spot.rect.top,
      petSize: petSize,
      avoidRectsInStage: avoids,
    );
  }

  double _currentFootX(PerchSpot spot) {
    final settings = ref.read(petSettingsProvider);
    final petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);
    return _computeFootXFor(
      spot,
      avoids: _avoids,
      petSize: petSize,
      positionFraction: settings.perchPosition,
    );
  }

  bool get _isUserTypingInComposer {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _syncPhysicsTicker({
    required bool reduced,
    required bool canWalk,
    required bool isFalling,
  }) {
    final needsTick = !reduced &&
        (canWalk ||
            isFalling ||
            _landSquash > 0.001 ||
            _pokeBounce > 0.001 ||
            _bubbleRemainingSec > 0.001);
    if (needsTick) {
      _physicsTicker ??= createTicker(_onPhysicsTick);
      if (!_physicsTicker!.isActive) {
        _lastTick = Duration.zero;
        _physicsTicker!.start();
      }
    } else {
      _physicsTicker?.stop();
    }
  }

  void _onPhysicsTick(Duration elapsed) {
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = ((elapsed - _lastTick).inMicroseconds / 1000000.0).clamp(
      0.0,
      0.05,
    );
    _lastTick = elapsed;
    if (!mounted) return;

    final action = ref.read(petActionProvider);
    final settings = ref.read(petSettingsProvider);
    final petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);
    final spot = _spot;
    var changed = false;

    // 1. Slow floaty landing back down onto the active perch top edge
    if (action.isFalling) {
      _fallVy = math.min(160.0, _fallVy + 215.0 * dt);
      _dragLiftY += _fallVy * dt;
      changed = true;
      if (_dragLiftY >= 0.0) {
        _dragLiftY = 0.0;
        if (!_bouncedOnce && _fallVy > 58.0) {
          _bouncedOnce = true;
          _fallVy = -_fallVy * 0.24;
          _landSquash = 0.85;
        } else {
          _fallVy = 0.0;
          _bouncedOnce = false;
          _landSquash = 1.0;
          _activeFootX = null;
          ref.read(petActionProvider.notifier).finishLanding();
        }
      }
    } else if (spot != null &&
        action.effectiveMood == PetMood.walk &&
        !action.isDragging &&
        !_covered &&
        !_isUserTypingInComposer &&
        !(widget.scrolling?.value ?? false)) {
      // 2. Calm horizontal stroll bounded by the active perch capsule
      final (lo, hi) = perchHorizontalRange(
        perchWidth: spot.rect.width,
        petSize: petSize,
      );
      if (hi - lo > 6.0) {
        final cur = _activeFootX ?? _currentFootX(spot);
        var next = cur + (_facingRight ? 1.0 : -1.0) * PetPerchMetrics.walkSpeed * dt;
        if (next <= lo) {
          next = lo;
          _facingRight = true;
        } else if (next >= hi) {
          next = hi;
          _facingRight = false;
        }
        final resolved = resolvePerchFootX(
          desiredX: next,
          perchWidth: spot.rect.width,
          perchLeftInStage: spot.rect.left,
          perchTopInStage: spot.rect.top,
          petSize: petSize,
          avoidRectsInStage: _avoids,
        );
        // Bounce direction cleanly if stepping into an avoid zone (e.g. jump pill).
        if ((resolved - next).abs() > 2.0) {
          _facingRight = !_facingRight;
        }
        _activeFootX = resolved;
        changed = true;
      }
    }

    if (_landSquash > 0) {
      _landSquash = math.max(0.0, _landSquash - dt * 4.2);
      changed = true;
    }
    if (_pokeBounce > 0) {
      _pokeBounce = math.max(0.0, _pokeBounce - dt * 5.0);
      changed = true;
    }
    if (_bubbleRemainingSec > 0) {
      _bubbleRemainingSec = math.max(0.0, _bubbleRemainingSec - dt);
      if (_bubbleRemainingSec <= 0) {
        _activeBubble = null;
      }
      changed = true;
    }

    final postAction = ref.read(petActionProvider);
    final stillWalking = postAction.effectiveMood == PetMood.walk &&
        !postAction.isDragging &&
        !_covered;
    if (!postAction.isFalling &&
        !stillWalking &&
        _landSquash <= 0.001 &&
        _pokeBounce <= 0.001 &&
        _bubbleRemainingSec <= 0.001) {
      _physicsTicker?.stop();
    }

    if (changed && mounted) {
      setState(() {});
    }
  }

  void _handleDragEndOrCancel() {
    final spot = _spot;
    final settings = ref.read(petSettingsProvider);
    final petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);
    if (spot != null && spot.rect.width > 1.0) {
      final finalX = _computeFootXFor(
        spot,
        avoids: _avoids,
        petSize: petSize,
        positionFraction: settings.perchPosition,
      );
      _activeFootX = finalX;
      unawaited(
        ref
            .read(petSettingsProvider.notifier)
            .setPerchPosition(finalX / spot.rect.width),
      );
    }
    final liftedHigh = -_dragLiftY > PetPerchMetrics.liftFallThreshold;
    if (liftedHigh) {
      _fallVy = 10.0;
      _bouncedOnce = false;
      ref.read(petActionProvider.notifier).endDrag(startSlowFall: true);
    } else {
      _dragLiftY = 0.0;
      _fallVy = 0.0;
      _bouncedOnce = false;
      _landSquash = 0.65;
      _activeFootX = null;
      ref.read(petActionProvider.notifier).endDrag(startSlowFall: false);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(petSettingsProvider);
    if (!settings.showInApp) {
      _physicsTicker?.stop();
      if (widget.registry.leading.value) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.registry.leading.value = false;
          widget.registry.occupied.value = null;
          ref.read(petHeadroomProvider.notifier).set(0.0);
        });
      }
      return const SizedBox.shrink();
    }

    final spot = _spot;
    if (spot == null) {
      _schedulePoll();
      return const SizedBox.shrink();
    }

    final action = ref.watch(petActionProvider);
    final isPrism = ref.watch(petPrismModeProvider);
    final reduced = AppMotion.reduced(context);
    final petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);

    if (action.bubbleSeq != _lastSeenBubbleSeq) {
      _lastSeenBubbleSeq = action.bubbleSeq;
      if (action.bubbleText != null && action.bubbleText!.isNotEmpty) {
        _activeBubble = action.bubbleText;
        _bubbleRemainingSec = 2.8;
      }
    }

    final canWalk = action.effectiveMood == PetMood.walk &&
        !action.isDragging &&
        !action.isFalling &&
        !_covered;
    _syncPhysicsTicker(
      reduced: reduced,
      canWalk: canWalk,
      isFalling: action.isFalling,
    );

    final footX = _computeFootXFor(
      spot,
      avoids: _avoids,
      petSize: petSize,
      positionFraction: settings.perchPosition,
    );

    // Parabolic hop offset while transitioning between perches
    var hopDx = 0.0;
    var hopDy = 0.0;
    if (_hop.isAnimating) {
      final t = Curves.easeOutCubic.transform(_hop.value);
      hopDx = _hopFrom.dx * (1.0 - t);
      hopDy = _hopFrom.dy * (1.0 - t) -
          math.sin(math.pi * _hop.value) * PetPerchMetrics.hopHeight;
    }

    final baselineOffset = petSize * PetPerchMetrics.baselineOffsetFraction;
    final flipX = action.effectiveMood == PetMood.walk ? !_facingRight : false;
    final alignRight = footX > spot.rect.width * 0.55;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: spot.link,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topLeft,
            followerAnchor: Alignment.bottomCenter,
            offset: Offset(
              footX + hopDx,
              baselineOffset + _dragLiftY + hopDy,
            ),
            child: IgnorePointer(
              ignoring: _covered,
              child: AnimatedOpacity(
                opacity: _covered ? 0.0 : 1.0,
                duration: AppMotion.of(
                  context,
                  const Duration(milliseconds: 160),
                ),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) {
                    _fallVy = 0.0;
                    _bouncedOnce = false;
                    _activeFootX = footX;
                    _dragLiftY = -10.0;
                    ref.read(petActionProvider.notifier).beginDrag();
                  },
                  onPanUpdate: (details) {
                    final (lo, hi) = perchHorizontalRange(
                      perchWidth: spot.rect.width,
                      petSize: petSize,
                    );
                    setState(() {
                      _activeFootX =
                          ((_activeFootX ?? footX) + details.delta.dx)
                              .clamp(lo, hi);
                      _dragLiftY = (_dragLiftY + details.delta.dy)
                          .clamp(-PetPerchMetrics.maxLift, 0.0);
                      if (details.delta.dx.abs() > 0.5) {
                        _facingRight = details.delta.dx > 0;
                      }
                    });
                  },
                  onPanEnd: (_) => _handleDragEndOrCancel(),
                  onPanCancel: () {
                    if (ref.read(petActionProvider).isDragging) {
                      _handleDragEndOrCancel();
                    }
                  },
                  onTap: () {
                    ref.read(petActionProvider.notifier).recordTap();
                    setState(() {
                      _pokeBounce = 1.0;
                      _showLabel = !_showLabel;
                    });
                  },
                  onLongPress: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PetSettingsPage(),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: alignRight
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      if (_showLabel)
                        PetStatusPill(
                          mood: action.effectiveMood,
                          isPrism: isPrism,
                        )
                      else if (_activeBubble != null &&
                          _bubbleRemainingSec > 0)
                        PetMicroBubble(
                          text: _activeBubble!,
                          opacity: _bubbleRemainingSec < 0.35
                              ? (_bubbleRemainingSec / 0.35).clamp(0.0, 1.0)
                              : 1.0,
                        ),
                      StarlingAvatar(
                        mood: action.effectiveMood,
                        size: petSize,
                        isPrism: isPrism,
                        flipX: flipX,
                        landSquash: _landSquash,
                        pokeBounce: _pokeBounce,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
