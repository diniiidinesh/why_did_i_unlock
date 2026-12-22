// Renders Beacon's REAL widgets to PNG for the Play Store artwork.
// Not part of the app or the test suite. Run via tool/store_assets/build.sh.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:why_did_i_unlock/app_settings.dart';
import 'package:why_did_i_unlock/beacon_theme.dart';
import 'package:why_did_i_unlock/bubble_widget.dart';
import 'package:why_did_i_unlock/nudge_tuning.dart';
import 'package:why_did_i_unlock/home_screen.dart';
import 'package:why_did_i_unlock/intent_store.dart';
import 'package:why_did_i_unlock/main.dart';
import 'package:why_did_i_unlock/settings_screen.dart';

const phone = Size(412, 892);
const dpr = 4.0;
final outDir = Platform.environment['STORE_UI_OUT'] ?? 'build/store_ui';
final rootKey = GlobalKey();

Future<void> loadFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> f(String n) async => ByteData.sublistView(await File('$dir/$n').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final n in ['Regular', 'Medium', 'Bold', 'Italic', 'MediumItalic', 'Light']) {
    roboto.addFont(f('Roboto-$n.ttf'));
  }
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(f('MaterialIcons-Regular.otf'))).load();
}

Future<void> show(WidgetTester t, Widget child, {Size size = phone}) async {
  t.view.physicalSize = size * dpr;
  t.view.devicePixelRatio = dpr;
  t.view.padding = const FakeViewPadding(top: 40 * dpr, bottom: 20 * dpr);
  await t.pumpWidget(RepaintBoundary(
    key: rootKey,
    child: MaterialApp(debugShowCheckedModeBanner: false, theme: beaconDarkTheme(), home: Material(color: Colors.transparent, child: child)),
  ));
  await t.pump();
}

Future<void> snap(WidgetTester t, String name) async {
  final b = rootKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await b.toImage(pixelRatio: dpr);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await Directory(outDir).create(recursive: true);
    await File('$outDir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

// ---------------------------------------------------------------- mock apps
// Fictional, logo-free stand-ins for "whatever app you drifted into".

const ink = Color(0xFF111A2E), panel = Color(0xFF1B2740), line = Color(0xFF2A3958), soft = Color(0xFF8FA3C7);

class StatusBar extends StatelessWidget {
  const StatusBar({super.key});
  @override
  Widget build(BuildContext context) => const Positioned(
        top: 0, left: 24, right: 20, height: 40,
        child: Row(children: [
          Text('9:12', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500)),
          Spacer(),
          Icon(Icons.network_wifi, size: 16, color: Colors.white),
          SizedBox(width: 5),
          Icon(Icons.signal_cellular_alt, size: 16, color: Colors.white),
          SizedBox(width: 5),
          Icon(Icons.battery_5_bar, size: 16, color: Colors.white),
        ]),
      );
}

class Hills extends CustomPainter {
  final List<Color> sky;
  final Color ridge;
  final int seed;
  final Offset sun;
  final bool disc;
  Hills(this.sky, this.ridge, this.seed, {this.sun = const Offset(.68, .36), this.disc = true});
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.clipRect(r);
    c.drawRect(r, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: sky).createShader(r));
    final sc = Offset(s.width * sun.dx, s.height * sun.dy);
    c.drawCircle(sc, s.width * .3, Paint()..shader = RadialGradient(colors: [Colors.white.withValues(alpha: .3), Colors.white.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: sc, radius: s.width * .3)));
    if (disc) c.drawCircle(sc, s.width * .065, Paint()..color = Colors.white.withValues(alpha: .85));
    final rnd = math.Random(seed);
    for (var l = 0; l < 5; l++) {
      final base = s.height * (.5 + l * .115), a = s.height * (.10 - l * .012);
      final p1 = rnd.nextDouble() * 6, p2 = rnd.nextDouble() * 6, f = 1.1 + rnd.nextDouble() * 1.2;
      final path = Path()..moveTo(0, s.height);
      for (var x = 0.0; x <= s.width + 2; x += 2) {
        final u = x / s.width * math.pi * 2;
        path.lineTo(x, base - a * (math.sin(u * f * .6 + p1) * .7 + math.sin(u * f * 1.7 + p2) * .3 + math.sin(u * 7 + p1) * .05));
      }
      path..lineTo(s.width, s.height)..close();
      final col = Color.lerp(sky.last, ridge, .28 + l * .18)!;
      c.drawPath(path, Paint()..color = col);
    }
  }
  @override
  bool shouldRepaint(_) => false;
}

