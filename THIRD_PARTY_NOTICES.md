# Third-Party Notices

AGY Go is licensed under the GNU Affero General Public License v3.0 (see [LICENSE](LICENSE)).
This file lists third-party source code, fonts, and icons adapted or bundled in this repository.

> Brand & mascot separation: No proprietary brand marks, launcher icons, whale graphics, or mascot packs from DSH Go (`ASSETS.md`) are included in AGY Go. AGY Go uses its own original geometric brand mark. The desktop pet 「极其喵」 is a derivative work based on a widely circulated AI-generated character image with no identifiable copyright holder; its dual-form pixel-art atlases (AI-assisted), animations, state switching and interactions were made by the AGY Go author and are unrelated to DSH Go.

## 1. DSH Go (AGPL-3.0)

- **Project**: DSH Go — https://github.com/ccch1mneyyy/dsh-Go
- **License**: GNU Affero General Public License v3.0
- **Usage**: Flutter UI architecture and visual system (`app/lib/ui/theme/`, `app/lib/ui/common/`, `app/lib/ui/shell/`, `app/lib/ui/chat/`, `app/lib/ui/workspace/`, `app/lib/ui/features/`, `app/lib/ui/settings/`), and Android phone storage mounting design (`app/android/.../runtime/PhoneStorage.kt`).
- **Modifications (2026-11-25)**: Adapted for Google Antigravity CLI (`agy acp`), Android native Bionic + PRoot execution, multi-workspace ACP `cwd` mounting, SSH SFTP browsing, and Flutter 3.50 `material_ui`.

## 2. PiPilot (MIT)

- **Project**: PiPilot — https://github.com/CikeSeven/pi_pilot
- **Copyright**: Copyright (c) 2026 CikeSeven
- **License**: MIT
- **Usage**: Upstream chat UI primitives, drawer gesture recognizer, sheet helpers, and theme foundations inherited via DSH Go.

## 3. Phosphor Icons (MIT)

- **Project**: Phosphor Icons 2.1.1 — https://phosphoricons.com (`@phosphor-icons/core`)
- **Copyright**: Copyright (c) 2023 Phosphor Icons
- **License**: MIT
- **Files**: `app/assets/fonts/DshIcons.ttf`, `app/lib/ui/theme/dsh_glyphs.dart`, `app/lib/ui/theme/app_icons.dart`.

## 4. JetBrains Mono (SIL OFL 1.1)

- **Project**: JetBrains Mono — https://github.com/JetBrains/JetBrainsMono
- **Copyright**: Copyright 2020 The JetBrains Mono Project Authors
- **License**: SIL Open Font License 1.1 (full text in `app/assets/fonts/OFL.txt`)
- **Files**: `app/assets/fonts/JetBrainsMono-Regular.ttf`, `JetBrainsMono-Italic.ttf`, `JetBrainsMono-Medium.ttf`, `JetBrainsMono-Bold.ttf`.

## 5. AndroidLiquidGlass / Backdrop (Apache-2.0)

- **Project**: AndroidLiquidGlass (`io.github.kyant0:backdrop`) — https://github.com/Kyant0/AndroidLiquidGlass
- **Copyright**: Copyright 2025 Kyant
- **License**: Apache License 2.0
- **Usage**: Rounded-rect SDF meniscus refraction equations, `circleMap` curvature profile, 7-band prismatic chromatic dispersion weights, vibrancy color math, directional Fresnel highlight optics, and interactive damped-spring magnifying droplet controls (`LiquidToggle`, `LiquidSlider`, `DampedDragAnimation`, and `SegmentedPill` lens overlay) adapted to Flutter Impeller GLSL (`app/shaders/liquid_glass.frag`, `app/lib/ui/theme/liquid_glass.dart`, `app/lib/ui/theme/glass.dart`, `app/lib/ui/common/liquid_controls.dart`, `app/lib/ui/common/segmented_pill.dart`).

## 6. Ruto-GLM, Shizuku-API & AndroidHiddenApiBypass (Apache-2.0)

- **Project**: Ruto-GLM — https://github.com/iamr0s/Ruto-GLM (Apache License 2.0)
- **Libraries**: Rikka Shizuku API (`dev.rikka.shizuku:api`, `provider` — Apache-2.0) & LSPosed AndroidHiddenApiBypass (`org.lsposed.hiddenapibypass:hiddenapibypass` — Apache-2.0)
- **Usage**: Shizuku privileged `UserService` multi-display architecture, `VirtualDisplay` lifecycle & `PixelCopy`/`screencap` capture, `IInputManager` multi-display gesture/key injection with cubic swipe easing, fuzzy app-label launcher, built-in auxiliary `InputMethodService` switching, and live virtual-display `SurfaceView` preview adapted into AGY Go's MCP phone-control backend (`app/android/.../phone/RutoShizukuUserService.kt`, `ShizukuPhoneBridge.kt`, `AgyPhoneInputMethodService.kt`, `RutoUiXmlParser.kt`, `VirtualDisplayPlatformView.kt`, `app/lib/ui/phone/virtual_display_preview_page.dart`).

## 7. Obsidian Prism (GPL-3.0) & agy-claude-style (MIT)

- **Projects**:
  - Obsidian Prism — https://github.com/RMvdesi/obsidian-prism (GNU General Public License v3.0)
  - agy-claude-style — https://github.com/0DNANCY/agy-claude-style (MIT License)
- **Usage**: Bottom-anchored volumetric fBm horizon aurora, curved perspective halftone dot-matrix wave, color loops, and IGN anti-banding dithering shader ported to Flutter Impeller GLSL (`app/shaders/prism_aurora.frag`, `app/lib/ui/theme/prism_aurora.dart`) for AGY Go's no-wallpaper homepage backdrop.
