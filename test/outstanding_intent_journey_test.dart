import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer, PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:why_did_i_unlock/bubble_widget.dart';
import 'package:why_did_i_unlock/intent_store.dart';
import 'package:why_did_i_unlock/main.dart';
import 'package:why_did_i_unlock/outstanding_intent_row.dart';
import 'package:why_did_i_unlock/problem_report.dart';

/// Whole-flow tests for the outstanding-intent prompt: the REAL
/// `backgroundMain` and the REAL `OverlayRoot`, talking over their real
/// same-process ports to a real SQLite file. Only the native overlay plugin
/// is faked. Covers docs/erd/outstanding-intent-prompt-2026-08-15.md §11d/e/f
/// minus what needs an actual Android window.
void main() {
  const overlayChannel = MethodChannel('x-slayer/overlay_channel');
  late Directory dir;
  late Database db;
  var backgroundStarted = false;

  /// Plugin calls since the last [clearCalls], e.g. ['close', 'show 800x600'].
  final calls = <String>[];
  var failShow = false;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = await Directory.systemTemp.createTemp('beacon_journey');
    await databaseFactory.setDatabasesPath(dir.path);
  });
  tearDownAll(() async {
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      await tester.pump();
    }
  }

  Future<List<Map<String, Object?>>> rows(WidgetTester tester, String table) async =>
      (await tester.runAsync(() => db.query(table, orderBy: 'id')))!;

  Future<void> start(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
    calls.clear();
    failShow = false;
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData({
      defaultPresetsSeedVersionKey: defaultPresetsSeedVersion,
      ...prefs,
    });
    await tester.runAsync(ProblemReportLog.clearForTest);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(overlayChannel, (call) async {
      switch (call.method) {
        case 'checkPermission':
          return true;
        case 'closeOverlay':
          calls.add('close');
          return true;
        case 'showOverlay':
          final args = call.arguments as Map;
          calls.add('show ${args['width']}x${args['height']}');
          if (failShow) throw PlatformException(code: 'boom');
          return null;
      }
      return null;
    });

    if (!backgroundStarted) {
      backgroundStarted = true;
      final onError = FlutterError.onError;
      final platformOnError = PlatformDispatcher.instance.onError;
      await tester.runAsync(() async {
        backgroundMain();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        db = await databaseFactory.openDatabase(
          join(dir.path, 'intents.db'),
          options: OpenDatabaseOptions(singleInstance: false),
        );
      });
      FlutterError.onError = onError;
      PlatformDispatcher.instance.onError = platformOnError;
    } else {
      // Background state is top-level, as in production; put it back to idle.
      IsolateNameServer.lookupPortByName('com.whydidiunlock.overlay_closed_port')!.send(true);
      await tester.runAsync(() async {
        await db.delete('intent_log');
        await db.delete('unlock_log');
      });
    }
    await tester.pumpWidget(const MaterialApp(home: OverlayRoot()));
    await settle(tester);
  }

  void send(WidgetTester tester, String method) {
    // Not awaited: the handler's reply only lands once settle() runs.
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'com.whydidiunlock/unlock',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, {'width': 800, 'height': 600})),
      (_) {},
    );
  }

  Future<void> native(WidgetTester tester, String method) async {
    send(tester, method);
    await settle(tester);
  }

  Future<void> unlock(WidgetTester tester) => native(tester, 'onUnlock');
  Future<void> lock(WidgetTester tester) => native(tester, 'onLock');

  /// Shifts everything recorded so far into the past.
  Future<void> age(WidgetTester tester, Duration by) async {
    await tester.runAsync(() async {
      final ms = by.inMilliseconds;
      await db.rawUpdate('UPDATE intent_log SET declared_at = declared_at - $ms, completed_at = completed_at - $ms');
      await db.rawUpdate('UPDATE unlock_log SET unlocked_at = unlocked_at - $ms');
    });
  }

  Future<void> declare(WidgetTester tester, String preset) async {
    await tester.tap(find.text(preset));
    await settle(tester);
    // Let the 2s auto-collapse run so the bubble is at rest.
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
  }

  /// Fresh prompt → declare → 5 min pass → unlock, i.e. the prompt is up.
  Future<void> reachPrompt(WidgetTester tester) async {
    await unlock(tester);
    await declare(tester, 'Order food');
    expect(find.byType(BubbleWidget), findsOneWidget);
    await age(tester, const Duration(minutes: 5));
    calls.clear();
    await unlock(tester);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(calls, ['close', 'show 800x600']);
    calls.clear();
  }

  Future<List<Object?>> statuses(WidgetTester tester) async =>
      (await rows(tester, 'intent_log')).map((r) => r['status']).toList();

  Future<Object?> lastSkip(WidgetTester tester) async => (await rows(tester, 'unlock_log')).last['skip_reason'];

  Finder pill() => find.descendant(of: find.byType(OutstandingIntentRow), matching: find.text('Order food'));
  Finder done() => find.descendant(of: find.byType(OutstandingIntentRow), matching: find.byIcon(Icons.check));

  testWidgets('continue brings the same bubble back and writes nothing', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    final before = await rows(tester, 'intent_log');
    // The matching preset is hidden below the row; the others stay.
    expect(find.text('Order food'), findsOneWidget);
    expect(find.text('Check mail'), findsOneWidget);

    await tester.tap(pill());
    await settle(tester);

    expect(tester.widget<BubbleWidget>(find.byType(BubbleWidget)).intentText, 'Order food');
    expect(calls.where((c) => c.startsWith('show')), hasLength(1));
    expect(await rows(tester, 'intent_log'), before);
    // Backoff: an immediate second unlock leaves the bubble alone.
    await unlock(tester);
    expect(find.byType(BubbleWidget), findsOneWidget);
    expect(await lastSkip(tester), 'continue_backoff');
    // ...and asks again once the interval has passed.
    await age(tester, const Duration(minutes: 3));
    await unlock(tester);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
  });

  testWidgets('tick marks it done, stays on capture, and a new intent can follow', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await tester.tap(done());
    await settle(tester);

    expect(await statuses(tester), ['done']);
    expect(find.byType(OutstandingIntentRow), findsNothing);
    expect(find.text('Order food'), findsOneWidget); // preset is back
    expect(calls, isEmpty); // window untouched

    await declare(tester, 'Check mail');
    expect(await statuses(tester), ['done', 'open']);
    expect(tester.widget<BubbleWidget>(find.byType(BubbleWidget)).intentText, 'Check mail');
  });

  testWidgets('declaring something else abandons the old intent', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await declare(tester, 'Check mail');
    expect(await statuses(tester), ['abandoned', 'open']);
    expect(tester.widget<BubbleWidget>(find.byType(BubbleWidget)).intentText, 'Check mail');
  });

  testWidgets('typing something else abandons the old intent too', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await tester.enterText(find.byType(TextField), 'Buy milk');
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(await statuses(tester), ['abandoned', 'open']);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
  });

  testWidgets('tapping empty space leaves the prompt and the intent alone', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(await statuses(tester), ['open']);
    expect(calls, isEmpty);
  });

  testWidgets('a double-tapped preset declares once', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await tester.tap(find.text('Check mail'));
    await tester.tap(find.text('Check mail'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(await statuses(tester), ['abandoned', 'open']);
  });

  testWidgets('Just Like That logs no-intent and keeps the old bubble', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    await tester.tap(find.text(noIntentLabel));
    await settle(tester);
    final log = await rows(tester, 'intent_log');
    expect(log.map((r) => '${r['kind']}/${r['status']}'), ['intent/open', 'no_intent/done']);
    expect(tester.widget<BubbleWidget>(find.byType(BubbleWidget)).intentText, 'Order food');
  });

  testWidgets('locking without answering restores the bubble, and the next unlock asks again', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    // Every unanswered lock, not just the first.
    for (var i = 0; i < 2; i++) {
      await lock(tester);
      expect(find.byType(BubbleWidget), findsOneWidget);
      expect(await statuses(tester), ['open']);
      await unlock(tester);
      expect(find.byType(OutstandingIntentRow), findsOneWidget);
      expect((await rows(tester, 'unlock_log')).last['prompt_shown'], 1);
    }
    // Answering starts the 2-minute quiet period.
    await tester.tap(pill());
    await settle(tester);
    await lock(tester);
    await unlock(tester);
    expect(find.byType(BubbleWidget), findsOneWidget);
    expect(await lastSkip(tester), 'continue_backoff');
  });

  testWidgets('unlocking before the lock has been handled still ends on the full-size prompt', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    send(tester, 'onLock');
    send(tester, 'onUnlock');
    await settle(tester);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(calls.last, 'show 800x600');
    expect(await statuses(tester), ['open']);
  });

  testWidgets('same for a plain prompt with no outstanding intent', (tester) async {
    await start(tester);
    await unlock(tester);
    calls.clear();
    send(tester, 'onLock');
    send(tester, 'onUnlock');
    await settle(tester);
    expect(calls, ['close', 'show 800x600']);
    expect((await rows(tester, 'unlock_log')).last['prompt_shown'], 1);
  });

  testWidgets('activity log says what was asked, when it was last asked and how it ended', (tester) async {
    const time = r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ';
    Future<void> expectLog(String pattern) async {
      final log = (await tester.runAsync(ProblemReportLog.snapshotForEmail))!;
      expect(log, matches(RegExp(pattern)));
      expect(log, isNot(contains('Order food'))); // never the intent itself
    }

    await start(tester);
    await reachPrompt(tester);
    await expectLog('unlock → asked about previous intent \\(set $time, not asked before\\)');
    await lock(tester);
    await expectLog('outstanding intent → unanswered, bubble restored');
    await unlock(tester);
    await expectLog('unlock → asked about previous intent \\(set $time, last asked $time, unanswered\\)');
    await tester.tap(pill());
    await settle(tester);
    await expectLog('outstanding intent → continued');
    await unlock(tester);
    await expectLog('unlock → skipped \\(continueBackoff, set $time, last asked $time\\)');
    await age(tester, const Duration(minutes: 3));
    await unlock(tester);
    await expectLog('unlock → asked about previous intent \\(set $time, last asked $time\\)');
  });

  testWidgets('a fresh intent is left alone', (tester) async {
    await start(tester);
    await unlock(tester);
    await declare(tester, 'Order food');
    await unlock(tester);
    expect(find.byType(BubbleWidget), findsOneWidget);
    expect(await lastSkip(tester), 'overlay_active');
  });

  for (final (name, prefs, reason) in [
    ('master toggle off', {'prompts_enabled': false}, 'prompts_disabled'),
    (
      'quiet hours',
      {'quiet_hours_enabled': true, 'quiet_hours_start_minutes': 0, 'quiet_hours_end_minutes': 1439},
      'quiet_hours'
    ),
  ]) {
    testWidgets('$name suppresses the prompt', (tester) async {
      await start(tester);
      await unlock(tester);
      await declare(tester, 'Order food');
      await age(tester, const Duration(minutes: 5));
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData(prefs);
      await unlock(tester);
      expect(find.byType(BubbleWidget), findsOneWidget);
      expect(await lastSkip(tester), reason);
    });
  }

  testWidgets('a failed reopen loses the bubble but never later prompts', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    failShow = true;
    await tester.tap(pill());
    await settle(tester);
    expect(find.byType(BubbleWidget), findsNothing);
    expect(await statuses(tester), ['open']);

    // Next prompt offers the still-open intent, and Continue rebuilds a bubble.
    failShow = false;
    await age(tester, const Duration(minutes: 5));
    await unlock(tester);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(
      await tester.runAsync(ProblemReportLog.snapshotForEmail),
      contains('prompt included previous intent (set '),
    );
    await tester.tap(pill());
    await settle(tester);
    expect(tester.widget<BubbleWidget>(find.byType(BubbleWidget)).intentText, 'Order food');
  });

  testWidgets('tick with background unreachable keeps the row on screen', (tester) async {
    await start(tester);
    await reachPrompt(tester);
    const name = 'com.whydidiunlock.intent_write_port';
    final SendPort port = IsolateNameServer.lookupPortByName(name)!;
    IsolateNameServer.removePortNameMapping(name);
    await tester.tap(done());
    await settle(tester);
    IsolateNameServer.registerPortWithName(port, name);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(await statuses(tester), ['open']);
  });
}
