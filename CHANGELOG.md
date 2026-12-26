# Changelog

All notable changes to **AGY Go** are documented in this file.

## [v2.1.0] - 2026-12-26

> **Stable release (`Latest`)** — 23 commits since `v2.0.0`, consolidating `v2.1.0-beta.1`, `v2.1.0-beta.2`, and all post-beta Appine FUSE, Local Hub, conversation sync, and plugin auth stabilization fixes.
> Same package ID (`io.github.kailian5922.agy_go`) and release signing key (`versionCode: 6`) — upgrades cleanly in-place over `v2.1.0-beta.2` (`versionCode: 5`), `v2.1.0-beta.1` (`versionCode: 4`), `v2.0.0` (`versionCode: 3`), and `v1.0.0`.

### Highlights & Stabilization Since `v2.1.0-beta.2`

1. **Appine Multi-Thread Host-FUSE / SAF-FUSE Livelock & `readdir` Stall Fix**
   - Eliminated a critical multi-thread `FUSE_RETRY` livelock and duplicate `readdir` stall in Appine's `libappine_run.so` kernel patch + Host-FUSE / SAF-FUSE bridge (`host_fuse.rs`, `saf_fuse.rs`, `0001-host-fuse-and-import-file.patch`), and fixed premature exits on FUSE `ENOENT`, preventing `agy --hub` and `agy acp` from hanging on `~/.gemini/antigravity-cli/antigravity_state.pbtxt` and `config.json` reads under concurrent Go goroutines.
   - Added 2-stage graceful `SIGTERM → SIGKILL` shutdown for Appine processes (`ProcessReaper.kt`) and unified `NO_BROWSER=1` / `GOMEMLIMIT=1536MiB` across `agy acp` and `agy --hub`.

2. **On-Device Official `agy --hub` Reliability & Seamless App ↔ Hub Conversation Sync**
   - Bootstrapped a persistent `/auth` session cookie in `AgyHubProcess.kt` to mint unlimited fresh `#t=` bootstrap tokens via `/auth/mint`, rotated local Hub ports cleanly per restart, reset WebView session state, and fixed stop/reopen races plus SSH Hub 1:1 port forwarding (`dartssh2`).
   - Added **bidirectional local App (`agy acp`) ↔ Hub (`agy --hub`) conversation sync**: returning from local Hub restarts **only** `agy acp` (leaving Hub, Remote Control, and `AgyService` running, never interrupting active native turns), and opening local Hub auto-restarts Hub only when native conversations changed (instant reuse otherwise).
   - Hardened resilient `session/list` loading and eliminated redundant 3rd Appine VM scans on Hub resume.

3. **Unified File Token Storage & CLI Plugin Auth Alignment**
   - Enabled `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=true` across all `agy` launch paths (ACP, Hub, Remote Control, auth helper, terminal, scheduled tasks) and updated OAuth login detection to recognize `agy 1.6.4+` unified file token storage.
   - Added atomic (`0600`, newest-wins) two-way mirroring of CLI plugin `token.json` across `~/.gemini/antigravity/plugin_data/<id>/token.json` and `~/.gemini/antigravity-cli/plugin_data/<id>/token.json` in both Kotlin (`GuestWorkspaceSetup`) and Dart (`plugin_cli_auth`), and prioritized local CLI OAuth ahead of Official Hub Web OAuth for CLI-backed plugins (e.g., Gmail, Drive, Calendar) with clear scope guidance.

### Included From `v2.1.0-beta.1` & `v2.1.0-beta.2`

