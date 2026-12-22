import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:why_did_i_unlock/main.dart';
import 'package:why_did_i_unlock/outstanding_intent_row.dart';
import 'package:why_did_i_unlock/preset_pill.dart';

const _presets = [
  CapturePreset(id: 1, label: 'Check mail'),
  CapturePreset(id: 2, label: 'Message someone'),
  CapturePreset(id: 3, label: 'Call someone'),
  CapturePreset(id: 4, label: 'Book a cab'),
  CapturePreset(id: 5, label: 'Order food'),
  CapturePreset(id: 6, label: 'Pay someone'),
];

OutstandingIntent _intent(String text, {int? presetId}) => OutstandingIntent(
      clientId: 'a',
      text: text,
      presetId: presetId,
      declaredAt: DateTime.now().subtract(const Duration(minutes: 12, seconds: 5)),
    );

Future<List<String>> _pump(
  WidgetTester tester, {
  List<OutstandingIntent> intents = const [],
  List<CapturePreset> presets = _presets,
  Size size = const Size(320, 568),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final events = <String>[];
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: IntentCaptureScreen(
      presets: presets,
      outstandingIntents: intents,
      onSubmit: (text, source, {presetId}) => events.add('submit $text'),
      onNoIntent: () => events.add('none'),
      onContinueOutstanding: (i) => events.add('continue ${i.clientId}'),
      onResolveOutstanding: (i) => events.add('resolve ${i.clientId}'),
    ),
  ));
  return events;
}

void main() {
  test('formatElapsed boundaries, including a clock moved backwards', () {
    expect(formatElapsed(const Duration(minutes: -8)), '<1 min');
    expect(formatElapsed(const Duration(seconds: 59)), '<1 min');
    expect(formatElapsed(const Duration(minutes: 1)), '1 min');
    expect(formatElapsed(const Duration(minutes: 59)), '59 min');
    expect(formatElapsed(const Duration(minutes: 60)), '1 hr');
    expect(formatElapsed(const Duration(minutes: 62)), '1 hr 2 min');
    expect(formatElapsed(const Duration(hours: 25, minutes: 7)), '25 hr');
  });

  test('OutstandingIntent survives the relay round-trip', () {
    final original = OutstandingIntent(
      clientId: 'c',
      text: 't',
      source: 'preset',
      declaredAt: DateTime.fromMillisecondsSinceEpoch(1234),
      presetId: 7,
    );
    expect(OutstandingIntent.fromMessage(original.toMessage()).toMessage(), original.toMessage());
  });

  testWidgets('no outstanding intent renders the plain screen', (tester) async {
    await _pump(tester);
    expect(find.byType(OutstandingIntentRow), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('row and tick fire different callbacks with a real gap between them', (tester) async {
    final events = await _pump(
      tester,
      intents: [_intent('Order food', presetId: 5)],
      size: const Size(412, 892),
    );
    expect(find.text('Still doing · 12 min'), findsOneWidget);

    final targets = find.descendant(of: find.byType(OutstandingIntentRow), matching: find.byType(InkWell));
    final row = tester.getRect(targets.at(0));
    final tick = tester.getRect(targets.at(1));
    expect(tick.left - row.right, greaterThanOrEqualTo(16));
    expect(tick.shortestSide, greaterThanOrEqualTo(48));

    // The far edge of the row, right beside the tick, still means continue.
    await tester.tapAt(row.centerRight - const Offset(4, 0));
    await tester.tapAt(Offset((row.right + tick.left) / 2, row.center.dy)); // the gap: nothing
    await tester.tapAt(tick.center);
    expect(events, ['continue a', 'resolve a']);
  });

  testWidgets('tapping anywhere that is not a control does nothing', (tester) async {
    final events = await _pump(
      tester,
      intents: [_intent('Order food', presetId: 5)],
      size: const Size(412, 892),
    );
    await tester.tapAt(const Offset(200, 100)); // empty space
    await tester.tap(find.text('What are you unlocking for?'));
    await tester.tap(find.text('Still doing · 12 min'));
    expect(events, isEmpty);
  });

  testWidgets('the intent is a pill like the presets, label outside it', (tester) async {
    await _pump(tester, intents: [_intent('Order food', presetId: 5)], size: const Size(412, 892));
    final pill = find.widgetWithText(PresetPill, 'Order food');
    expect(pill, findsOneWidget);
    expect(find.descendant(of: pill, matching: find.textContaining('Still doing')), findsNothing);
    expect(
      tester.getSize(pill).height,
      tester.getSize(find.widgetWithText(PresetPill, 'Pay someone')).height,
    );
  });

  testWidgets('screen reader gets two distinct actions', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, intents: [_intent('Order food', presetId: 5)]);
    expect(find.bySemanticsLabel('Continue: Order food, 12 min'), findsOneWidget);
    expect(find.bySemanticsLabel('Mark Order food done'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('hides only the preset the intent came from', (tester) async {
    await _pump(tester, intents: [_intent('Order food', presetId: 5)]);
    expect(find.text('Order food'), findsOneWidget); // the row's own pill only
    expect(find.text('Pay someone'), findsOneWidget);

    // Typed by hand, or preset renamed since: nothing is hidden.
    await _pump(tester, intents: [_intent('Order food')]);
    expect(find.text('Order food'), findsNWidgets(2));
    await _pump(tester, intents: [_intent('Order lunch', presetId: 5)]);
    expect(find.text('Order food'), findsOneWidget);
  });

  testWidgets('small screen keeps Just Like That reachable without scrolling', (tester) async {
    final events = await _pump(tester, intents: [_intent('Order food', presetId: 5)]);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(noIntentLabel));
    expect(events, ['none']);
  });

  for (final (name, size, scale) in [
    ('small screen', const Size(320, 568), 1.0),
    ('double font size', const Size(360, 640), 2.0),
    ('landscape', const Size(800, 360), 1.0),
  ]) {
    testWidgets('very long text does not overflow: $name', (tester) async {
      final events = await _pump(tester, intents: [_intent('long words ' * 25)], size: size, textScale: scale);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byIcon(Icons.check));
      await tester.tap(find.byIcon(Icons.check));
      expect(events, ['resolve a']);
    });
  }

  testWidgets('works with every preset disabled', (tester) async {
    await _pump(tester, intents: [_intent('Order food', presetId: 5)], presets: const []);
    expect(find.byType(OutstandingIntentRow), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
  });
}