final dusk = Hills(const [Color(0xFF33518A), Color(0xFF7E9BCB)], const Color(0xFF0E1B38), 4, sun: const Offset(.27, .3));
final wallpaper = Hills(const [Color(0xFF33518A), Color(0xFF7E9BCB)], const Color(0xFF0E1B38), 4, disc: false);
final teal = Hills(const [Color(0xFF1F5A6E), Color(0xFF86B8BE)], const Color(0xFF0A2430), 9, sun: const Offset(.3, .3));
final plum = Hills(const [Color(0xFF4A4384), Color(0xFFAD9ACB)], const Color(0xFF1A1638), 21, sun: const Offset(.55, .3));

Widget bar(double w, {double h = 9, Color c = line}) =>
    Container(width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(h)));

Widget avatar(double d, List<Color> g, {bool ring = false}) => Container(
      width: d, height: d, padding: EdgeInsets.all(ring ? 3 : 0),
      decoration: BoxDecoration(shape: BoxShape.circle, border: ring ? Border.all(color: soft, width: 1.5) : null),
      child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: g))),
    );

const grads = [
  [Color(0xFF5C7FC0), Color(0xFF2B4478)], [Color(0xFF63A5A8), Color(0xFF235661)], [Color(0xFF9A86C4), Color(0xFF4A3C7C)],
  [Color(0xFF7C93B8), Color(0xFF394C70)], [Color(0xFF5BA0BF), Color(0xFF24506E)], [Color(0xFF8B8FD0), Color(0xFF40447F)],
];

class FeedApp extends StatelessWidget {
  const FeedApp({super.key});
  Widget post(int g, CustomPainter art, double h, int likes) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 10), child: Row(children: [
          avatar(34, grads[g]), const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(104, c: const Color(0xFF50648C)), const SizedBox(height: 6), bar(64, h: 7)]),
          const Spacer(), const Icon(Icons.more_horiz, color: soft, size: 20),
        ])),
        SizedBox(height: h, width: double.infinity, child: CustomPaint(painter: art)),
        Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 8), child: Row(children: [
          const Icon(Icons.favorite_border, color: Colors.white70, size: 25), const SizedBox(width: 16),
          const Icon(Icons.mode_comment_outlined, color: Colors.white70, size: 23), const SizedBox(width: 16),
          const Icon(Icons.send_outlined, color: Colors.white70, size: 23), const Spacer(),
          const Icon(Icons.bookmark_border, color: Colors.white70, size: 25),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(16, 2, 16, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          bar(290), const SizedBox(height: 8), bar(190)])),
      ]);
  @override
  Widget build(BuildContext context) => ColoredBox(color: ink, child: ClipRect(child: OverflowBox(
        alignment: Alignment.topCenter, maxHeight: 1400,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 44),
          const Padding(padding: EdgeInsets.fromLTRB(16, 8, 14, 12), child: Row(children: [
            Text('Feed', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Colors.white)), Spacer(),
            Icon(Icons.favorite_border, color: Colors.white70), SizedBox(width: 18), Icon(Icons.chat_bubble_outline, color: Colors.white70)])),
          SizedBox(height: 78, child: ListView(scrollDirection: Axis.horizontal, physics: const NeverScrollableScrollPhysics(), padding: const EdgeInsets.only(left: 14), children: [
            for (final g in grads) Padding(padding: const EdgeInsets.only(right: 12), child: Column(children: [avatar(62, g, ring: true)])),
          ])),
          post(0, dusk, 400, 0), post(1, teal, 400, 0),
        ]),
      )));
}

