import 'dart:convert';
import 'dart:io';

import 'package:acp_client/acp_client.dart';
import 'package:agy_go/state/phone_state.dart';
import 'package:agy_go/ui/chat/chat_content_opener.dart';
import 'package:agy_go/ui/chat/tool_call_card.dart';
import 'package:agy_go/ui/chat/tool_format.dart';
import 'package:agy_go/ui/phone/virtual_display_preview_page.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Valid 1x1 transparent PNG.
const _kSamplePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  group('parseChatTarget', () {
    test('classifies web, mailto, tel, and rejects unsafe schemes', () {
      final https = parseChatTarget('https://github.com/Kailian5922/agy-go');
      expect(https.kind, ChatLinkKind.webUrl);
      expect(https.uri.toString(), 'https://github.com/Kailian5922/agy-go');

      final bareWww = parseChatTarget('www.bilibili.com/video/BV1xx');
      expect(bareWww.kind, ChatLinkKind.webUrl);
      expect(bareWww.uri.toString(), 'https://www.bilibili.com/video/BV1xx');

      expect(parseChatTarget('mailto:hi@example.com').kind, ChatLinkKind.mailto);
      expect(parseChatTarget('tel:+8613800138000').kind, ChatLinkKind.tel);
      expect(
        parseChatTarget('javascript:alert(1)').kind,
        ChatLinkKind.unsupported,
      );
      expect(
        parseChatTarget('intent://evil#Intent;end').kind,
        ChatLinkKind.unsupported,
      );
    });

    test('parses file:// URIs, line fragments, relative paths, and image paths', () {
      final dartFile = parseChatTarget(
        'file:///repo/app/lib/main.dart#L42-L55',
      );
      expect(dartFile.kind, ChatLinkKind.localFile);
      expect(dartFile.resolvedPath, '/repo/app/lib/main.dart');
      expect(dartFile.line, 42);
      expect(dartFile.endLine, 55);
      expect(dartFile.displayName, 'main.dart');

      final relImage = parseChatTarget(
        'assets/preview.png',
        workspaceCwd: '/repo/project',
      );
      expect(relImage.kind, ChatLinkKind.imageFile);
      expect(relImage.resolvedPath, '/repo/project/assets/preview.png');

      final tildeFile = parseChatTarget(
        '~/notes.md:12',
        homePath: '/data/user/0/app/home',
      );
      expect(tildeFile.kind, ChatLinkKind.localFile);
      expect(tildeFile.resolvedPath, '/data/user/0/app/home/notes.md');
      expect(tildeFile.line, 12);

      final sdcardImg = parseChatTarget('/sdcard/Pictures/shot.jpg');
      expect(sdcardImg.kind, ChatLinkKind.imageFile);
      expect(sdcardImg.resolvedPath, '/storage/emulated/0/Pictures/shot.jpg');

      final dataUri = parseChatTarget('data:image/png;base64,$_kSamplePngBase64');
      expect(dataUri.kind, ChatLinkKind.imageDataUri);
      expect(decodeDataImageUri(dataUri.raw), isNotNull);
    });
  });

  group('extractToolDisplayId', () {
    test('detects virtual display IDs from input, output JSON, and title', () {
      expect(
        extractToolDisplayId(
          const AcpToolCall(
            toolCallId: 't1',
            title: 'phone_tap',
            rawInput: {'displayId': 3, 'x': 100, 'y': 200},
          ),
        ),
        3,
      );
      expect(
        extractToolDisplayId(
          const AcpToolCall(
            toolCallId: 't2',
            title: 'phone_create_display',
            content: [
              AcpBlockToolContent(
                AcpTextBlock('{"displayId": 5, "width": 1080, "height": 2400}'),
              ),
            ],
          ),
        ),
        5,
      );
      expect(
        extractToolDisplayId(
          const AcpToolCall(
            toolCallId: 't3',
            title: '截取屏幕图像 [虚拟屏 #4]',
          ),
        ),
        4,
      );
      // Main physical screen (display 0) should not produce a virtual display badge.
      expect(
        extractToolDisplayId(
          const AcpToolCall(
            toolCallId: 't4',
            title: 'phone_tap',
            rawInput: {'displayId': 0, 'x': 50, 'y': 50},
          ),
        ),
        isNull,
      );
    });
  });

  group('UserTranscriptItem attachments', () {
    test('appendUserPrompt and UserMessageChunkUpdate preserve attachments', () {
      const img = AcpImageBlock(
        data: _kSamplePngBase64,
        mimeType: 'image/png',
        uri: 'file:///tmp/photo.png',
      );
      const doc = AcpResourceLinkBlock(
        uri: 'file:///tmp/spec.md',
        name: 'spec.md',
      );
      final t1 = const ChatTranscript().appendUserPrompt(
        '帮我看看这两个文件',
        attachments: const [img, doc],
      );
      final user1 = t1.items.first as UserTranscriptItem;
      expect(user1.text, '帮我看看这两个文件');
      expect(user1.attachments, hasLength(2));

      var t2 = const ChatTranscript();
      t2 = t2.applyUpdate(const UserMessageChunkUpdate(img));
      t2 = t2.applyUpdate(const UserMessageChunkUpdate(AcpTextBlock('解释下')));
      final user2 = t2.items.single as UserTranscriptItem;
      expect(user2.attachments, hasLength(1));
      expect(user2.text, '解释下');
    });
  });

  group('ToolCallCard interactive links, images, and virtual display', () {
    testWidgets('shows clickable virtual display chip and opens preview callback', (
      tester,
    ) async {
      int? openedDisplayId;
      const virtualDisplay = PhoneVirtualDisplay(
        displayId: 2,
        name: 'agy-virtual-2',
        width: 1080,
        height: 2400,
        densityDpi: 420,
      );
      const tc = AcpToolCall(
        toolCallId: 'tc_vd_1',
        title: 'phone_screenshot',
        status: AcpToolStatus.completed,
        rawInput: {'displayId': 2},
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(accent: AppAccent.mist, glassBlur: false),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ToolCallCard(
                toolCall: tc,
                activeVirtualDisplays: const [virtualDisplay],
                onOpenVirtualDisplay: (id) => openedDisplayId = id,
              ),
            ),
          ),
        ),
      );

      expect(find.text('看屏 #2'), findsOneWidget);
      await tester.tap(find.text('看屏 #2'));
      await tester.pump();
      expect(openedDisplayId, 2);
    });

    testWidgets('tapping tool image opens ChatImageViewerPage and tapping file location/link calls onOpenTarget', (
      tester,
    ) async {
      final openedTargets = <(String, int?)>[];
      const tc = AcpToolCall(
        toolCallId: 'tc_media_open',
        title: 'Inspect screen & docs',
        status: AcpToolStatus.completed,
        locations: [AcpToolLocation(path: '/repo/lib/app.dart', line: 27)],
        content: [
          AcpBlockToolContent(
            AcpImageBlock(data: _kSamplePngBase64, mimeType: 'image/png'),
          ),
          AcpBlockToolContent(
            AcpResourceLinkBlock(
              uri: 'https://example.com/guide',
              name: 'guide',
              title: 'Official Guide',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(accent: AppAccent.mist, glassBlur: false),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ToolCallCard(
                toolCall: tc,
                workspaceCwd: '/repo',
                onOpenTarget: (target, {title, line}) =>
                    openedTargets.add((target, line)),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Inspect screen & docs'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('lib/app.dart:27'));
      await tester.pump();
      expect(openedTargets.last, ('/repo/lib/app.dart', 27));

      await tester.tap(find.text('Official Guide'));
      await tester.pump();
      expect(openedTargets.last, ('https://example.com/guide', null));

      await tester.tap(
        find
            .ancestor(
              of: find.byType(Image),
              matching: find.byType(GestureDetector),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ChatImageViewerPage), findsOneWidget);
    });
  });

  group('VirtualDisplayPreviewPage & ChatFileViewerPage', () {
    testWidgets('VirtualDisplayPreviewPage toggles immersive fullscreen takeover cleanly', (
      tester,
    ) async {
      const display = PhoneVirtualDisplay(
        displayId: 7,
        name: 'work-display',
        width: 1080,
        height: 2400,
        densityDpi: 420,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildLightTheme(accent: AppAccent.mist, glassBlur: false),
            home: const VirtualDisplayPreviewPage(display: display),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('虚拟屏 #7 · work-display'), findsOneWidget);
      await tester.tap(find.byTooltip('全屏沉浸接管'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Top title pill hides in immersive mode; floating exit button appears.
      expect(find.text('虚拟屏 #7 · work-display'), findsNothing);
      expect(find.byTooltip('退出全屏'), findsOneWidget);

      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('虚拟屏 #7 · work-display'), findsOneWidget);
    });

    testWidgets('openVirtualDisplayPreview opens single display directly', (
      tester,
    ) async {
      const displays = [
        PhoneVirtualDisplay(
          displayId: 4,
          name: 'agent-screen',
          width: 1080,
          height: 2400,
          densityDpi: 420,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildLightTheme(accent: AppAccent.mist, glassBlur: false),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => openVirtualDisplayPreview(ctx, displays),
                    child: const Text('打开虚拟屏'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开虚拟屏'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(VirtualDisplayPreviewPage), findsOneWidget);
      expect(find.text('虚拟屏 #4 · agent-screen'), findsOneWidget);
    });

    testWidgets('ChatFileViewerPage renders local text file with highlighted line', (
      tester,
    ) async {
      late Directory tmpDir;
      late File sample;
      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('agy_file_viewer_');
        sample = File('${tmpDir.path}/hello.dart');
        await sample.writeAsString('void main() {\n  print("hi");\n}\n');
      });
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildLightTheme(accent: AppAccent.mist, glassBlur: false),
            home: ChatFileViewerPage(
              filePath: sample.path,
              title: 'hello.dart',
              workspaceCwd: tmpDir.path,
              highlightLine: 2,
            ),
          ),
        ),
      );
      // Flush async dart:io hops (file.length -> file.readAsBytes).
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find.text('void main() {').evaluate().isNotEmpty) break;
      }

      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .toList();
      expect(find.text('hello.dart'), findsOneWidget);
      expect(find.text('hello.dart:2'), findsOneWidget);
      expect(
        find.text('void main() {'),
        findsOneWidget,
        reason: 'Rendered texts: $texts',
      );
      expect(find.text('  print("hi");'), findsOneWidget);
      expect(
        base64Decode(_kSamplePngBase64).isNotEmpty,
        isTrue,
      );
    });
  });
}
