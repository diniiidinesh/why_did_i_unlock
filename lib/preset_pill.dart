import 'package:flutter/material.dart';

import 'beacon_theme.dart';

/// Amber stadium pill used on the unlock capture screen.
///
/// Extracted so the onboarding walkthrough can render the same widget rather
/// than a look-alike (`docs/erd/onboarding-revamp-2026-08-15.md` §2.1 / §4B).
class PresetPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// Ellipsizes past this many lines. Null (presets, capped at 40 chars) wraps.
  final int? maxLines;

  /// Faint amber fill: "this one is already running". Quieter than [selected].
  final bool active;

  const PresetPill({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.maxLines,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: selected ? BeaconColors.onAmber : Colors.white,
        backgroundColor: selected
            ? BeaconColors.amber
            : active
                ? BeaconColors.amber.withValues(alpha: 0.16)
                : Colors.transparent,
        side: const BorderSide(color: BeaconColors.amber, width: 1.25),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
      child: Text(
        label,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
      ),
    );
  }
}
