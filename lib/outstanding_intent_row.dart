import 'package:flutter/material.dart';

import 'beacon_theme.dart';
import 'preset_pill.dart';

/// A previously-declared intent still `open` when a capture screen is shown.
/// Just the fields the row and a bubble restore need, not the full DB row —
/// same reasoning as `CapturePreset`. Crosses the background → overlay config
/// relay, hence the primitive-only Map form.
class OutstandingIntent {
  final String clientId;
  final String text;

  /// `'preset'` or `'custom'` — carried so a restored bubble can be snoozed
  /// with its original source intact.
  final String source;
  final DateTime declaredAt;
  final int? presetId;

  const OutstandingIntent({
    required this.clientId,
    required this.text,
    required this.declaredAt,
    this.source = 'custom',
    this.presetId,
  });

  factory OutstandingIntent.fromMessage(Map<dynamic, dynamic> message) => OutstandingIntent(
    clientId: message['clientId'] as String,
    text: message['text'] as String,
    source: message['source'] as String? ?? 'custom',
    declaredAt: DateTime.fromMillisecondsSinceEpoch(message['declaredAt'] as int),
    presetId: message['presetId'] as int?,
  );

  Map<String, dynamic> toMessage() => {
    'clientId': clientId,
    'text': text,
    'source': source,
    'declaredAt': declaredAt.millisecondsSinceEpoch,
    'presetId': presetId,
  };
}

/// "12 min", "1 hr 2 min", "25 hr". Clamps a negative gap (device clock moved
/// backwards) to "<1 min" rather than rendering "-8 min".
String formatElapsed(Duration elapsed) {
  final minutes = elapsed.inMinutes;
  if (minutes < 1) return '<1 min';
  if (minutes < 60) return '$minutes min';
  final hours = elapsed.inHours;
  final rest = minutes % 60;
  // Past a day, minutes are noise.
  return rest == 0 || hours >= 24 ? '$hours hr' : '$hours hr $rest min';
}

/// The open intent, above the presets, on one line: "Still doing", the intent
/// as a [PresetPill], then ✓ — all one pill high.
///
/// The intent gives way first (one line, ellipsized); the label and ✓ never
/// shrink, wrap or move. Continue (pill) and Done (✓) are separate buttons, and
/// ✓ is outlined rather than solid, because Done has no undo.
/// Spec and edge cases: docs/erd/still-doing-row-design-2026-12-22.md.
class OutstandingIntentRow extends StatelessWidget {
  final OutstandingIntent intent;
  final VoidCallback onContinue;
  final VoidCallback onResolve;

  /// Injectable for tests; the real clock otherwise.
  final DateTime? now;

  const OutstandingIntentRow({
    super.key,
    required this.intent,
    required this.onContinue,
    required this.onResolve,
    this.now,
  });

  /// Drawn at pill height; the touch area around it is Android's 48dp minimum.
  static const double _doneSize = 44;
  static const double _doneTarget = 48;

  /// Same as the spacing between presets.
  static const double _gap = 12;

  /// Above this font scale one line would leave only a few letters of the
  /// intent, so the label moves above the pill.
  static const double _maxOneLineTextScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final elapsed = formatElapsed((now ?? DateTime.now()).difference(intent.declaredAt));
    final stacked = MediaQuery.textScalerOf(context).scale(14) / 14 > _maxOneLineTextScale + 0.001;
    // Spoken as part of the pill's own label instead.
    const label = ExcludeSemantics(
      child: Text('Still doing', maxLines: 1, style: TextStyle(color: Colors.white70, fontSize: 14)),
    );
    final row = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (!stacked) ...[label, const SizedBox(width: _gap)],
        Flexible(
          child: Semantics(
            button: true,
            label: 'Continue: ${intent.text}, $elapsed',
            excludeSemantics: true,
            onTap: onContinue,
            child: PresetPill(label: intent.text, onTap: onContinue, maxLines: 1, active: true),
          ),
        ),
        const SizedBox(width: _gap - (_doneTarget - _doneSize) / 2),
        Semantics(
          button: true,
          label: 'Mark ${intent.text} done',
          excludeSemantics: true,
          onTap: onResolve,
          child: InkResponse(
            onTap: onResolve,
            radius: _doneTarget / 2,
            child: SizedBox.square(
              dimension: _doneTarget,
              child: Center(
                child: Container(
                  width: _doneSize,
                  height: _doneSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: BeaconColors.amber, width: 1.25),
                  ),
                  child: const Icon(Icons.check, color: BeaconColors.amber, size: 22),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return stacked ? Column(children: [label, const SizedBox(height: 8), row]) : row;
  }
}
