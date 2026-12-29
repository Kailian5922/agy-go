import 'dart:async';

import 'package:agy_go/l10n/app_strings.dart';
import 'package:material_ui/material_ui.dart';

/// Existing widget tests assert Chinese copy; pin the simulated system locale
/// to zh-CN so `localeCode == 'system'` keeps resolving to Chinese in tests.
/// Tests that exercise English set `localeCode` to `'en'` explicitly.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AppStrings.debugPlatformLocale = const Locale('zh', 'CN');
  await testMain();
}
