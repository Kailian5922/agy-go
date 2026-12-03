import 'package:acp_client/acp_client.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/quota_state.dart';
import 'package:agy_go/ui/chat/chat_content_opener.dart';
import 'package:agy_go/ui/chat/tool_format.dart';
import 'package:agy_go/ui/common/liquid_controls.dart';
import 'package:agy_go/ui/common/segmented_pill.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Bug audit regressions — State & Parsing', () {
    test(
      'parseAgyUsageCliOutput tolerates non-string fields and numeric Unix sec/ms reset_time',
      () {
        const jsonPayload = '''
        {
          "status": 200,
          "error": 404,
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": 101,
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.82,
                      "reset_time": 1767225600
                    },
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.91,
                      "reset_time": 1767830400000
                    }
                  ]
                }
              ]
            }
          }
        }
        ''';

        final res = parseAgyUsageCliOutput(jsonPayload);
        expect(res.status, QuotaLoadStatus.loaded);
        expect(res.groups.length, 1);
        final g = res.groups.first;
        expect(g.fiveHourBucket?.id, '101');
        expect(
          g.fiveHourBucket?.resetTime,
          DateTime.fromMillisecondsSinceEpoch(1767225600 * 1000, isUtc: true),
        );
        expect(
          g.weeklyBucket?.resetTime,
          DateTime.fromMillisecondsSinceEpoch(1767830400000, isUtc: true),
        );
      },
    );

    test(
      'ChatController.isToolWithinWorkspace fails closed on empty paths, rejects traversal, and resolves relative paths',
      () {
        const emptyTc = AcpToolCall(
          toolCallId: 't-empty',
          title: 'edit',
          kind: AcpToolKind.edit,
        );
        expect(
          ChatController.isToolWithinWorkspace(emptyTc, '/repo/app', const []),
          isFalse,
        );

        const validRel = AcpToolCall(
          toolCallId: 't-rel-ok',
          title: 'edit',
          kind: AcpToolKind.edit,
          locations: [AcpToolLocation(path: 'lib/main.dart')],
        );
        expect(
          ChatController.isToolWithinWorkspace(validRel, '/repo/app', const []),
          isTrue,
        );
        expect(
          ChatController.isToolWithinWorkspace(validRel, null, const ['/repo/app']),
          isFalse,
        );

        const traversalRel = AcpToolCall(
          toolCallId: 't-rel-escape',
          title: 'edit',
          kind: AcpToolKind.edit,
          locations: [AcpToolLocation(path: '../secret.txt')],
        );
        expect(
          ChatController.isToolWithinWorkspace(
            traversalRel,
            '/repo/app',
            const [],
          ),
          isFalse,
        );

        const backslashTraversal = AcpToolCall(
          toolCallId: 't-bs-escape',
          title: 'edit',
          kind: AcpToolKind.edit,
          locations: [AcpToolLocation(path: r'sub\..\..\secret.txt')],
        );
        expect(
          ChatController.isToolWithinWorkspace(
            backslashTraversal,
            '/repo/app',
            const [],
          ),
          isFalse,
        );

        const absRootTarget = AcpToolCall(
          toolCallId: 't-root',
          title: 'edit',
          kind: AcpToolKind.edit,
          locations: [AcpToolLocation(path: '/etc/hosts')],
        );
        expect(
          ChatController.isToolWithinWorkspace(absRootTarget, '/', const []),
          isTrue,
        );
        expect(
          ChatController.isToolWithinWorkspace(
            absRootTarget,
            '/repo/app',
            const [],
          ),
          isFalse,
        );
      },
    );

    test(
      'parseChatTarget parses relative filename:line targets without misclassifying as unknown schemes',
      () {
        final readme = parseChatTarget(
          'README.md:42',
          workspaceCwd: '/repo/project',
        );
        expect(readme.kind, ChatLinkKind.localFile);
        expect(readme.resolvedPath, '/repo/project/README.md');
        expect(readme.line, 42);

        final pubspec = parseChatTarget(
          'pubspec.yaml:15-28',
          workspaceCwd: '/repo/project',
        );
        expect(pubspec.kind, ChatLinkKind.localFile);
        expect(pubspec.resolvedPath, '/repo/project/pubspec.yaml');
        expect(pubspec.line, 15);
        expect(pubspec.endLine, 28);

        expect(parseChatTarget('tel:12345').kind, ChatLinkKind.tel);
        expect(
          parseChatTarget('javascript:123').kind,
          ChatLinkKind.unsupported,
        );
        expect(
          parseChatTarget('javascript:alert(1)').kind,
          ChatLinkKind.unsupported,
        );
      },
    );

    test(
      'normalizeToolPath preserves relative ../lib and ../data inside baseCwd while still collapsing deep root escapes',
      () {
        expect(
          normalizeToolPath('../lib/main.dart', baseCwd: '/repo/app'),
          '/repo/lib/main.dart',
        );
        expect(
          normalizeToolPath('../data/config.json', baseCwd: '/repo/app/sub'),
          '/repo/app/data/config.json',
        );
        expect(
          normalizeToolPath(
            '../../../../../../storage/emulated/0/DCIM/a.jpg',
            baseCwd: '/data/user/0/app/files/home',
          ),
          '/storage/emulated/0/DCIM/a.jpg',
        );
      },
    );
  });

  group('Bug audit regressions — Liquid Glass controls', () {
    testWidgets(
      'LiquidToggle reconciles back when parent declines onChanged and releases under reduced motion',
      (tester) async {
        var calls = 0;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: buildLightTheme(
                accent: AppAccent.mist,
                glassStyle: GlassMaterialStyle.liquid,
              ),
              home: Scaffold(
                body: Center(
                  child: LiquidToggle(
                    value: false,
                    onChanged: (_) => calls++,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(LiquidToggle));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(calls, 1);

        final toggle = tester.widget<LiquidToggle>(find.byType(LiquidToggle));
        expect(toggle.value, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SegmentedPill reconciles back when parent declines onChanged under reduced motion',
      (tester) async {
        var tapped = 0;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: buildLightTheme(
                accent: AppAccent.mist,
                glassStyle: GlassMaterialStyle.liquid,
              ),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 280,
                    child: SegmentedPill<String>(
                      selected: 'a',
                      onChanged: (_) => tapped++,
                      segments: const [
                        PillSegment('a', 'Alpha'),
                        PillSegment('b', 'Beta'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Beta'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tapped, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
