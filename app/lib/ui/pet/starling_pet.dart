import 'dart:math' as math;

import 'package:acp_client/acp_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/chat_state.dart';
import '../../state/pet_state.dart';
import '../../state/phone_state.dart';
import '../../state/run_pulse.dart';
import '../chat/tool_format.dart';
import '../common/brief_notice.dart';
import '../common/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'gemini_pet_sprite.dart';

/// Animated dual-form pixel-art companion ("极其喵")
/// backed by the v13 nearest-neighbor sprite atlases.
class StarlingAvatar extends StatelessWidget {
  const StarlingAvatar({
    super.key,
    required this.mood,
    this.size = 56,
    this.isPrism = false,
    this.flipX = false,
    this.landSquash = 0,
    this.pokeBounce = 0,
    this.showShadow = true,
    this.tempo = 1.0,
  });

  final PetMood mood;
  final double size;
  final bool isPrism;
  final bool flipX;
  final double landSquash;
  final double pokeBounce;
  final bool showShadow;
  final double tempo;

  @override
  Widget build(BuildContext context) {
    return GeminiPixelSprite(
      mood: mood,
      size: size,
      isPrism: isPrism,
      flipX: flipX,
      landSquash: landSquash,
      pokeBounce: pokeBounce,
      showShadow: showShadow,
      tempo: tempo,
    );
  }
}

/// Pan recognizer with a tight drag slop strictly below `HomeShell`'s
/// left-drawer (`8dp`) and right quick-panel (`touchSlop`) thresholds so
/// dragging 极其喵 in any direction (horizontal, vertical, or diagonal) always
/// wins the gesture arena instead of sliding open the side panels, while still
/// preserving comfortable tap and long-press tolerance.
class PetPanGestureRecognizer extends PanGestureRecognizer {
  PetPanGestureRecognizer({super.debugOwner});

  static const double maxDragSlop = 6.0;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final hitSlop = computeHitSlop(pointerDeviceKind, gestureSettings);
    final slop = math.min(maxDragSlop, hitSlop);
    return globalDistanceMoved.abs() > slop;
  }
}

/// Opaque, forgiving touch target for 极其喵 that pairs [PetPanGestureRecognizer]
/// with tap and long-press recognition.
class PetGestureTarget extends StatelessWidget {
  const PetGestureTarget({
    super.key,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onTap,
    required this.onLongPress,
    this.hitPadding = const EdgeInsets.fromLTRB(10, 10, 10, 0),
    required this.child,
  });

  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final GestureDragCancelCallback onDragCancel;
  final GestureTapCallback onTap;
  final GestureLongPressCallback onLongPress;
  final EdgeInsets hitPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        PetPanGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<PetPanGestureRecognizer>(
              () => PetPanGestureRecognizer(debugOwner: this),
              (PetPanGestureRecognizer instance) {
                instance
                  ..onStart = onDragStart
                  ..onUpdate = onDragUpdate
                  ..onEnd = onDragEnd
                  ..onCancel = onDragCancel
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onlyAcceptDragOnThreshold = true
                  ..gestureSettings = gestureSettings;
              },
            ),
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(debugOwner: this),
              (TapGestureRecognizer instance) {
                instance
                  ..onTap = onTap
                  ..gestureSettings = gestureSettings;
              },
            ),
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(debugOwner: this),
              (LongPressGestureRecognizer instance) {
                instance
                  ..onLongPress = onLongPress
                  ..gestureSettings = gestureSettings;
              },
            ),
      },
      child: Padding(padding: hitPadding, child: child),
    );
  }
}

/// Draggable in-app floating companion resting over HomeShell.
///
/// Features:
/// - Layered interruption & recovery via [petActionProvider] (dragging, slow
///   landing fall, 5-tap pout, and idle strolls ALWAYS settle cleanly back to
///   the live underlying agent mood).
/// - Drag-to-lift with floaty slow parachute landing physics back to perch.
/// - Autonomous gentle patrol walk during calm idle.
/// - Single tap pokes & toggles live status pill; 5 rapid taps trigger pout;
///   long press opens [PetSettingsPage].
class StarlingPetOverlay extends ConsumerStatefulWidget {
  const StarlingPetOverlay({super.key});

