# "Still doing" row — design

> **Status: approved and built 2026-12-22**, all three decisions as recommended; phone
> check pending. Only the look changes; what
> each tap does stays as in `outstanding-intent-prompt-2026-08-15.md`.
> Pictures are rendered from the prototype this was built from.

## The design

![Capture screen with the one-line row](img/still-doing-screen.png)

One centred line: **label → intent pill → ✓**, all the same height as a preset pill.

| Part | Spec | Why |
|---|---|---|
| "Still doing" | Plain text, 14sp like the pills, white 70% | Reads as one sentence with the pill. No border, so it doesn't look tappable. |
| Intent pill | Preset pill's size, font and border, plus a faint amber fill | Same shape says "same kind of choice". The fill says "this one is already on". |
| ✓ | Outlined circle, 44dp drawn, 48dp touch area | Today it is solid amber, the loudest thing on screen, yet it is the one tap that can't be undone. |
| Gaps | 12dp, same as between presets | One spacing rule for the whole screen. |
| Divider | Stays | Separates "what's running" from "pick something new". |

**"12 min" is removed.** On one line it takes about 45dp from the intent's name, which
matters more. Screen readers still announce it.

## Edge cases

![Row at different widths, lengths and font sizes](img/still-doing-edge-cases.png)

**Rule: the intent gives way first. The label and ✓ never shrink, wrap or move off screen.**

| Case | What happens |
|---|---|
| Long sentence, long link (up to 100 characters) | One line, cut with "…". Wrapping would break the equal height. The user wrote it, so the first words are enough. |
| Very short ("Go") | Pill keeps a 64dp minimum width, so it stays easy to tap. |
| Longest default, "Message someone" | Fits in full at 360dp wide. Cut at 320dp, which is rare. |
| Font size up to 130% | Still one line. Pill grows taller with the text. |
| Font size above 130% | **The one exception:** the label moves above the pill. Otherwise only a few letters of the intent would fit. |
| Hindi, Telugu, emoji | Height is a minimum, not fixed, so tall letters aren't clipped. |
| Right-to-left language | Order mirrors automatically. |
| Small screen, landscape, keyboard open | The list starts from the bottom: the title scrolls away before any button does. |
| Intent came from a preset | That preset is hidden below, so the name never appears twice. |
| All presets turned off | Row, "Just Like That" and typing still work. |
| Screen reader | Two actions: "Continue: *full text*, 12 min" and "Mark *full text* done". Never the cut text. |

## Decisions (all approved by Dinesh)

1. **Remove "12 min"?** Recommended: yes. Keeping it means a second line or a shorter name.
2. **Outlined ✓ instead of solid amber?** Recommended: yes, to reduce accidental "done" taps.
3. **Label moves above the pill above 130% font size?** Recommended: yes.

## Where it lives

`lib/outstanding_intent_row.dart`, plus an `active` fill on `lib/preset_pill.dart`.
Tests: `test/outstanding_intent_row_test.dart`. On the phone: `docs/TEST_PLAN.md` 112, 113 and 121.