class ShopApp extends StatelessWidget {
  const ShopApp({super.key});
  @override
  Widget build(BuildContext context) {
    const icons = [Icons.headphones, Icons.chair_outlined, Icons.watch_outlined, Icons.backpack_outlined, Icons.coffee_maker_outlined, Icons.light_outlined, Icons.camera_alt_outlined, Icons.checkroom];
    return ColoredBox(color: ink, child: Padding(padding: const EdgeInsets.fromLTRB(16, 52, 16, 0), child: Column(children: [
      Container(height: 46, decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(23)), padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [const Icon(Icons.search, color: soft, size: 20), const SizedBox(width: 10), bar(120)])),
      const SizedBox(height: 16),
      Expanded(child: GridView.count(physics: const NeverScrollableScrollPhysics(), padding: EdgeInsets.zero, crossAxisCount: 3, mainAxisSpacing: 14, crossAxisSpacing: 14, childAspectRatio: .78, children: [
        for (var i = 0; i < 24; i++) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Container(width: double.infinity, decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(grads[i % 6][0], ink, .45)!, Color.lerp(grads[i % 6][1], ink, .3)!])),
            child: Icon(icons[i % 8], size: 46, color: Colors.white.withValues(alpha: .75)))),
          const SizedBox(height: 10), bar(90), const SizedBox(height: 7), bar(48, c: const Color(0xFF50648C)),
        ]),
      ])),
    ])));
  }
}

class ClipApp extends StatelessWidget {
  const ClipApp({super.key});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        CustomPaint(painter: plum),
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xCC0B1020)]))),
        Positioned(right: 16, bottom: 90, child: Column(children: [
          for (final i in [Icons.favorite, Icons.mode_comment, Icons.reply, Icons.bookmark]) Padding(padding: const EdgeInsets.only(top: 24), child: Icon(i, color: Colors.white, size: 32)),
        ])),
        Positioned(left: 18, bottom: 64, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [avatar(38, grads[4]), const SizedBox(width: 10), bar(110, c: Colors.white70)]),
          const SizedBox(height: 14), bar(240, c: Colors.white38), const SizedBox(height: 8), bar(170, c: Colors.white38)])),
        const Positioned(left: 0, right: 0, bottom: 34, child: LinearProgressIndicator(value: .42, minHeight: 2.5, color: Colors.white, backgroundColor: Colors.white24)),
      ]);
}

class Launcher extends StatelessWidget {
  const Launcher({super.key});
  @override
  Widget build(BuildContext context) {
    const icons = [Icons.photo_library, Icons.play_arrow, Icons.shopping_bag, Icons.map, Icons.music_note, Icons.sports_esports, Icons.article, Icons.local_mall, Icons.movie, Icons.groups, Icons.savings, Icons.cloud];
    Widget app(int i, IconData ic) => Column(children: [
          Container(width: 58, height: 58, decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: grads[i % 6])), child: Icon(ic, color: Colors.white, size: 28)),
          const SizedBox(height: 9), bar(40, h: 6, c: Colors.white38)]);
    return Stack(fit: StackFit.expand, children: [
      CustomPaint(painter: wallpaper),
      Padding(padding: const EdgeInsets.fromLTRB(24, 400, 24, 0), child: GridView.count(physics: const NeverScrollableScrollPhysics(), padding: EdgeInsets.zero, crossAxisCount: 4, mainAxisSpacing: 14, childAspectRatio: .9, children: [for (var i = 0; i < 12; i++) app(i, icons[i])])),
    ]);
  }
}

Widget bubble(String text, {required bool expanded}) => expanded
    ? SizedBox(width: expandedBubbleWidthDp(text), height: bubbleExpandedHeightDp, child: _b(text, true))
    : _b(text, false);
Widget _b(String t, bool e) => BubbleWidget(intentText: t, expanded: e, onDone: () {}, onSnooze: () {}, onToggleExpand: () {});

