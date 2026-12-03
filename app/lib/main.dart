import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/liquid_glass.dart';
import 'ui/theme/prism_aurora.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(LiquidGlassShader.precache());
  unawaited(PrismAuroraShader.precache());
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: const [SystemUiOverlay.bottom],
  );
  SystemChrome.setSystemUIOverlayStyle(
    dshSystemOverlay(PlatformDispatcher.instance.platformBrightness),
  );
  runApp(const ProviderScope(child: AgyGoApp()));
}