  @override
  ConsumerState<StarlingPetOverlay> createState() => _StarlingPetOverlayState();
}

/// Legacy alias kept for compatibility.
typedef DraggableInAppPet = StarlingPetOverlay;

class _StarlingPetOverlayState extends ConsumerState<StarlingPetOverlay>
    with SingleTickerProviderStateMixin {
  static const double _perchBottom = 96.0;
  static const double _liftFallThreshold = 28.0;

  double _right = 14.0;
  double _bottom = _perchBottom;
  bool _facingRight = true;

  // Slow parachute fall physics + tactile micro-animations.
  Ticker? _physicsTicker;
  Duration _lastTick = Duration.zero;
  double _fallVy = 0.0;
  bool _bouncedOnce = false;
  double _landSquash = 0.0;
  double _pokeBounce = 0.0;

  // Ephemeral speech micro-bubble driven by action transitions.
  int _lastSeenBubbleSeq = 0;
  String? _activeBubble;
  double _bubbleRemainingSec = 0.0;

  // Latest viewport metrics captured during build for physics bounds.
  double _viewportW = 390.0;
  double _petSize = 68.0;

  @override
  void dispose() {
    _physicsTicker?.dispose();
    super.dispose();
  }

  void _syncPhysicsTicker({
    required bool reduced,
    required bool isWalking,
    required bool isFalling,
  }) {
    final needsTick = !reduced &&
        (isWalking ||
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
    final maxRight = math.max(12.0, _viewportW - _petSize - 12.0);
    var changed = false;

    // 1. Slow floaty gravity landing back to perch height
    if (action.isFalling) {
      _fallVy = math.min(160.0, _fallVy + 215.0 * dt);
      _bottom -= _fallVy * dt;
      changed = true;
      if (_bottom <= _perchBottom) {
        _bottom = _perchBottom;
        if (!_bouncedOnce && _fallVy > 58.0) {
          _bouncedOnce = true;
          _fallVy = -_fallVy * 0.24;
          _landSquash = 0.85;
        } else {
          _fallVy = 0.0;
          _bouncedOnce = false;
          _landSquash = 1.0;
          ref.read(petActionProvider.notifier).finishLanding();
        }
      }
    } else if (action.effectiveMood == PetMood.walk && !action.isDragging) {
      // 2. Gentle horizontal stroll along bottom perch during calm idle
      final dx = (_facingRight ? 1.0 : -1.0) * 34.0 * dt;
      // Since `_right` is measured from the right edge, moving right decreases `_right`.
      _right -= dx;
      if (_right < 14.0) {
        _right = 14.0;
        _facingRight = false;
      } else if (_right > maxRight) {
        _right = maxRight;
        _facingRight = true;
      }
      changed = true;
    }

    // 3. Decay landing squash, poke bounce, and micro-bubble timer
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
    final stillNeedsTick = postAction.isFalling ||
        (postAction.effectiveMood == PetMood.walk && !postAction.isDragging) ||
        _landSquash > 0.001 ||
        _pokeBounce > 0.001 ||
        _bubbleRemainingSec > 0.001;
    if (!stillNeedsTick) {
      _physicsTicker?.stop();
    }

    if (changed && mounted) {
      setState(() {});
    }
  }

  void _handleDragEndOrCancel() {
    final reduced = AppMotion.reduced(context);
    final lifted = !reduced && _bottom > _perchBottom + _liftFallThreshold;
    if (lifted) {
      _fallVy = 10.0;
      _bouncedOnce = false;
      ref.read(petActionProvider.notifier).endDrag(startSlowFall: true);
    } else {
      if (reduced && _bottom > _perchBottom) {
        _bottom = _perchBottom;
      }
      _fallVy = 0.0;
      _bouncedOnce = false;
      _landSquash = reduced ? 0.0 : 0.65;
      ref.read(petActionProvider.notifier).endDrag(startSlowFall: false);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(petSettingsProvider);
    if (!settings.showInApp) {
      _physicsTicker?.stop();
      return const SizedBox.shrink();
    }

    final action = ref.watch(petActionProvider);
    final isPrism = ref.watch(petPrismModeProvider);
    final reduced = AppMotion.reduced(context);
    final size = MediaQuery.sizeOf(context);

    _viewportW = size.width;
    _petSize = settings.petSizeDp.toDouble().clamp(48.0, 112.0);

    // Pick up newly emitted action bubbles without spamming rebuilds
    if (action.bubbleSeq != _lastSeenBubbleSeq) {
      _lastSeenBubbleSeq = action.bubbleSeq;
      if (action.bubbleText != null && action.bubbleText!.isNotEmpty) {
        _activeBubble = action.bubbleText;
        _bubbleRemainingSec = 2.8;
      }
    }

    _syncPhysicsTicker(
      reduced: reduced,
      isWalking: action.effectiveMood == PetMood.walk && !action.isDragging,
      isFalling: action.isFalling,
    );

    final maxRight = math.max(8.0, size.width - _petSize - 8.0);
    final maxBottom = math.max(76.0, size.height - _petSize - 92.0);
    final clampedRight = _right.clamp(8.0, maxRight);
    final clampedBottom = _bottom.clamp(76.0, maxBottom);
    final isLeftHalf = clampedRight > (size.width - _petSize) / 2;

    final flipX = action.effectiveMood == PetMood.walk ? !_facingRight : false;

    return Positioned(
      right: isLeftHalf ? null : clampedRight,
      left: isLeftHalf
          ? (size.width - _petSize - clampedRight).clamp(8.0, maxRight)
          : null,
      bottom: clampedBottom,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: isLeftHalf
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.end,
        children: [
          if (_activeBubble != null && _bubbleRemainingSec > 0)
            IgnorePointer(
              child: PetMicroBubble(
                text: _activeBubble!,
                opacity: _bubbleRemainingSec < 0.35
                    ? (_bubbleRemainingSec / 0.35).clamp(0.0, 1.0)
                    : 1.0,
              ),
            ),
          PetGestureTarget(
            hitPadding: const EdgeInsets.all(6),
            onDragStart: (_) {
              _fallVy = 0.0;
              _bouncedOnce = false;
              ref.read(petActionProvider.notifier).beginDrag();
              setState(() {});
            },
            onDragUpdate: (details) {
              setState(() {
                _right = (_right - details.delta.dx).clamp(8.0, maxRight);
                _bottom = (_bottom - details.delta.dy).clamp(76.0, maxBottom);
                if (details.delta.dx.abs() > 0.5) {
                  _facingRight = details.delta.dx > 0;
                }
              });
            },
            onDragEnd: (_) => _handleDragEndOrCancel(),
            onDragCancel: () {
              if (ref.read(petActionProvider).isDragging) {
                _handleDragEndOrCancel();
              }
            },
            onTap: () {
              ref.read(petActionProvider.notifier).recordTap();
              setState(() {
                _pokeBounce = 1.0;
              });
            },
            onLongPress: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const PetSettingsPage()),
            ),
            child: ListenableBuilder(
              listenable: ref.watch(runPulseProvider),
              builder: (context, _) {
                final pulse = ref.read(runPulseProvider);
                final mood = action.effectiveMood;
                final tempo = switch (mood) {
                  PetMood.working || PetMood.thinking => pulse.petTempo,
                  PetMood.waitingApproval => 0.85,
                  _ => 1.0,
                };
                return StarlingAvatar(
                  mood: mood,
                  size: _petSize,
                  isPrism: isPrism,
                  flipX: flipX,
                  landSquash: _landSquash,
                  pokeBounce: _pokeBounce,
                  tempo: tempo,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class PetMicroBubble extends StatelessWidget {
  const PetMicroBubble({super.key, required this.text, required this.opacity});

  final String text;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final clampedOpacity = opacity.clamp(0.0, 1.0);
    // Use non-blurred liquid-sheen pill surface instead of a live BackdropFilter
    // shader: floating pet bubbles live inside CompositedTransformFollower and
    // fade out with opacity, where GPU backdrop refraction causes visible
    // double-layering/offset artifacts.
    Widget bubble = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 210),
      child: GlassSurface(
        tier: GlassTier.pill,
        blur: false,
        stadium: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    if (clampedOpacity < 0.999) {
      bubble = Opacity(opacity: clampedOpacity, child: bubble);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: bubble,
    );
  }
}

class PetStatusPill extends ConsumerWidget {
  const PetStatusPill({super.key, required this.mood, required this.isPrism});

  final PetMood mood;
  final bool isPrism;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(
      chatProvider.select(
        (c) => (
          isBusy: c.isBusy,
          isStopping: c.isStopping,
          livePhase: c.livePhase,
          liveStatusLabel: c.liveStatusLabel,
          activeRetry: c.activeRetry,
          pendingPermissions: c.pendingPermissions,
          backgroundRunningIds: c.backgroundRunningIds,
          backgroundSummaries: c.backgroundSummaries,
          sessionCwd: c.sessionCwd,
          plan: c.transcript.plan,
          lastItem: c.transcript.items.isNotEmpty
              ? c.transcript.items.last
              : null,
        ),
      ),
    );
    final phoneApprovals = ref.watch(
      phoneControlProvider.select((p) => p.pendingApprovals),
    );
    final hasPendingApproval =
        chat.pendingPermissions.isNotEmpty || phoneApprovals.isNotEmpty;

    String detail;
    if (mood.isTransientUserMood) {
      detail = mood.label;
    } else if (chat.isBusy || hasPendingApproval) {
      final assistant = chat.lastItem is AssistantTranscriptItem
          ? chat.lastItem as AssistantTranscriptItem
          : null;
      final activeTools = assistant != null
          ? assistant.toolCalls.where((t) => t.isRunning).toList()
          : const <AcpToolCall>[];
      final pendingApprovalLabel = chat.pendingPermissions.isNotEmpty
          ? formatNativeToolLiveStatus(
              chat.pendingPermissions.first.request.toolCall,
              workspaceCwd: chat.sessionCwd,
            )
          : (phoneApprovals.isNotEmpty ? phoneApprovals.first.summary : null);
      detail = resolveNativeHeaderStatus(
        phase: chat.livePhase,
        activeToolStatus: activeTools.isNotEmpty
            ? formatNativeToolLiveStatus(
                activeTools.last,
                workspaceCwd: chat.sessionCwd,
              )
            : null,
        nativeStatusLabel: chat.liveStatusLabel,
        activePlanLabel:
            chat.plan.where((p) => p.isInProgress).firstOrNull?.content,
        liveThoughtHeadline: chat.livePhase == TurnLivePhase.thinking
            ? latestAssistantThoughtHeadline(assistant)
            : null,
        activeRetry: chat.activeRetry,
        isStopping: chat.isStopping,
        hasPendingApproval: hasPendingApproval,
        pendingApprovalLabel: pendingApprovalLabel,
        activeToolCount: activeTools.length,
      );
    } else if (chat.backgroundSummaries.values.any(
      (s) => s.hasPendingPermission,
    )) {
      final bgPendingCount = chat.backgroundSummaries.values
          .where((s) => s.hasPendingPermission)
          .length;
      detail = context.tr(
        '后台待确认 ($bgPendingCount)',
        'Pending ($bgPendingCount)',
      );
    } else if (chat.backgroundRunningIds.isNotEmpty) {
      final first = chat.backgroundSummaries[chat.backgroundRunningIds.first];
      if (chat.backgroundRunningIds.length == 1 &&
          first?.activeToolLabel != null &&
          first!.activeToolLabel!.trim().isNotEmpty) {
        detail = context.tr(
          '后台 · ${first.activeToolLabel!.trim()}',
          'BG · ${first.activeToolLabel!.trim()}',
        );
      } else {
        detail = context.tr(
          '后台运行 (${chat.backgroundRunningIds.length})',
          'Running (${chat.backgroundRunningIds.length})',
        );
      }
    } else {
      detail = mood.label;
    }

    final prefix = isPrism
        ? context.tr('极其喵✦', 'Starling✦')
        : context.tr('极其喵', 'Starling');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: GlassSurface(
          tier: GlassTier.pill,
          blur: false,
          stadium: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              '$prefix · $detail',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 极其喵 companion & desktop overlay settings page.
class PetSettingsPage extends ConsumerStatefulWidget {
  const PetSettingsPage({super.key});

  @override
  ConsumerState<PetSettingsPage> createState() => _PetSettingsPageState();
}

typedef PetSettingsScreen = PetSettingsPage;

class _PetSettingsPageState extends ConsumerState<PetSettingsPage> {
  PetMood _previewMood = PetMood.idle;
  bool _previewPrism = false;

  static final _sizePresets = <(int dp, String zh, String en)>[
    (54, '小', 'S'),
    (68, tr('中', 'Medium'), 'M'),
    (84, '大', 'L'),
  ];

  @override
  Widget build(BuildContext context) {
    final pet = ref.watch(petSettingsProvider);
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    return AppPage.list(
      title: context.tr('极其喵', 'Starling Pet'),
      subtitle: Text(
        context.tr(
          'AGY Go 双形态像素桌宠与桌面悬浮球',
          'Dual-form pixel companion & floating overlay ball',
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          final values = PetMood.values;
                          final nextIdx =
                              (values.indexOf(_previewMood) + 1) % values.length;
                          setState(() => _previewMood = values[nextIdx]);
                        },
                        child: StarlingAvatar(
                          mood: _previewMood,
                          size: 76,
                          isPrism: _previewPrism,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    context.tr(
                                      '极其喵 · ${_previewMood.label}',
                                      'Starling · ${_previewMood.label}',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                FilterChip(
                                  label: Text(
                                    _previewPrism
                                        ? context.tr('炫彩预览', 'Prism')
                                        : context.tr('正常形态', 'Normal'),
                                  ),
                                  selected: _previewPrism,
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  onSelected: (v) =>
                                      setState(() => _previewPrism = v),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _previewMood.defaultBubble,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: dsh.textTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: PetMood.values.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final m = PetMood.values[idx];
                        return ChoiceChip(
                          label: Text(m.label),
                          selected: _previewMood == m,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onSelected: (_) => setState(() => _previewMood = m),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SettingsSection(
          title: context.tr('应用外悬浮输入', 'Floating Ask Bar'),
          footer: Text(
            context.tr(
              '切出 AGY Go 到任意其他应用时，单击悬浮桌宠即可弹出输入框「问一句」并切换当前对话/新对话；长按打开快捷菜单；拖拽拎起松手后会自动柔和归位并恢复当前实时状态；待确认的手机操控也会以悬浮气泡弹出。',
              'Outside AGY Go, tap the floating pet to pop up a quick prompt bar for current or new chat; long-press for menu; drag to lift and release to float back. Pending phone-control approvals also appear as bubbles.',
            ),
          ),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.overlayBall,
              tint: 1,
              title: context.tr('应用外桌面悬浮球与悬浮输入', 'System floating ball & ask bar'),
              subtitle: pet.canDrawOverlays
                  ? context.tr(
                      '已获悬浮窗权限，单击悬浮球可在应用外直接输入提问',
                      'Overlay granted; tap ball outside app to ask',
                    )
                  : pet.canUseAccessibilityOverlay
                  ? context.tr(
                      '已通过无障碍悬浮就绪（免额外悬浮窗权限）',
                      'Ready via Accessibility overlay',
                    )
                  : context.tr(
                      '需要「显示在其他应用上层」权限或开启手机操控无障碍服务',
                      'Requires Display over other apps or Accessibility service',
                    ),
              value: pet.showSystemOverlay,
              onChanged: (v) async {
                final ok = await ref
                    .read(petSettingsProvider.notifier)
                    .setShowSystemOverlay(v);
                if (v && !ok && context.mounted) {
                  showBriefNotice(
                    context,
                    context.tr(
                      '请在系统设置中允许悬浮窗后返回开启',
                      'Allow overlay permission in Settings and try again',
                    ),
                  );
                }
              },
            ),
            SettingsSwitchTile(
              icon: AppIcons.openExternal,
              tint: 0,
              title: context.tr('仅在切出 AGY Go 后显示', 'Show only outside AGY Go'),
              subtitle: context.tr(
                '回到本应用时自动隐藏桌面球，切到其他应用时自动滑出',
                'Auto-hides inside AGY Go and shows in other apps',
              ),
              value: pet.onlyOutsideApp,
              onChanged: (v) =>
                  ref.read(petSettingsProvider.notifier).setOnlyOutsideApp(v),
            ),
            if (pet.hasAnyOverlayPermission)
              SettingsTile(
                icon: AppIcons.askAi,
                tint: 4,
                title: context.tr('立即弹出悬浮输入条体验', 'Try floating ask bar now'),
                subtitle: context.tr(
                  '在当前界面直接拉起悬浮「问一句」输入条',
                  'Open the floating quick-ask bar over this screen',
                ),
                onTap: () async {
                  if (!pet.showSystemOverlay) {
                    await ref
                        .read(petSettingsProvider.notifier)
                        .setOnlyOutsideApp(false);
                    await ref
                        .read(petSettingsProvider.notifier)
                        .setShowSystemOverlay(true);
                  } else if (pet.onlyOutsideApp) {
                    await ref
                        .read(petSettingsProvider.notifier)
                        .setOnlyOutsideApp(false);
                  }
                  final opened = await ref
                      .read(petSettingsProvider.notifier)
                      .openFloatingAskBar();
                  if (!opened && context.mounted) {
                    showBriefNotice(
                      context,
                      context.tr(
                        '请先授予悬浮窗或无障碍权限',
                        'Grant overlay or Accessibility permission first',
                      ),
                    );
                  }
                },
              ),
            if (!pet.hasAnyOverlayPermission)
              SettingsTile(
                icon: AppIcons.securityWarning,
                tint: 3,
                title: context.tr('打开应用信息（解除受限设置）', 'App info (allow restricted settings)'),
                subtitle: context.tr(
                  '若系统禁止开启悬浮窗，先在应用信息右上角 ⋮ 允许受限设置',
                  'If blocked, tap ⋮ in App info to allow restricted settings',
                ),
                onTap: () =>
                    ref.read(petSettingsProvider.notifier).openAppDetails(),
              ),
          ],
        ),
        SettingsSection(
          title: context.tr('应用内伙伴与形态', 'In-App Companion & Form'),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.pet,
              tint: 2,
              title: context.tr('在 App 内显示悬浮伙伴', 'Show companion in app'),
              subtitle: context.tr(
                '默认踩在输入框/状态栏最上沿，随键盘跟随，支持拎起缓落、连戳委屈与自动巡逻',
                'Perches above the composer, supports lift/drop, poke & stroll',
              ),
              value: pet.showInApp,
              onChanged: (v) =>
                  ref.read(petSettingsProvider.notifier).setShowInApp(v),
            ),
            SettingsSwitchTile(
              icon: AppIcons.color,
              tint: 5,
              title: context.tr('高思考自动切换炫彩形态', 'Auto Prism mode on high thinking'),
              subtitle: context.tr(
                '默认关闭；开启后仅在思考强度为高/极高时切换炫彩星光形态',
                'Switches to Prism form during High/Max thinking effort',
              ),
              value: pet.enablePrismMode,
              onChanged: (v) {
                ref.read(petSettingsProvider.notifier).setEnablePrismMode(v);
              },
            ),
            SettingsTile(
              icon: AppIcons.configure,
              tint: 0,
              title: context.tr('桌宠显示大小', 'Pet size'),
              subtitle: context.tr('同时应用于 App 内与桌面悬浮桌宠', 'Applies to in-app and overlay pet'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final preset in _sizePresets) ...[
                    ChoiceChip(
                      label: Text(context.tr(preset.$2, preset.$3)),
                      selected: pet.petSizeDp == preset.$1,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => ref
                          .read(petSettingsProvider.notifier)
                          .setPetSizeDp(preset.$1),
                    ),
                    if (preset != _sizePresets.last) const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