Widget over(Widget app, {String? text, bool expanded = false, double top = 300, bool left = false}) => Stack(fit: StackFit.expand, children: [
      app, const StatusBar(),
      if (text != null) Positioned(top: top, right: left ? null : 0, left: left ? 0 : null, child: bubble(text, expanded: expanded)),
    ]);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    DiscoverySession.skipThisLaunch = true;
  });

  Future<IntentStore> store(WidgetTester t, {bool seed = false}) async => (await t.runAsync(() async {
        final s = await IntentStore.open(path: inMemoryDatabasePath, ownConnection: true);
        if (!seed) return s;
        // Same totals as the author's own 7-day capture already on the live listing:
        // 262 unlocks, 161 prompts; 109 done, 1 abandoned, 35 no intent;
        // median 6.8m, mean 25m.
        final now = DateTime.now();
        DateTime at(int i, int n) => now.subtract(Duration(minutes: 90 + (i * (6.0 * 24 * 60) / n).round()));
        for (var i = 0; i < 262; i++) {
          final shown = i % 262 < 161;
          await s.insertUnlock(unlockedAt: at(i, 262), promptShown: shown, skipReason: shown ? null : SkipReason.cooldown);
        }
        IntentEvent ev(String id, DateTime d, Duration len, {bool none = false}) => IntentEvent(
              clientId: id, kind: none ? IntentKind.noIntent : IntentKind.intent, source: none ? null : IntentSource.preset,
              text: none ? noIntentLabel : defaultPresetLabels[id.hashCode % 6], declaredAt: d.toUtc(), completedAt: d.add(len).toUtc());
        for (var i = 0; i < 109; i++) {
          // below / at / above the median; the tail is sized to bring the mean to 25m.
          final sec = i < 54 ? 60 + i * 6 : i == 54 ? 408 : 2801;
          await s.insertEvent(ev('d$i', at(i, 109), Duration(seconds: sec)));
        }
        for (var i = 0; i < 35; i++) {
          await s.insertEvent(ev('n$i', at(i, 35), Duration.zero, none: true));
        }
        await s.insertOpenIntent(ev('a', at(5, 10), Duration.zero));
        await s.sweepOpenToAbandoned();
        return s;
      }))!;

  testWidgets('capture', (t) async {
    await show(t, Stack(fit: StackFit.expand, children: [
      const Launcher(),
      IntentCaptureScreen(
        presets: [for (final (i, l) in defaultPresetLabels.indexed) CapturePreset(id: i, label: l)],
        onSubmit: (_, _, {presetId}) {}, onNoIntent: () {}),
      const StatusBar(),
    ]));
    await snap(t, 'capture');
  });

  testWidgets('bubbles', (t) async {
    await show(t, over(const FeedApp(), text: 'Check mail', expanded: true, top: 372));
    await snap(t, 'feed_expanded');
    await show(t, over(const FeedApp(), text: 'Call someone', top: 420, left: true));
    await snap(t, 'feed_collapsed');
    await show(t, over(const ShopApp(), text: 'Call someone', top: 420, left: true));
    await snap(t, 'shop_collapsed');
    await show(t, over(const ClipApp(), text: 'Call someone', top: 420, left: true));
    await snap(t, 'clip_collapsed');
    for (final s in ['Book a cab', 'Check mail', 'Call someone']) {
      final w = expandedBubbleWidthDp(s);
      await show(t, ColoredBox(color: const Color(0x00000000), child: bubble(s, expanded: true)), size: Size(w, 52));
      await snap(t, 'pill_${s.split(' ').first.toLowerCase()}');
    }
  });

  testWidgets('home', (t) async {
    final s = await store(t, seed: true);
    await const AppSettings().setWalkthroughSeenVersion(AppSettings.currentWalkthroughVersion);
    await show(t, Stack(children: [
      HomeScreen(openStore: () async => s, checkPermission: () async => true, checkBatteryExemption: () async => true),
      const StatusBar(),
    ]), size: const Size(412, 1000));
    await settle(t);
    await t.tap(find.text('7d'));
    await settle(t);
    await snap(t, 'home');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('settings', (t) async {
    final s = await store(t, seed: true);
    await const AppSettings().setQuietHoursEnabled(true);
    await show(t, SettingsScreen(openStore: () async => s), size: const Size(412, 1500));
    await settle(t);
    await t.tap(find.byIcon(Icons.close)); // first-visit banner
    await settle(t);
    await snap(t, 'settings');
    await t.pumpWidget(const SizedBox());
  });
}
