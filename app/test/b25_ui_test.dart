import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/route_names.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/screens/browser_screen.dart';
import 'package:tahorbrowser/screens/downloads_screen.dart';
import 'package:tahorbrowser/widgets/browser/download_sheet.dart';

import 'support/test_app.dart';

void main() {
  DownloadItem done(String id, String path) => DownloadItem(
    id: id,
    url: 'https://f.example/$id.zip',
    fileName: '$id.zip',
    tier: DownloadTier.background,
    status: DownloadStatus.completed,
    createdAt: DateTime(2026, 12, 22),
    totalBytes: 2000,
    receivedBytes: 2000,
    savedPath: path,
  );

  Future<void> open(WidgetTester tester) async {
    final NavigatorState navigator = Navigator.of(
      tester.element(find.byType(BrowserScreen)),
    );
    unawaited(navigator.pushNamed<void>(RouteNames.downloads));
    await tester.pumpAndSettle();
  }

  appTest('says so when there is nothing', (WidgetTester tester) async {
    await TestApp.pump(tester);
    await open(tester);
    expect(find.byType(DownloadsScreen), findsOneWidget);
    expect(find.text('No downloads yet'), findsOneWidget);
  });

  appTest('a saved file can be opened and shared', (WidgetTester tester) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.downloads.put(
      done('a', '/storage/emulated/0/Download/a.zip'),
    );
    await open(tester);
    expect(find.text('a.zip'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('2.00 KB'), findsOneWidget);
    // The actions share one row.
    final double row = tester.getCenter(find.text('Open')).dy;
    expect(tester.getCenter(find.text('Share')).dy, row);
    expect(tester.getCenter(find.text('Delete')).dy, row);
    await tester.tap(find.text('Open'));
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(app.launcher.files.single.$1, '/storage/emulated/0/Download/a.zip');
    expect(app.share.sharedFiles.single.$1, endsWith('a.zip'));
  });

  appTest('deleting a shared file offers to keep it', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.downloads.put(
      done('a', '/storage/emulated/0/Download/a.zip'),
    );
    await open(tester);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete the file too'), findsOneWidget);
    await tester.tap(find.text('Remove from list only'));
    await tester.pumpAndSettle();
    expect(app.deps.downloads.value, isEmpty);
  });

  appTest('a running download shows its progress and Cancel', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.downloads.put(
      done('b', '/x').copyWith(
        status: DownloadStatus.running,
        savedPath: null,
        receivedBytes: 500,
        resumable: true,
      ),
    );
    await open(tester);
    expect(find.byType(DownloadBar), findsOneWidget);
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
  });

  appTest('an unknown size is not shown as nothing', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.downloads.put(
      done('c', '/x').copyWith(
        status: DownloadStatus.running,
        savedPath: null,
        totalBytes: null,
        receivedBytes: 0,
      ),
    );
    await open(tester);
    expect(find.text('Size unknown'), findsOneWidget);
  });

  appTest('the question answers yes only on Save', (WidgetTester tester) async {
    await TestApp.pump(tester);
    final BuildContext context = tester.element(find.byType(BrowserScreen));
    for (final (String button, bool expected) in <(String, bool)>[
      ('Save', true),
      ('Cancel', false),
    ]) {
      final Future<bool> answer = showDownloadConfirm(
        context: context,
        prompt: const DownloadPrompt(
          fileName: 'r.pdf',
          sizeBytes: 1500,
          host: 'f.example',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('r.pdf'), findsOneWidget);
      expect(find.text('1.50 KB · f.example'), findsOneWidget);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(await answer, expected);
    }
  });
}
