# Android build tools upgrade: Gradle, Android Gradle Plugin (AGP), Kotlin

> **Status:** planned, not started (2026-12-22). Own branch and PR, after
> `0.6.5+18` is released. Nothing here has been built yet; versions and limits
> were read from Flutter's source and docs, not tested on this app.

## Why now

Dinesh's Flutter (3.47.x, worked out from its warning text; confirm with
`flutter --version`) accepts our versions with a warning. **Flutter 3.50, the
current stable, refuses them.** So until this is done, `flutter upgrade` stops
Android builds.

| Tool | Now | 3.47 minimum | 3.50 minimum | **Step 1** | **Step 2** |
|---|---|---|---|---|---|
| Gradle | 8.14 | 8.14.0 | 9.3.1 | **9.3.1** | 9.5.0 |
| AGP | 8.13.0 | 8.11.1 | 9.1.1 | **9.1.1** | 9.3.1 |
| Kotlin plugin | 2.2.20 | 2.2.20 | 2.4.10 | **2.4.10** | 2.4.20 |
| Flutter | 3.47.x | | | 3.47.x (unchanged) | 3.50.x |

Step 1's versions meet 3.50's minimums and still build on 3.47, so each step
changes one thing: first the build tools, then Flutter. 3.47 lists Kotlin 2.4.0
as its newest known version; if 2.4.10 causes trouble there, use 2.4.0 and move
to 2.4.10 in step 2. Do not use AGP 10: Flutter 3.50 rejects it.

The August reason for waiting (`BACKLOG.md`: Flutter had not settled AGP 9
support) no longer holds. Flutter supports AGP 9 since 3.44, with
`android.newDsl=false` and `android.builtInKotlin=false`. **Both flags are
already in `android/gradle.properties`; keep them.**

## Step 1: build tools, Flutter unchanged

1. `android/gradle/wrapper/gradle-wrapper.properties`: Gradle 9.3.1.
2. `android/settings.gradle.kts`: AGP 9.1.1, Kotlin 2.4.10.
3. `android/app/build.gradle.kts`: replace the `kotlinOptions { jvmTarget }`
   block inside `android {}` with a top-level
   `kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }`.
   Keep `id("kotlin-android")` while `builtInKotlin=false`.
4. `android.r8.optimizedResourceShrinking=true` is the default from AGP 9.0.
   Check whether it now warns; if so remove it and its comment.
5. Build the app bundle and the split APKs, then the phone checks below.

No app Kotlin source should need to change. If it does, stop and ask (`CLAUDE.md` §7).

## Step 2: Flutter 3.50.x

`flutter upgrade`, then the step 2 versions above (AGP 9.3 needs Gradle 9.5.0).
Expect about 34 `deprecated_member_use` notices from `flutter analyze` about
`package:flutter/material.dart`; they are not errors. `flutter pub get` will
touch `pubspec.lock` and generated files; review and commit those here.

## Later, not part of this

Built-in Kotlin (`builtInKotlin=true`, dropping `kotlin-android`). It needs newer
major versions of plugins that still apply the Kotlin plugin themselves
(`share_plus` 10.1.4, `device_info_plus` 11.5.0). Flutter plans to require it
eventually, and AGP 10 removes `newDsl=false`.

## Risks to look at first

| Risk | What is known |
|---|---|
| `flutter_overlay_window` fork | Plain Java, no Kotlin plugin, targets Java 8. Never built with AGP 9. If it fails, the fix belongs in the fork, which needs Dinesh's go-ahead to push. |
| Switching the fork to upstream 1.0.2 | It has moved to AGP 9 and has its own notification icon support, but `onStartCommand` still reads `intent` without a null check, which is the crash our fork fixes. **Stay on the fork.** |
| R8 | A newer R8 can strip something only used by reflection. The build stays green and the app fails at runtime, so only a release build on a phone proves it. |
| Older plugins | `flutter_local_notifications` 19.5.0, `permission_handler_android` 12.1.0 and `share_plus` 10.1.4 predate AGP 9. Upgrade one only if it breaks the build. |

## Phone checks, release build

- Install over the previous version: settings, history and presets survive.
- Unlock prompt, bubble, expand/collapse, Done, Snooze, rotation, "Still doing".
- Reboot, then unlock: monitoring restarts.
- Beacon's notification icon shows correctly; the day-1 reminder still fires.
- CSV export and Report a problem open the share sheet and mail app.
- After upload: Play's optimization rate stays above the 25% policy floor (49% on
  build 17), and `mapping.txt` is uploaded.

## Rollback

Step 1 is three build files: revert the PR. For step 2, also put Flutter back on
the 3.47 version noted before starting. **Write that version down first.**

## Sources

- [Raised minimum Android build tool versions (Flutter 3.50)](https://docs.flutter.dev/release/breaking-changes/android-build-tool-minimum-versions)
- [Built-in Kotlin migration for app developers](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers)
- [AGP 9.3 release notes](https://developer.android.com/build/releases/agp-9-3-0-release-notes)
- Flutter source at tags 3.47.0 and 3.50.4: `DependencyVersionChecker.kt`, `gradle_utils.dart`
