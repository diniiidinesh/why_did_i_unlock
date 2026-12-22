import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:why_did_i_unlock/intent_store.dart';

IntentEvent _event({
  String clientId = 'c1',
  IntentKind kind = IntentKind.intent,
  IntentSource? source = IntentSource.preset,
  String text = 'Check mail',
  DateTime? declaredAt,
  DateTime? completedAt,
  int? presetId,
}) {
  final declared = declaredAt ?? DateTime.utc(2026, 1, 1, 10, 0, 0);
  return IntentEvent(
    clientId: clientId,
    kind: kind,
    source: source,
    text: text,
    declaredAt: declared,
    completedAt: completedAt ?? declared,
    presetId: presetId,
  );
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late IntentStore store;

  setUp(() async {
    // Seed-version migration reads SharedPreferencesAsync on every open().
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    // ":memory:" — fresh in-memory DB per test, no shared state, no disk I/O.
    // ownConnection: true is required here, not optional — without it every
    // test in every file sharing this same literal path collides on
    // sqflite's singleInstance connection cache (see IntentStore.open's doc
    // comment); this is what made the manage_presets_screen_test.dart
    // "restoring defaults" test flaky under the full-suite run.
    store = await IntentStore.open(path: inMemoryDatabasePath, ownConnection: true);
  });

  tearDown(() async {
    await store.close();
  });

  test('1. insertEvent then recentEvents returns it', () async {
    await store.insertEvent(_event());
    final events = await store.recentEvents();
    expect(events, hasLength(1));
    expect(events.first.text, 'Check mail');
  });

  test('2. empty DB returns empty list', () async {
    final events = await store.recentEvents();
    expect(events, isEmpty);
  });

  test('3. SQL-injection literal is stored verbatim, table survives', () async {
    const malicious = "'); DROP TABLE intent_log;--";
    await store.insertEvent(_event(text: malicious));
    final events = await store.recentEvents();
    expect(events, hasLength(1));
    expect(events.first.text, malicious);
  });

  test('4. idempotent insert: same clientId twice yields one row', () async {
    await store.insertEvent(_event(clientId: 'dup'));
    await store.insertEvent(_event(clientId: 'dup', text: 'different text'));
    final events = await store.recentEvents();
    expect(events, hasLength(1));
    expect(events.first.text, 'Check mail'); // first write wins, second ignored
  });

  test('5a. fromMessage rejects empty text', () {
    final msg = _event().toMessage()..['text'] = '';
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5b. fromMessage rejects oversized text', () {
    final msg = _event().toMessage()..['text'] = 'x' * 501;
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5c. fromMessage rejects bad kind', () {
    final msg = _event().toMessage()..['kind'] = 'bogus';
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5d. fromMessage rejects non-null source when kind=no_intent', () {
    final msg = _event().toMessage()
      ..['kind'] = 'no_intent'
      ..['source'] = 'preset';
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5e. fromMessage rejects declaredAt > completedAt', () {
    final msg = _event().toMessage();
    msg['declaredAt'] = (msg['completedAt'] as int) + 1000;
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5f. fromMessage rejects a non-int presetId', () {
    final msg = _event().toMessage();
    msg['presetId'] = 'not-an-int';
    expect(() => IntentEvent.fromMessage(msg), throwsFormatException);
  });

  test('5g. toMessage omits presetId when null and round-trips it when set', () {
    expect(_event().toMessage().containsKey('presetId'), isFalse);
    final withPreset = _event(presetId: 7).toMessage();
    expect(withPreset['presetId'], 7);
    expect(IntentEvent.fromMessage(withPreset).presetId, 7);
  });

  test('6. no-intent row stores source=null, completedAt=declaredAt', () async {
    final declared = DateTime.utc(2026, 1, 1, 12, 0, 0);
    await store.insertEvent(_event(
      kind: IntentKind.noIntent,
      source: null,
      text: 'Just Like That',
      declaredAt: declared,
      completedAt: declared,
    ));
    final events = await store.recentEvents();
    expect(events, hasLength(1));
    expect(events.first.kind, IntentKind.noIntent);
    expect(events.first.source, isNull);
    expect(events.first.completedAt, events.first.declaredAt);
  });

  test('7. recentEvents(limit) returns newest-first, capped, mixed kinds', () async {
    await store.insertEvent(_event(
      clientId: 'a',
      completedAt: DateTime.utc(2026, 1, 1, 9, 0, 0),
    ));
    await store.insertEvent(_event(
      clientId: 'b',
      kind: IntentKind.noIntent,
      source: null,
      text: 'Just Like That',
      completedAt: DateTime.utc(2026, 1, 1, 11, 0, 0),
    ));
    await store.insertEvent(_event(
      clientId: 'c',
      completedAt: DateTime.utc(2026, 1, 1, 10, 0, 0),
    ));

    final limited = await store.recentEvents(limit: 2);
    expect(limited, hasLength(2));
    expect(limited[0].clientId, 'b'); // 11:00 — newest
    expect(limited[1].clientId, 'c'); // 10:00 — next
  });

  test('8. lastCompletedAt returns latest across kinds; null when empty', () async {
    expect(await store.lastCompletedAt(), isNull);

    await store.insertEvent(_event(
      clientId: 'a',
      completedAt: DateTime.utc(2026, 1, 1, 9, 0, 0),
    ));
    await store.insertEvent(_event(
      clientId: 'b',
      kind: IntentKind.noIntent,
      source: null,
      text: 'Just Like That',
      completedAt: DateTime.utc(2026, 1, 1, 15, 0, 0),
    ));

    final last = await store.lastCompletedAt();
    expect(last, DateTime.utc(2026, 1, 1, 15, 0, 0));
  });

  test('9. schema migration smoke: reopening the same file preserves data', () async {
    // Uses a real temp-file path (not :memory:) so a second open() call
    // reconnects to the same on-disk DB rather than a fresh empty one.
    final tempPath = '${Directory.systemTemp.path}/intent_store_migration_test.db';
    final file = File(tempPath);
    if (await file.exists()) await file.delete();

    var s = await IntentStore.open(path: tempPath);
    await s.insertEvent(_event(clientId: 'persisted'));
    await s.close();

    s = await IntentStore.open(path: tempPath); // same version — simulates reopen
    final events = await s.recentEvents();
    expect(events, hasLength(1));
    expect(events.first.clientId, 'persisted');
    await s.close();

    await file.delete();
  });

  // -------------------------------------------------------------------
  // Schema v2 — migration, unlock_log, open/done/abandoned lifecycle,
  // unlock_id resolution, presets. See docs/DATA_MODEL.md.
  // -------------------------------------------------------------------

  group('20. v1 -> v2 migration', () {
    test('a real v1-schema file upgrades cleanly and keeps existing rows', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_v1_to_v2_test.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      // Build a genuine v1 database by hand (version 1, old schema only) so
      // this exercises onUpgrade, not onCreate.
      final v1Db = await databaseFactoryFfi.openDatabase(
        tempPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE intent_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                source TEXT,
                text TEXT NOT NULL,
                declared_at INTEGER NOT NULL,
                completed_at INTEGER NOT NULL
              )
            ''');
            await db.execute('CREATE INDEX idx_completed_at ON intent_log(completed_at)');
          },
        ),
      );
      await v1Db.insert('intent_log', {
        'client_id': 'pre-existing',
        'kind': 'intent',
        'source': 'preset',
        'text': 'Check mail',
        'declared_at': 1000,
        'completed_at': 2000,
      });
      await v1Db.close();

      final store = await IntentStore.open(path: tempPath);

      // Existing row survived, and defaults to status='done'.
      final events = await store.recentEvents();
      expect(events, hasLength(1));
      expect(events.first.clientId, 'pre-existing');
      expect(events.first.status, IntentStatus.done);
      expect(events.first.unlockId, isNull);
      expect(events.first.presetId, isNull);

      // New tables exist and are usable.
      expect(await store.recentUnlocks(), isEmpty);
      final presets = await store.allPresets();
      expect(presets, hasLength(defaultPresetLabels.length));
      expect(presets.map((p) => p.label), containsAll(defaultPresetLabels));

      await store.close();
      await file.delete();
    });
  });

  group('21. unlock_log', () {
    test('insertUnlock + recentUnlocks round-trips prompt_shown=true', () async {
      final id = await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0),
        promptShown: true,
      );
      expect(id, greaterThan(0));
      final unlocks = await store.recentUnlocks();
      expect(unlocks, hasLength(1));
      expect(unlocks.first.promptShown, isTrue);
      expect(unlocks.first.skipReason, isNull);
    });

    test('insertUnlock + recentUnlocks round-trips a skip reason', () async {
      await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0),
        promptShown: false,
        skipReason: SkipReason.cooldown,
      );
      final unlocks = await store.recentUnlocks();
      expect(unlocks.first.promptShown, isFalse);
      expect(unlocks.first.skipReason, SkipReason.cooldown);
    });

    test('insertUnlock + recentUnlocks round-trips SkipReason.quietHours', () async {
      await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 2, 0, 0),
        promptShown: false,
        skipReason: SkipReason.quietHours,
      );
      final unlocks = await store.recentUnlocks();
      expect(unlocks.first.skipReason, SkipReason.quietHours);
    });

    test('insertUnlock + recentUnlocks round-trips SkipReason.snoozeEnded', () async {
      await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 3, 0, 0),
        promptShown: false,
        skipReason: SkipReason.snoozeEnded,
      );
      final unlocks = await store.recentUnlocks();
      expect(unlocks.first.skipReason, SkipReason.snoozeEnded);
    });

    test('recentUnlocks respects the limit argument', () async {
      for (var i = 0; i < 5; i++) {
        await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 9 + i), promptShown: true);
      }
      expect((await store.recentUnlocks(limit: 3)), hasLength(3));
    });

    test('recentUnlocks returns newest first', () async {
      await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0), promptShown: true);
      await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 11, 0, 0), promptShown: true);
      await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 10, 0, 0), promptShown: true);
      final unlocks = await store.recentUnlocks();
      expect(unlocks.map((u) => u.unlockedAt.hour), [11, 10, 9]);
    });
  });

  group('22. declare/dismiss lifecycle', () {
    test('insertOpenIntent writes status=open with completedAt=declaredAt placeholder', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'open1', declaredAt: declared, completedAt: declared));
      final events = await store.recentEvents();
      expect(events, hasLength(1));
      expect(events.first.status, IntentStatus.open);
      expect(events.first.completedAt, declared);
    });

    test('markIntentDone transitions open -> done and sets real completedAt', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final dismissed = DateTime.utc(2026, 1, 1, 10, 5, 0);
      await store.insertOpenIntent(_event(clientId: 'open2', declaredAt: declared, completedAt: declared));
      await store.markIntentDone(clientId: 'open2', completedAt: dismissed);
      final events = await store.recentEvents();
      expect(events.first.status, IntentStatus.done);
      expect(events.first.completedAt, dismissed);
    });

    test('markIntentDone is idempotent — a second call is a harmless no-op', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'open3', declaredAt: declared, completedAt: declared));
      await store.markIntentDone(clientId: 'open3', completedAt: DateTime.utc(2026, 1, 1, 10, 5, 0));
      // Second call with a later time must not resurrect/re-complete the row.
      await store.markIntentDone(clientId: 'open3', completedAt: DateTime.utc(2026, 1, 1, 10, 10, 0));
      final events = await store.recentEvents();
      expect(events, hasLength(1));
      expect(events.first.completedAt, DateTime.utc(2026, 1, 1, 10, 5, 0));
    });

    test('sweepOpenToLost moves only open rows, leaves done rows alone', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'stays-open', declaredAt: declared, completedAt: declared));
      await store.insertOpenIntent(_event(clientId: 'gets-done', declaredAt: declared, completedAt: declared));
      await store.markIntentDone(clientId: 'gets-done', completedAt: DateTime.utc(2026, 1, 1, 10, 5, 0));

      final swept = await store.sweepOpenToLost();
      expect(swept, 1);

      final events = await store.recentEvents();
      final byId = {for (final e in events) e.clientId: e.status};
      expect(byId['stays-open'], IntentStatus.lost);
      expect(byId['gets-done'], IntentStatus.done);
    });

    test('insertOpenIntent is idempotent — a duplicated relay yields one row', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final event = _event(clientId: 'dupe', declaredAt: declared, completedAt: declared);
      await store.insertOpenIntent(event);
      await store.insertOpenIntent(event);
      expect(await store.recentEvents(), hasLength(1));
    });

    test('markIntentDone on an unknown clientId is a silent no-op, not a throw', () async {
      await store.markIntentDone(clientId: 'never-existed', completedAt: DateTime.utc(2026, 1, 1, 11));
      expect(await store.recentEvents(), isEmpty);
    });

    test('markIntentDone does NOT resurrect an already-lost row', () async {
      // The real scenario: an intent is declared, the process dies, the next
      // engine start sweeps it to `lost` — and only THEN a late/retried
      // relay of the original dismissal arrives. That must not silently flip
      // a correctly-lost row back to `done` and fabricate a completion
      // time, which would corrupt the timing stats the status column exists
      // to protect.
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'late', declaredAt: declared, completedAt: declared));
      await store.sweepOpenToLost();
      await store.markIntentDone(clientId: 'late', completedAt: DateTime.utc(2026, 1, 1, 10, 5, 0));

      final events = await store.recentEvents();
      expect(events.first.status, IntentStatus.lost);
      expect(events.first.completedAt, declared); // untouched placeholder
    });

    test('sweepOpenToLost returns 0 and changes nothing when no rows are open', () async {
      await store.insertEvent(_event(clientId: 'already-done'));
      expect(await store.sweepOpenToLost(), 0);
      expect((await store.recentEvents()).first.status, IntentStatus.done);
    });

    test('insertEvent (no-intent path) writes status=done directly', () async {
      await store.insertEvent(_event(
        clientId: 'ni1',
        kind: IntentKind.noIntent,
        source: null,
        text: 'Just Like That',
      ));
      final events = await store.recentEvents();
      expect(events.first.status, IntentStatus.done);
    });
  });

  group('23. unlock_id resolution', () {
    test('a declared intent links to the most recent prompted unlock', () async {
      await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 8, 0, 0), promptShown: false, skipReason: SkipReason.cooldown);
      final promptedId = await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0), promptShown: true);

      await store.insertOpenIntent(_event(clientId: 'linked'));

      final events = await store.recentEvents();
      expect(events.first.unlockId, promptedId);
    });

    test('a LATER skipped unlock does not steal the link from the prompted one', () async {
      // The realistic sequence this protects: prompt shown at T1, user leaves
      // it open, unlocks again at T2 (skipped as overlay_active), THEN
      // answers at T3. The link must still resolve to T1's prompted row —
      // this is precisely the "two prompted unlocks are never adjacent"
      // argument that makes the stateless lookup safe (docs/DATA_MODEL.md §4).
      final promptedId = await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0),
        promptShown: true,
      );
      await store.insertUnlock(
        unlockedAt: DateTime.utc(2026, 1, 1, 9, 5, 0),
        promptShown: false,
        skipReason: SkipReason.overlayActive,
      );

      await store.insertOpenIntent(_event(clientId: 'after-skip'));

      expect((await store.recentEvents()).first.unlockId, promptedId);
    });

    test('with no prompted unlock in the table, unlockId is null (never throws)', () async {
      await store.insertOpenIntent(_event(clientId: 'orphan'));
      final events = await store.recentEvents();
      expect(events.first.unlockId, isNull);
    });

    test('no-intent (insertEvent) rows also resolve unlockId', () async {
      final promptedId = await store.insertUnlock(unlockedAt: DateTime.utc(2026, 1, 1, 9, 0, 0), promptShown: true);
      await store.insertEvent(_event(clientId: 'ni-link', kind: IntentKind.noIntent, source: null, text: 'Just Like That'));
      final events = await store.recentEvents();
      expect(events.first.unlockId, promptedId);
    });
  });

  group('24. lastCompletedAt includes open-row placeholders', () {
    test('an open intent counts as "just engaged" for cooldown purposes', () async {
      final declared = DateTime.utc(2026, 1, 1, 12, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'open-for-cooldown', declaredAt: declared, completedAt: declared));
      expect(await store.lastCompletedAt(), declared);
    });
  });

  group('25. presets', () {
    test('migration seeds exactly the verb defaults, in order, enabled', () async {
      final presets = await store.activePresets();
      expect(presets.map((p) => p.label), defaultPresetLabels);
      expect(presets.every((p) => p.enabled), isTrue);
    });

    test('createPreset appends at the end of sort order', () async {
      final id = await store.createPreset('Groceries');
      final presets = await store.activePresets();
      expect(presets.last.id, id);
      expect(presets.last.label, 'Groceries');
      expect(presets.last.sortOrder, defaultPresetLabels.length);
    });

    test('createPreset rejects an empty label', () async {
      expect(() => store.createPreset('   '), throwsA(isA<PresetLimitExceeded>()));
    });

    test('createPreset rejects a label over the stored max', () async {
      expect(() => store.createPreset('x' * 41), throwsA(isA<PresetLimitExceeded>()));
    });

    test('renaming a preset does not change past history text', () async {
      final presets = await store.activePresets();
      final mailId = presets.firstWhere((p) => p.label == 'Check mail').id;
      await store.insertOpenIntent(_event(clientId: 'hist1', text: 'Check mail', presetId: mailId));
      await store.markIntentDone(clientId: 'hist1', completedAt: DateTime.utc(2026, 1, 1, 10, 5, 0));

      await store.renamePreset(mailId, 'Bill Pay');

      final events = await store.recentEvents();
      expect(events.first.text, 'Check mail'); // snapshot, unchanged
      expect(events.first.presetId, mailId); // series preserved

      final renamed = await store.allPresets();
      expect(renamed.firstWhere((p) => p.id == mailId).label, 'Bill Pay');
    });

    test('soft-deleting a preset hides it from activePresets but keeps allPresets and history resolvable', () async {
      final presets = await store.activePresets();
      final messageId = presets.firstWhere((p) => p.label == 'Message someone').id;
      await store.insertOpenIntent(_event(clientId: 'hist2', text: 'Message someone', presetId: messageId));

      await store.deletePreset(messageId);

      final active = await store.activePresets();
      expect(active.map((p) => p.label), isNot(contains('Message someone')));

      final all = await store.allPresets();
      final deleted = all.firstWhere((p) => p.id == messageId);
      expect(deleted.isDeleted, isTrue);
      expect(deleted.enabled, isFalse);

      final events = await store.recentEvents();
      expect(events.first.presetId, messageId); // still resolvable
    });

    test('setPresetEnabled(false) then (true) round-trips', () async {
      final presets = await store.activePresets();
      final id = presets.first.id;
      await store.setPresetEnabled(id, false);
      expect((await store.activePresets()).map((p) => p.id), isNot(contains(id)));
      await store.setPresetEnabled(id, true);
      expect((await store.activePresets()).map((p) => p.id), contains(id));
    });

    test('enabling cannot exceed maxEnabledPresets', () async {
      // Seeded defaults + enough more to hit the max, all enabled by
      // createPreset's own check.
      final toFillCap = maxEnabledPresets - defaultPresetLabels.length;
      for (var i = 0; i < toFillCap; i++) {
        await store.createPreset('Extra $i');
      }
      expect((await store.activePresets()).length, maxEnabledPresets);

      // One more can be created disabled-by-necessity... but createPreset
      // itself refuses once at the enabled cap, since it enables by default.
      expect(() => store.createPreset('One too many'), throwsA(isA<PresetLimitExceeded>()));
    });

    test('reorderPresets rewrites sort_order contiguously', () async {
      final presets = await store.activePresets();
      final ids = presets.map((p) => p.id).toList().reversed.toList();
      await store.reorderPresets(ids);
      final reordered = await store.activePresets();
      expect(reordered.map((p) => p.id).toList(), ids);
      expect(reordered.map((p) => p.sortOrder).toList(), List.generate(ids.length, (i) => i));
    });

    test('restoreDefaultPresets re-seeds after everything was deleted', () async {
      final presets = await store.allPresets();
      for (final p in presets) {
        await store.deletePreset(p.id);
      }
      expect(await store.activePresets(), isEmpty);

      await store.restoreDefaultPresets();
      final restored = await store.activePresets();
      expect(restored.map((p) => p.label), defaultPresetLabels);
    });

    test('restoreDefaultPresets soft-deletes, keeping old preset_id references resolvable', () async {
      // Regression: an earlier implementation hard-deleted every row here,
      // which orphaned every intent_log.preset_id pointing at them — silently
      // breaking the historical series that column exists to preserve.
      final mailId = (await store.activePresets()).firstWhere((p) => p.label == 'Check mail').id;
      await store.insertOpenIntent(_event(clientId: 'pre-restore', text: 'Check mail', presetId: mailId));

      await store.restoreDefaultPresets();

      // The old row still exists (soft-deleted), so the history link resolves.
      final all = await store.allPresets();
      final oldRow = all.firstWhere((p) => p.id == mailId);
      expect(oldRow.isDeleted, isTrue);
      expect((await store.recentEvents()).first.presetId, mailId);
    });

    test('seed v2 migrates untouched legacy defaults to verb labels', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_seed_v2_migrate.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      var s = await IntentStore.open(path: tempPath);
      for (final p in await s.allPresets()) {
        await s.deletePreset(p.id);
      }
      for (final label in legacyDefaultPresetLabels) {
        await s.createPreset(label);
      }
      expect(
        (await s.activePresets()).map((p) => p.label).toSet(),
        legacyDefaultPresetLabels.toSet(),
      );
      await s.close();

      // Fresh prefs at seed v1 — next open should rewrite untouched legacy set.
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      s = await IntentStore.open(path: tempPath);
      expect((await s.activePresets()).map((p) => p.label), defaultPresetLabels);
      await s.close();
      await file.delete();
    });

    test('seed v3 migrates untouched verb-v2 defaults (Watch reels → Pay someone)', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_seed_v3_migrate.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      var s = await IntentStore.open(path: tempPath);
      for (final p in await s.allPresets()) {
        await s.deletePreset(p.id);
      }
      for (final label in verbPresetLabelsV2) {
        await s.createPreset(label);
      }
      expect(
        (await s.activePresets()).map((p) => p.label).toSet(),
        verbPresetLabelsV2.toSet(),
      );
      await s.close();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      s = await IntentStore.open(path: tempPath);
      expect((await s.activePresets()).map((p) => p.label), defaultPresetLabels);
      await s.close();
      await file.delete();
    });

    test('seed v4 migrates untouched verb-v3 defaults (adds Call someone)', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_seed_v4_migrate.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      var s = await IntentStore.open(path: tempPath);
      for (final p in await s.allPresets()) {
        await s.deletePreset(p.id);
      }
      for (final label in verbPresetLabelsV3) {
        await s.createPreset(label);
      }
      expect(
        (await s.activePresets()).map((p) => p.label).toSet(),
        verbPresetLabelsV3.toSet(),
      );
      await s.close();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      s = await IntentStore.open(path: tempPath);
      expect((await s.activePresets()).map((p) => p.label), defaultPresetLabels);
      expect((await s.activePresets()).map((p) => p.label), contains('Call someone'));
      await s.close();
      await file.delete();
    });

    test('seed v2 leaves a customized list alone', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_seed_v2_custom.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      var s = await IntentStore.open(path: tempPath);
      await s.renamePreset((await s.activePresets()).first.id, 'My mail');
      await s.close();

      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      s = await IntentStore.open(path: tempPath);
      final labels = (await s.activePresets()).map((p) => p.label).toList();
      expect(labels.first, 'My mail');
      expect(labels, isNot(equals(defaultPresetLabels)));
      await s.close();
      await file.delete();
    });

    test('the stored-preset cap ignores soft-deleted rows', () async {
      // Regression: counting soft-deleted rows toward maxStoredPresets meant a
      // user who repeatedly created and deleted presets would permanently
      // exhaust the cap, since soft-delete never removes the row.
      for (var i = 0; i < 10; i++) {
        final id = await store.createPreset('Temp $i');
        await store.deletePreset(id);
      }
      // Seeded defaults + 10 created-then-deleted rows, but only the defaults active.
      expect((await store.allPresets()).length, defaultPresetLabels.length + 10);
      // Must still be able to create — this threw before the fix.
      await store.createPreset('Still allowed');
      expect((await store.activePresets()).map((p) => p.label), contains('Still allowed'));
    });

    test('zero enabled presets is a valid, non-throwing state', () async {
      final presets = await store.allPresets();
      for (final p in presets) {
        await store.setPresetEnabled(p.id, false);
      }
      expect(await store.activePresets(), isEmpty);
      // Capture-screen-side layout validity is covered in widget tests, not here.
    });
  });

  group('26. IntentDismissal message validation', () {
    test('round-trips through toMessage/fromMessage', () {
      final dismissal = IntentDismissal(clientId: 'c1', completedAt: DateTime.utc(2026, 1, 1, 10, 5));
      final rebuilt = IntentDismissal.fromMessage(dismissal.toMessage());
      expect(rebuilt.clientId, dismissal.clientId);
      expect(rebuilt.completedAt, dismissal.completedAt);
    });

    test('rejects missing clientId', () {
      final msg = IntentDismissal(clientId: 'c1', completedAt: DateTime.utc(2026, 1, 1)).toMessage();
      msg.remove('clientId');
      expect(() => IntentDismissal.fromMessage(msg), throwsFormatException);
    });

    test('rejects empty clientId', () {
      final msg = IntentDismissal(clientId: '', completedAt: DateTime.utc(2026, 1, 1)).toMessage();
      expect(() => IntentDismissal.fromMessage(msg), throwsFormatException);
    });

    test('rejects a non-int completedAt', () {
      final msg = IntentDismissal(clientId: 'c1', completedAt: DateTime.utc(2026, 1, 1)).toMessage();
      msg['completedAt'] = 'not-a-timestamp';
      expect(() => IntentDismissal.fromMessage(msg), throwsFormatException);
    });

    test('rejects a missing completedAt', () {
      final msg = IntentDismissal(clientId: 'c1', completedAt: DateTime.utc(2026, 1, 1)).toMessage();
      msg.remove('completedAt');
      expect(() => IntentDismissal.fromMessage(msg), throwsFormatException);
    });
  });

  group('27. declare-then-dismiss via the two-message shape (end-to-end at the store level)', () {
    test('a declare message followed by a dismiss message produces one done row', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final dismissed = DateTime.utc(2026, 1, 1, 10, 3, 0);

      // Mirrors what backgroundMain's listener does for 'declare' then
      // 'dismiss' messages — not testing main.dart directly (it's
      // unreachable from tests, see docs/TEST_PLAN.md), but confirming the
      // store-level contract those two calls rely on.
      await store.insertOpenIntent(_event(clientId: 'e2e', declaredAt: declared, completedAt: declared));
      final dismissal = IntentDismissal(clientId: 'e2e', completedAt: dismissed);
      await store.markIntentDone(clientId: dismissal.clientId, completedAt: dismissal.completedAt);

      final events = await store.recentEvents();
      expect(events, hasLength(1));
      expect(events.first.status, IntentStatus.done);
      expect(events.first.completedAt, dismissed);
      expect(events.first.declaredAt, declared);
    });

    test('a declare message with no matching dismiss survives a sweep as lost', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'e2e-crash', declaredAt: declared, completedAt: declared));

      // Simulates the process dying before dismissal (reboot, OEM kill) and
      // a fresh engine starting — backgroundMain calls this once at startup.
      final swept = await store.sweepOpenToLost();

      expect(swept, 1);
      final events = await store.recentEvents();
      expect(events.first.status, IntentStatus.lost);
      // The intent is NOT lost — this is the whole point of writing at
      // declaration time instead of only at dismissal (docs/DATA_MODEL.md §4).
      expect(events.first.text, 'Check mail');
    });
  });

  group('28. Insight queries (T14)', () {
    // Real DateTime.now() (not a fixed historical date) throughout this
    // group — 7d/30d windowing is pure relative subtraction (timezone-safe),
    // but `today` is local-calendar-day, which would be flaky against a
    // fixed UTC instant on a machine in a different timezone. Using the
    // actual "now" and only relative offsets from it keeps every assertion
    // valid regardless of where the test runs.
    test('unlockCount / promptShownCount respect the window boundary', () async {
      final now = DateTime.now();
      await store.insertUnlock(unlockedAt: now.subtract(const Duration(days: 40)), promptShown: true); // outside 30d
      await store.insertUnlock(unlockedAt: now.subtract(const Duration(days: 3)), promptShown: true); // inside 7d/30d
      await store.insertUnlock(
        unlockedAt: now.subtract(const Duration(days: 3)),
        promptShown: false,
        skipReason: SkipReason.cooldown,
      );
      await store.insertUnlock(unlockedAt: now, promptShown: true); // inside today too

      expect(await store.unlockCount(window: InsightWindow.last30Days, now: now), 3);
      expect(await store.unlockCount(window: InsightWindow.last7Days, now: now), 3);
      expect(await store.promptShownCount(window: InsightWindow.last7Days, now: now), 2);
      expect(await store.unlockCount(window: InsightWindow.today, now: now), 1);
    });

    test('outcomeBreakdown groups into intentDone / intentAbandoned / intentLost / noIntent', () async {
      final now = DateTime.now();
      await store.insertOpenIntent(_event(clientId: 'done1', declaredAt: now, completedAt: now));
      await store.markIntentDone(clientId: 'done1', completedAt: now);
      await store.insertOpenIntent(_event(clientId: 'lost1', declaredAt: now, completedAt: now));
      await store.sweepOpenToLost();
      // A user-abandoned intent gets its own slice, separate from a lost one
      // — see OutcomeCategory's doc on why they're never pooled.
      await store.insertOpenIntent(_event(clientId: 'aband1', declaredAt: now, completedAt: now));
      await store.markIntentAbandoned(clientId: 'aband1', completedAt: now);
      await store.insertEvent(_event(
        clientId: 'ni1',
        kind: IntentKind.noIntent,
        source: null,
        text: 'Just Like That',
        declaredAt: now,
        completedAt: now,
      ));

      final breakdown = await store.outcomeBreakdown(window: InsightWindow.today, now: now);
      final byCategory = {for (final b in breakdown) b.category: b.count};
      expect(byCategory[OutcomeCategory.intentDone], 1);
      expect(byCategory[OutcomeCategory.intentAbandoned], 1);
      expect(byCategory[OutcomeCategory.intentLost], 1);
      expect(byCategory[OutcomeCategory.noIntent], 1);
    });

    test('outcomeBreakdown excludes events declared outside the window', () async {
      final now = DateTime.now();
      final old = now.subtract(const Duration(days: 40));
      await store.insertEvent(_event(clientId: 'old', declaredAt: old, completedAt: old));
      expect(await store.outcomeBreakdown(window: InsightWindow.last30Days, now: now), isEmpty);
    });

    test('completionDurationStats is null with no done rows in window', () async {
      expect(await store.completionDurationStats(window: InsightWindow.last7Days), isNull);
    });

    test('completionDurationStats computes median/mean over done rows only, ignoring abandoned', () async {
      final now = DateTime.now();
      Future<void> declareDone(String id, int seconds) async {
        await store.insertOpenIntent(_event(clientId: id, declaredAt: now, completedAt: now));
        await store.markIntentDone(clientId: id, completedAt: now.add(Duration(seconds: seconds)));
      }

      // Durations 10s/20s/90s: mean = 40s, but median (offset n~/2 = 1 on the
      // ascending-ordered list) is the middle value, 20s — asymmetric on
      // purpose so this test can't pass with mean and median swapped.
      await declareDone('d10', 10);
      await declareDone('d20', 20);
      await declareDone('d90', 90);
      // An abandoned row must not pollute either stat.
      await store.insertOpenIntent(_event(clientId: 'aband2', declaredAt: now, completedAt: now));
      await store.sweepOpenToLost();

      final stats = await store.completionDurationStats(window: InsightWindow.today, now: now);
      expect(stats, isNotNull);
      expect(stats!.sampleCount, 3);
      expect(stats.medianSeconds, 20);
      expect(stats.meanSeconds, 40);
    });

    test('completionDurationStats ignores no_intent (Just Like That) zero-duration rows', () async {
      final now = DateTime.now();
      await store.insertOpenIntent(_event(clientId: 'real', declaredAt: now, completedAt: now));
      await store.markIntentDone(clientId: 'real', completedAt: now.add(const Duration(seconds: 60)));

      // Same window, status=done, but kind=no_intent with completed_at==declared_at
      // (the real write shape). Pre-fix this dragged median/mean toward zero.
      await store.insertEvent(_event(
        clientId: 'jlt',
        kind: IntentKind.noIntent,
        source: null,
        text: 'Just Like That',
        declaredAt: now,
        completedAt: now,
      ));

      final stats = await store.completionDurationStats(window: InsightWindow.today, now: now);
      expect(stats, isNotNull);
      expect(stats!.sampleCount, 1);
      expect(stats.medianSeconds, 60);
      expect(stats.meanSeconds, 60);
    });
  });

  group('T17 exportRows', () {
    test('emits every unlock, then orphan intents with blank unlock columns', () async {
      final t1 = DateTime.utc(2026, 7, 24, 9, 0, 0);
      final t2 = DateTime.utc(2026, 7, 24, 10, 0, 0);
      final orphanAt = DateTime.utc(2026, 7, 24, 11, 0, 0);

      // Orphan first: _resolveUnlockId returns null when no prompt_shown=1 row
      // exists yet — the only public way to get unlock_id IS NULL without a
      // raw SQL helper.
      await store.insertEvent(_event(
        clientId: 'orphan',
        kind: IntentKind.noIntent,
        source: null,
        text: 'Just Like That',
        declaredAt: orphanAt,
        completedAt: orphanAt,
      ));

      await store.insertUnlock(unlockedAt: t1, promptShown: false, skipReason: SkipReason.cooldown);
      await store.insertUnlock(unlockedAt: t2, promptShown: true);
      await store.insertOpenIntent(_event(clientId: 'linked', declaredAt: t2, completedAt: t2, presetId: 1));
      await store.markIntentDone(clientId: 'linked', completedAt: t2.add(const Duration(seconds: 30)));

      final rows = await store.exportRows();
      expect(rows, hasLength(3));

      expect(rows[0].unlockedAt, t1);
      expect(rows[0].promptShown, isFalse);
      expect(rows[0].skipReason, 'cooldown');
      expect(rows[0].intentText, isNull);

      expect(rows[1].unlockedAt, t2);
      expect(rows[1].promptShown, isTrue);
      expect(rows[1].intentText, 'Check mail');
      expect(rows[1].intentKind, 'intent');
      expect(rows[1].presetLabel, 'Check mail'); // seeded default id 1
      expect(rows[1].durationSeconds, 30);
      expect(rows[1].status, 'done');

      expect(rows[2].unlockedAt, isNull);
      expect(rows[2].promptShown, isNull);
      expect(rows[2].intentText, 'Just Like That');
      expect(rows[2].intentKind, 'no_intent');
      expect(rows[2].durationSeconds, 0);
    });
  });

  group('T18 Your data helpers', () {
    test('userDataCounts and oldestRecordAt over unlocks + intents', () async {
      final older = DateTime.utc(2026, 1, 1);
      final newer = DateTime.utc(2026, 6, 1);
      await store.insertUnlock(unlockedAt: newer, promptShown: true);
      await store.insertEvent(_event(clientId: 'e1', declaredAt: older, completedAt: older));

      final counts = await store.userDataCounts();
      expect(counts.unlockCount, 1);
      expect(counts.intentCount, 1);
      expect(counts.totalEvents, 2);
      expect(await store.oldestRecordAt(), older);
    });

    test('deleteAllUserData clears logs but keeps presets', () async {
      await store.insertUnlock(unlockedAt: DateTime.utc(2026, 7, 1), promptShown: true);
      await store.insertEvent(_event(clientId: 'gone'));
      final presetsBefore = await store.activePresets();
      expect(presetsBefore, isNotEmpty);

      await store.deleteAllUserData();

      final counts = await store.userDataCounts();
      expect(counts.unlockCount, 0);
      expect(counts.intentCount, 0);
      expect(await store.oldestRecordAt(), isNull);
      expect(await store.activePresets(), hasLength(presetsBefore.length));
    });

    test('pruneOlderThan removes only rows before the cutoff', () async {
      final old = DateTime.utc(2025, 1, 1);
      final keep = DateTime.utc(2026, 7, 1);
      await store.insertUnlock(unlockedAt: old, promptShown: true);
      await store.insertUnlock(unlockedAt: keep, promptShown: true);
      await store.insertEvent(_event(clientId: 'old', declaredAt: old, completedAt: old));
      await store.insertEvent(_event(clientId: 'new', declaredAt: keep, completedAt: keep));

      final deleted = await store.pruneOlderThan(DateTime.utc(2026, 1, 1));
      expect(deleted, 2);

      final counts = await store.userDataCounts();
      expect(counts.unlockCount, 1);
      expect(counts.intentCount, 1);
      expect(await store.oldestRecordAt(), keep);
    });
  });

  // -------------------------------------------------------------------
  // Schema v3 — `abandoned` → `lost` rename, user-abandon write path,
  // openIntents(). See docs/erd/outstanding-intent-prompt-2026-08-15.md
  // §4b/§4c and docs/DATA_MODEL.md §12.
  // -------------------------------------------------------------------

  group('40. v2 -> v3 migration', () {
    test('a real v2 file upgrades: every old abandoned row becomes lost, nothing else moves', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_v2_to_v3_test.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      // Build a genuine v2 database by hand — the exact intent_log shape the
      // v1 + v1->v2 migrations produce — so this exercises onUpgrade, not
      // onCreate. (Only intent_log + unlock_log + intent_preset need to
      // exist; the store's open() touches all three.)
      final v2Db = await databaseFactoryFfi.openDatabase(
        tempPath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE intent_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                client_id TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                source TEXT,
                text TEXT NOT NULL,
                declared_at INTEGER NOT NULL,
                completed_at INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'done',
                unlock_id INTEGER,
                preset_id INTEGER
              )
            ''');
            await db.execute('''
              CREATE TABLE unlock_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                unlocked_at INTEGER NOT NULL,
                prompt_shown INTEGER NOT NULL,
                skip_reason TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE intent_preset (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                label TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                deleted_at INTEGER,
                tier TEXT NOT NULL DEFAULT 'standard',
                allowed_packages TEXT,
                created_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      Map<String, Object?> row(String id, String status, {String kind = 'intent'}) => {
            'client_id': id,
            'kind': kind,
            'source': kind == 'intent' ? 'preset' : null,
            'text': 'x',
            'declared_at': 1000,
            'completed_at': 1000,
            'status': status,
          };
      await v2Db.insert('intent_log', row('old-sweep-1', 'abandoned'));
      await v2Db.insert('intent_log', row('old-sweep-2', 'abandoned'));
      await v2Db.insert('intent_log', row('was-done', 'done'));
      await v2Db.insert('intent_log', row('still-open', 'open'));
      await v2Db.insert('intent_log', row('ni', 'done', kind: 'no_intent'));
      await v2Db.close();

      final store = await IntentStore.open(path: tempPath, ownConnection: true);

      final byId = {for (final e in await store.recentEvents()) e.clientId: e.status};
      expect(byId['old-sweep-1'], IntentStatus.lost);
      expect(byId['old-sweep-2'], IntentStatus.lost);
      expect(byId['was-done'], IntentStatus.done);
      expect(byId['still-open'], IntentStatus.open);
      expect(byId['ni'], IntentStatus.done);
      // The silent-failure guard (ERD §4c.1): no row may be left carrying the
      // pre-v3 meaning of `abandoned`.
      expect(byId.values.where((s) => s == IntentStatus.abandoned), isEmpty);

      // B2/B6: post-migration, `abandoned` carries its NEW meaning and must
      // survive a reopen — the rewrite is version-guarded, so it can never
      // re-run and relabel a genuine user move-on as `lost`.
      await store.markIntentAbandoned(clientId: 'still-open', completedAt: DateTime.utc(2026, 1, 1, 11));
      await store.close();
      final reopened = await IntentStore.open(path: tempPath, ownConnection: true);
      final afterReopen = {for (final e in await reopened.recentEvents()) e.clientId: e.status};
      expect(afterReopen['still-open'], IntentStatus.abandoned);
      expect(afterReopen['old-sweep-1'], IntentStatus.lost);
      await reopened.close();

      // The status index exists for openIntents()'s unlock-path query.
      final raw = await databaseFactoryFfi.openDatabase(tempPath);
      final indexes = await raw.rawQuery("SELECT name FROM sqlite_master WHERE type='index' AND name='idx_status'");
      expect(indexes, hasLength(1));
      expect(await raw.getVersion(), 3);
      await raw.close();
      await file.delete();
    });

    test('a fresh install lands directly on v3 with idx_status', () async {
      final tempPath = '${Directory.systemTemp.path}/intent_store_fresh_v3_test.db';
      final file = File(tempPath);
      if (await file.exists()) await file.delete();

      final fresh = await IntentStore.open(path: tempPath, ownConnection: true);
      await fresh.close();

      final raw = await databaseFactoryFfi.openDatabase(tempPath);
      expect(await raw.getVersion(), 3);
      final indexes = await raw.rawQuery("SELECT name FROM sqlite_master WHERE type='index' AND name='idx_status'");
      expect(indexes, hasLength(1));
      await raw.close();
      await file.delete();
    });
  });

  group('41. markIntentAbandoned (user moved on)', () {
    test('moves an open row to abandoned and records when they moved on', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final movedOn = DateTime.utc(2026, 1, 1, 10, 12, 0);
      await store.insertOpenIntent(_event(clientId: 'replaced', declaredAt: declared));
      await store.markIntentAbandoned(clientId: 'replaced', completedAt: movedOn);

      final event = (await store.recentEvents()).single;
      expect(event.status, IntentStatus.abandoned);
      expect(event.completedAt, movedOn);
      expect(event.declaredAt, declared);
    });

    test('never overwrites a done row (double-tap / late relay)', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final done = DateTime.utc(2026, 1, 1, 10, 5, 0);
      await store.insertOpenIntent(_event(clientId: 'finished', declaredAt: declared));
      await store.markIntentDone(clientId: 'finished', completedAt: done);
      await store.markIntentAbandoned(clientId: 'finished', completedAt: DateTime.utc(2026, 1, 1, 10, 9, 0));

      final event = (await store.recentEvents()).single;
      expect(event.status, IntentStatus.done);
      expect(event.completedAt, done);
    });

    test('never overwrites a lost row', () async {
      final declared = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'swept', declaredAt: declared));
      await store.sweepOpenToLost();
      await store.markIntentAbandoned(clientId: 'swept', completedAt: DateTime.utc(2026, 1, 1, 10, 9, 0));

      final event = (await store.recentEvents()).single;
      expect(event.status, IntentStatus.lost);
      expect(event.completedAt, declared);
    });

    test('is excluded from completion-duration stats like lost rows', () async {
      final now = DateTime.now();
      await store.insertOpenIntent(_event(clientId: 'gave-up', declaredAt: now.subtract(const Duration(hours: 1))));
      await store.markIntentAbandoned(clientId: 'gave-up', completedAt: now);
      expect(await store.completionDurationStats(window: InsightWindow.today, now: now), isNull);
    });
  });

  group('43. lastAskedAt (re-ask backoff input)', () {
    final declared = DateTime.utc(2026, 1, 1, 10);
    Future<void> prompted(DateTime at) => store.insertUnlock(unlockedAt: at, promptShown: true);
    DateTime at(int minutes) => declared.add(Duration(minutes: minutes));

    test('null when never asked, ignoring the prompt it was declared on', () async {
      expect(await store.lastAskedAt(declaredAt: declared, now: at(5)), isNull);
      await prompted(at(-1));
      expect(await store.lastAskedAt(declaredAt: declared, now: at(5)), isNull);
    });

    test('latest prompted unlock since declaration; skips do not count', () async {
      await prompted(at(3));
      await prompted(at(6));
      await store.insertUnlock(unlockedAt: at(7), promptShown: false, skipReason: SkipReason.continueBackoff);
      expect(await store.lastAskedAt(declaredAt: declared, now: at(8)), at(6));
      expect((await store.recentUnlocks()).first.skipReason, SkipReason.continueBackoff);
    });

    test('clock moved backwards: future rows ignored, later asks still counted', () async {
      await prompted(at(3));
      await prompted(at(-60));
      expect(await store.lastAskedAt(declaredAt: declared, now: at(-59)), at(-60));
    });
  });

  group('42. openIntents', () {
    test('empty DB returns no open intents', () async {
      expect(await store.openIntents(), isEmpty);
    });

    test('returns only kind=intent rows that are still open', () async {
      final t = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await store.insertOpenIntent(_event(clientId: 'live', declaredAt: t, text: 'Order food', presetId: 5));
      await store.insertOpenIntent(_event(clientId: 'done', declaredAt: t));
      await store.markIntentDone(clientId: 'done', completedAt: t);
      await store.insertOpenIntent(_event(clientId: 'gave-up', declaredAt: t));
      await store.markIntentAbandoned(clientId: 'gave-up', completedAt: t);
      await store.insertEvent(_event(clientId: 'ni', kind: IntentKind.noIntent, source: null, declaredAt: t));

      final open = await store.openIntents(limit: 10);
      expect(open, hasLength(1));
      expect(open.single.clientId, 'live');
      expect(open.single.text, 'Order food');
      expect(open.single.declaredAt, t);
      // preset_id rides along — the capture screen uses it to suppress the
      // duplicate preset pill below the outstanding row (ERD §4a hazard 2).
      expect(open.single.presetId, 5);
    });

    test('defaults to the single newest open intent', () async {
      await store.insertOpenIntent(_event(clientId: 'older', declaredAt: DateTime.utc(2026, 1, 1, 9)));
      await store.insertOpenIntent(_event(clientId: 'newer', declaredAt: DateTime.utc(2026, 1, 1, 10)));

      final open = await store.openIntents();
      expect(open.map((e) => e.clientId), ['newer']);
      expect((await store.openIntents(limit: 5)).map((e) => e.clientId), ['newer', 'older']);
    });

    test('a startup sweep leaves nothing outstanding (no ghosts from a dead process)', () async {
      await store.insertOpenIntent(_event(clientId: 'from-dead-process'));
      await store.sweepOpenToLost();
      expect(await store.openIntents(), isEmpty);
    });
  });
}
