import 'package:flutter/material.dart';

import 'beacon_theme.dart';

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

/// "Still doing · Order food  12 min  [✓]" — sits above the presets.
///
/// Continue and Done are separate widgets with a real gap, not an icon inside
/// a tappable row: Done is destructive and has no undo, Continue is cheap
/// (docs/erd/outstanding-intent-prompt-2026-08-15.md §4a.1).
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

  static const double _doneTarget = 56;
  static const double _gap = 16;

  @override
  Widget build(BuildContext context) {
    final elapsed = formatElapsed((now ?? DateTime.now()).difference(intent.declaredAt));
    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: 'Continue: ${intent.text}, $elapsed',
            excludeSemantics: true,
            onTap: onContinue,
            child: Material(
              color: BeaconColors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: onContinue,
                borderRadius: BorderRadius.circular(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: _doneTarget),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Still doing · ${intent.text}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 16),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(elapsed, style: const TextStyle(color: Colors.white60, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: _gap),
        Semantics(
          button: true,
          label: 'Mark ${intent.text} done',
          excludeSemantics: true,
          onTap: onResolve,
          child: Material(
            color: BeaconColors.amber,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: onResolve,
              customBorder: const CircleBorder(),
              child: const SizedBox.square(
                dimension: _doneTarget,
                child: Icon(Icons.check, color: BeaconColors.onAmber, size: 28),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