- **Main Agent Selection (`--agent`)**: Full `/agents` and chat model-sheet switching across workspace, global, and plugin agents on both local ACP and SSH hosts (#13).
- **On-Device Official `agy --hub` WebView & SSH Hub Forwarding**: Embedded official Hub console + Chrome Custom Tabs handoff + remote SSH Hub tunnel, with Cloud Remote Control neatly folded in.
- **Live Plugin Install Progress, Real-Time Logs & One-Tap Stop**: Streaming redacted CLI output, stage progress (`1/4`–`4/4`), elapsed timer, non-blocking read queries, and immediate process cancellation.
- **Two-Tier Runtime Toolchain Installer**: Core 5 (`curl`, `git`, `jq`, `python3`, `node`) one-tap bundle + 8 on-demand tools (`pip3`, `uv`/`uvx`, `rg`, `sqlite3`, `ffmpeg`, `gcc`/`cmake`, `go`, `gh`) with progress & stop controls.
- **ACP Protocol, Auto-Recovery & Tactile Polish**: `agy login --status` probing, API-key residue cleanup, 15s `session/cancel` safeguard, zero-MCP model auto-refresh, LMK exit-0 exponential backoff auto-restart, Shizuku virtual display task evacuation, one-tap safe plugin/MCP repair, SSH secret redaction, motor-tier adaptive haptics, and pet edge-peek.

---

## [v2.1.0-beta.2] - 2026-12-20 (Experimental Pre-Release)

> **Experimental preview build (`Pre-release`)** — 8 commits since `v2.1.0-beta.1`.
> Same package ID (`io.github.kailian5922.agy_go`) and release signing key (`versionCode: 5`) — upgrades cleanly in-place over `v2.1.0-beta.1` (`versionCode: 4`) and `v2.0.0` (`versionCode: 3`), while keeping `v2.0.0` as the stable `Latest` release.

### Highlights & New Features

1. **Live Plugin Install Progress, Real-Time CLI Logs & One-Tap Stop**
   - Upgraded native `RuntimeController.runPluginCommand` to stream redacted `agy plugin` output lines in real time (`pluginCmdLog`), split read-only `list`/`validate` calls onto a dedicated executor so UI queries never stall behind slow installs, and added `cancelPluginCommand(opId)` to terminate active or queued installs immediately.
   - Added `PluginInstallProgressCard` across the Plugin Marketplace header & plugin rows, `PluginDetailPage`, and custom GitHub/ID install card with step indicators (`1/4`–`4/4`), live elapsed timer, expandable CLI output console, and a red-tinted **Stop Install** button.

2. **Two-Tier Runtime Toolchain Installer (Core 5 + 8 On-Demand Optional Tools)**
   - Split the Appine/PRoot runtime dependencies sheet cleanly into **Core 5** (`curl`, `git`, `jq`, `python3`, `node` — all installed by the one-tap full core bundle) and **8 On-Demand Optional Tools** (`pip3`, `uv`/`uvx`, `rg`, `sqlite3`, `ffmpeg`, `gcc`/`cmake`, `go`, `gh`) with individual tap-to-install buttons, live elapsed progress bar, and a **Stop Install** cancellation control.

3. **Antigravity (`agy`) ACP Protocol & Auth Hardening**
   - Added live `agy login --status` OAuth probing (with safe disk fallback) and automatic cleanup of stale `GEMINI_API_KEY` / `GOOGLE_GEMINI_BASE_URL` residue in `settings.json` when switching back to Google OAuth mode.
   - Added explicit ACP `authenticate('gemini-api-key')` handshake on initialize, a 15s `session/cancel` force-settle timer so wedged turns can never lock the input bar, and deferred empty-terminal `tool_call_update` settlement with `AcpToolCall.isRunning`.
   - Added high-signal inline `[acp]` diagnostic banners in `ChatScreen` (one-tap safe plugin/MCP repair on `context deadline exceeded` preload hangs and redacted crash excerpts) while explicitly ignoring benign `agy acp` startup auth noise (`cache.go`, `errorreport.go`, `rpcs_plugin_auth.go`).

4. **DSH Go Stability, Maintenance, Security & Tactile Polish**
   - **LMK Exit-Code-0 Auto-Restart**: Added `RuntimeAutoRestartPolicy` exponential backoff (`1s → 2s → 4s`, 5-attempt / 3-minute circuit breaker) to auto-recover `agy acp` after Android OEM background kills.
   - **Shizuku Virtual Display Draining**: Added `BackgroundDisplayRelease` pre-release task evacuation so virtual-display apps never get stranded or crash when releasing the display.
   - **Safe Plugin/MCP Repair & Maintenance Mode**: Added one-tap backup & reset of broken plugin/MCP configs (preserving Google login and conversation history) plus gated Android `DocumentsProvider` maintenance root access.
   - **SSH Secret Redaction & SAF Picker Fallback**: SSH host editor never pre-fills plaintext secrets, supports explicit clear toggles, and gracefully guides users when OEMs strip `ACTION_OPEN_DOCUMENT_TREE`.
   - **Motor-Tier Adaptive Haptics & Pet Edge-Peek**: Added `HapticMotorPolicy` (`linear` / `rotor` / `basic` / `off`) and enhanced `PetOverlayService` with 15s edge-peek dwell & tap-to-wake.

5. **Local Hub, DNS Parity & Model List Auto-Refresh Fixes**
   - Fixed local `agy --hub` cold-start stall, `#t=` bootstrap token minting across all Chrome Custom Tabs entry points, and Riverpod stale-notifier bugs; eliminated redundant 3rd Appine spawn on Hub resume.
   - Restored `v2.0.0` DNS parity (dropping Go-breaking `no-aaaa` option), added automatic `agy acp` restart after OAuth login, and switched model refresh to zero-MCP probing so newly released models appear automatically after CLI updates.

---

## [v2.1.0-beta.1] - 2026-12-18 (Experimental Pre-Release)

> **Experimental preview build (`Pre-release`)** from `feat/local-hub-and-state-upgrade`.
> Same package ID (`io.github.kailian5922.agy_go`) and release signing key (`versionCode: 4`) — upgrades cleanly in-place over `v2.0.0` (`versionCode: 3`) while keeping `v2.0.0` as the stable `Latest` release.

### Highlights & New Features

1. **Main Agent Selection Across `/agents`, Chat Sheet, Local ACP & SSH (#13)**
   - Extended agent discovery to scan enabled plugins' `<pluginDir>/agents/` alongside workspace `.agents/agents/` and global `~/.gemini/config/agents/`, deduplicating `mainAgent: true` candidates by `workspace > global > plugin` priority.
   - Added Main Agent selector cards and quick chips in both `/agents` (`CustomAgentsPage`) and the Chat model/config sheet (`showModelModeSheet`), including one-tap reset to official default, explicit agent name input (for SSH remote hosts), active `Agent: <name>` header indicator, and mid-turn confirmation guard.
   - Persisted `activeMainAgent` safely without touching official `settings.json`, passing sanitized `--agent <name>` to both on-device `AgyProcess.buildAcpArgs()` (with smooth local ACP hot-restart) and remote `SshAcpConnection.buildRemoteAcpCommand()` (with automatic SSH reconnect).

2. **On-Device Official `agy --hub` WebView & SSH Local Port Forwarding**
   - Added on-device `AgyHubProcess.kt` + `HubWebViewPage` for running and interacting with official `agy --hub` directly inside AGY Go (loopback-locked with bootstrap token redaction and Custom Tabs handoff for external OAuth).
   - Added `SshLocalPortTunnel` (`dartssh2` direct-tcpip forwarding) to open remote hosts' `agy --hub` Web UI over SSH, and folded cross-device Cloud Remote Control cleanly behind local Hub.

3. **Universal Official Local Hub Handoff for All Installed Plugins**
   - Added official local Hub OAuth & configuration handoff across `PluginsPage`, `PluginDetailPage`, `_PluginCredentialsSheet`, and inline `<plugin-card>` widgets — including a universal fallback for non-OAuth or future unrecognized plugin types — while preserving the native Liquid Glass Marketplace, automatic MCP bridging, and Appine runtime dependency installer.

4. **Chat Activity State, Pulse Tempo & Session Config Memory Upgrade**
   - Upgraded `RunActivity`, `RunPulse`, pixel pet animation tempo, LRU `SessionConfigMemory` model/effort restoration, and compact 3-row `ThinkingTicker`.

5. **CI & Android Build Stability**
   - Disabled AGP 9.3.1 release `lintVital` builds in `app/android/app/build.gradle.kts` to avoid upstream `LintDriver` crashes on Pigeon-generated `webview_flutter_android` Kotlin sources.
   - Improved in-app updater SemVer comparison so pre-release builds smoothly detect future stable releases (e.g. `v2.1.0` > `2.1.0-beta.1`).

---

## [v2.0.0] - 2026-12-14

> **25 commits · 299 files changed (+47,105 / -1,261)** since `v1.0.0`.
> Same package ID (`io.github.kailian5922.agy_go`) and release signing key — upgrades cleanly in-place from `v1.0.0` and CI test APKs.

### Highlights & New Features

#### 1. Appine Linux (Debian 13) Default On-Device Engine & 3-Mode Runtime Switcher
- Integrated [Appine](https://github.com/mthli/appine) (`v1.4.0` submodule) as headless `libappine_run.so` with in-process user-space Linux kernel, ARM64 binary translation, real PTY support, isolated `TMPDIR`, and zero `ptrace` overhead.
- Added 3-mode on-device engine switcher (**Appine Debian 13 (default on Android 11+)** / **Native Android Bionic** / **PRoot Ubuntu 24.04 (fallback)**) sharing a unified host `$HOME` with zero re-login across backends.
- Auto-syncs global `GEMINI.md` runtime environment context whenever switching between Appine, PRoot, and Native Bionic.

#### 2. Official Antigravity Plugin Marketplace (136 Plugins), Native OAuth 2.1 & Built-in GitHub Support
- Integrated the official Google Antigravity Plugin Marketplace (`antigravity.google/api/marketplace` live sync + full 136-plugin offline baseline with bundled 96×96 official WebP brand icons).
- Added Desktop-parity `PluginDetailPage` with screenshot gallery, full Markdown README, crisp native `Shields.io` badges, GitHub image URL normalization, starter prompt chips, and Skills / MCP / Agents / Rules / Hooks tabs; added 「More Plugins」 discovery and GitHub URL / Marketplace ID / local folder installation.
- **Native MCP OAuth 2.1** (RFC 9728/8414 discovery, DCR, PKCE, loopback callback + manual callback paste fallback) for Cloudflare, Linear, Figma, Notion, and other OAuth remote MCP servers.
- **Native Google Workspace CLI OAuth 2.0** (`gdrive`, `gmail`, `gdocs`, `gsheets`, `gslides`, `gcalendar`) with pure-Dart binary pre-download (zero `curl` requirement), unified `.gemini/antigravity-cli` data dir, Map `auth.json` support, safe `--client-id` / `--scopes` forwarding, and `agy /plugin` managed-auth reset shortcut.
- **Built-in Official-Compatible GitHub Plugin**: automatically falls back to a bundled GitHub plugin connecting **GitHub Official Remote MCP (`https://api.githubcopilot.com/mcp/`)** + `gh` CLI launcher when `github@antigravity-plugins-official` is unavailable in `agy` CLI; saving a GitHub PAT syncs both remote MCP and `plugin_data/github/token.json` (`gh` / `git` HTTPS).
- **Systemic Plugin MCP Bridging, Runtime Deps & Live Preflight**: automatically bridges ready plugin MCP servers (keyless, variable-configured, hybrid OAuth, and available stdio) into chat sessions; added one-tap Appine/PRoot runtime toolchain installer (`curl`, `git`, `jq`, `python3`, `node`, `gh`), live preflight health check card, and native Mist Glass rendering for inline `<plugin-card catalog-id="..."></plugin-card>` tags in chat.

#### 3. SAF Host-FUSE Direct Mount & Android DocumentsProvider
- Added `saf_fuse.rs` + `SafBridgeServer` / `SafMountStore` to mount Android SAF-granted folders directly into Appine containers at `/mnt/saf/...` without requiring `MANAGE_EXTERNAL_STORAGE`.
- Added `AgyDocumentsProvider` so Android's system Files app and third-party editors can directly browse and edit AGY Go workspaces and container files.

#### 4. Productivity & DSH Go Tier 1 + Tier 2 Parity Pack
- **File Delivery & Rich Previews**: `phone_deliver_file` MCP delivery cards (APK install, preview, save to `Downloads/AGY-Go`, share) plus pure-Dart RFC-4180 CSV table and ZIP tree viewers.
- **Interactive Visual Cards (`agy-card`)**: 7 zero-dependency `CustomPainter` chart types (with fullscreen zoom & 3x PNG export), calculator, checklist, timer, quiz, and draft-filling form cards with auto-provisioned `agy-visual-cards` skill.
- **Multi-Tab Terminal & IME Fixes**: up to 8 concurrent `xterm` tabs (SSH PTY + Appine PTY / PRoot / Native), sticky `Ctrl`/`Alt` toolbar, font zoom, and fixes for Android IME Enter/Backspace keys and re-summoning keyboard on subsequent taps.
- **Local Schedules, Activity Heatmap & Subagents**: `AlarmManager` + headless `agy -p` scheduled automations, 52-week 「来过的日子」 activity heatmap with jump-to-session, live `invoke_subagent`/`swarm` lineage panel, trajectory jump-to-turn, timestamps, and auto Chinese session titles.
- **Adaptive Layout & Personalization**: bilingual zh/en switching, wide-screen split sidebar (`>= 840dp`), wallpaper dynamic accent color, Slim Mode, and **6 Metrolist-style paired adaptive launcher icons** (preserving legacy manifest aliases for smooth upgrades).

#### 5. Android 12–16 Keep-Alive v2 & Pure-Shizuku Virtual Display Fixes
- Hardened `AgyService` against Android 12–16 and OEM freezers with 3-step FGS fallback, native ACP traffic rolling WakeLock heartbeat, opt-in continuous engine WakeLock, opt-in zero-focus silent `AudioTrack` anti-freeze anchor, live FGS/WakeLock telemetry, headless Riverpod keep-alive bridge, and non-root `/proc` `ProcessReaper`.
- Upgraded Shizuku Keep-Alive v2 (`WAKE_LOCK`, `START_FOREGROUND`, `SYSTEM_EXEMPT_FROM_POWER_RESTRICTIONS`, `HIBERNATION`, `BG_START_RESTRICTION`, `standby-bucket exempted`, phantom-process disable) with automatic renewal on reconnect.
- Fixed pure-Shizuku virtual display UI tree capture by replacing unsupported `uiautomator dump --display-id` with in-process `UiAutomation.getWindowsOnAllDisplays()`, Chromium/WebView lazy AXTree wake retry, multi-display accessibility fallback, per-app `SafetyGate` rules, and automation script recording/replay.
- Unified inline chat `ActivityStrip` and `PermissionStatusPill` to matching 32dp stadium capsules with embedded plan progress.

---

## [v1.0.0] - 2026-12-03

- Initial public release of **AGY Go** for Android 8.0+ (`arm64-v8a`), featuring Native Bionic & PRoot Ubuntu 24.04 dual runtime modes, SSH `agy acp` remote control, MCP/Skills/Agents/Hooks/Plugins management, Shizuku Virtual Display + Accessibility MCP phone control, dual-form animated pixel pet **极其喵**, Liquid Glass + Prism Aurora UI, voice I/O, redacted share cards, and GitHub Releases in-app updater.
