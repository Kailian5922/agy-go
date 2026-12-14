<p align="center">
  <img src="docs/logo.png" width="108" height="108" alt="AGY Go Logo" />
</p>

<h1 align="center">AGY Go</h1>

<p align="center">
  <b>Google <a href="https://github.com/google-antigravity/antigravity-cli">Antigravity CLI (<code>agy</code>)</a> 的 Android 手机客户端、本机运行环境与全功能助手</b><br />
  <sub>Android mobile client &amp; on-device runtime for Google Antigravity CLI (<code>agy</code>) — Appine Debian 13, Official 136-Plugin Marketplace &amp; OAuth 2.1, SAF Host-FUSE &amp; DocumentsProvider, ACP/MCP, SSH, Shizuku Virtual Display, Liquid Glass UI &amp; pixel pet</sub>
</p>

<p align="center">
  <a href="https://github.com/Kailian5922/agy-go/releases/latest"><img src="https://img.shields.io/github/v/release/Kailian5922/agy-go?style=flat-square&color=5E81F4&logo=github" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Android-8.0%2B%20%7C%20arm64-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android 8.0+ arm64" />
  <img src="https://img.shields.io/badge/Runtime-Appine%20Debian%2013%20%7C%20Native%20%7C%20PRoot-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Appine + Native + PRoot" />
  <img src="https://img.shields.io/badge/Protocol-ACP%20%26%20MCP%20OAuth%202.1-8B5CF6?style=flat-square" alt="ACP & MCP" />
  <a href="https://antigravity.google/terms/"><img src="https://img.shields.io/badge/ToS-Unmodified%20agy%20CLI-2BB673?style=flat-square" alt="ToS Compliant" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-lightgrey?style=flat-square" alt="AGPL-3.0" /></a>
</p>

---

> **English Summary:** **AGY Go v2.0** is an unofficial open-source Android client and on-device runtime for Google **Antigravity CLI (`agy`)** — no root and no Termux required. It runs the **unmodified official `agy` binary** across three switchable on-device backends — **Appine Linux (Debian 13 `trixie`, default)** with an in-process user-space Linux kernel, real PTY, SAF Host-FUSE direct folder mounts, and zero `ptrace` overhead, **Native Android Bionic**, and **PRoot Ubuntu 24.04** (one-tap fallback) — integrates the **official 136-plugin Antigravity Marketplace** with native **MCP OAuth 2.1**, **Google Workspace CLI OAuth**, a built-in **GitHub Remote MCP + `gh` CLI** bundle, live preflight checks, and one-tap runtime toolchain setup, exposes workspace files via Android **DocumentsProvider**, hardens background execution for **Android 12–16 & OEM freezers**, includes **Shizuku Virtual Display + Accessibility MCP phone control**, renders an Impeller **Liquid Glass + Prism Aurora** UI with **6 Metrolist-style adaptive icons**, and ships with the dual-form pixel pet (**极其喵**). Fully compliant with [Antigravity Terms of Service §6](https://antigravity.google/terms/).

---

## 🚀 v2.0 重大更新一览（What's New in v2.0）

完整变更记录请参阅 [CHANGELOG.md](CHANGELOG.md)：

- **Appine Linux（Debian 13）成为默认本机引擎**：内置 `libappine_run.so` 用户态 Linux 内核与动态二进制翻译，免 Root、零 `ptrace` 开销、真 PTY 终端交互；与原生 Bionic、PRoot Ubuntu 24.04 三态一键切换，共享宿主机 `HOME` 并按当前引擎自动同步 `GEMINI.md` 环境说明。
- **官方 Antigravity 插件商店（136 款插件）与完整认证闭环**：内置全部 136 款官方 Google & Partner 插件离线目录与 96×96 官方品牌图标、桌面端同款详情页与 README/徽章渲染、原生 **MCP OAuth 2.1**（Cloudflare / Linear / Figma / Notion 等）、原生 **Google Workspace CLI OAuth**（Drive / Gmail / Docs / Sheets / Slides / Calendar）、**内置官方兼容 GitHub 插件**（直连 `api.githubcopilot.com/mcp` + `gh` CLI）、系统级 MCP 自动桥接、Appine/PRoot 一键插件运行库、实时预检体检卡，以及聊天内原生 `<plugin-card>` 毛玻璃授权卡片。
- **SAF Host-FUSE 直挂与系统文件选择器（DocumentsProvider）**：免全盘存储权限直接授权任意外部目录以 Host-FUSE 直挂到 `/mnt/saf/...`，并将 AGY Go 工作区与容器文件暴露给系统「文件」App 及第三方编辑器。
- **Android 12–16 后台防冻结保活 v2 & 纯 Shizuku 虚拟屏增强**：三级前台服务回退、原生 ACP 流量滚动 WakeLock 心跳、可选常驻 WakeLock 与无焦点静音防冻结锚点、Shizuku 保活 v2 与重连自动续期；纯 Shizuku 虚拟屏改用进程内 `UiAutomation` 多屏捕获与 WebView 懒加载唤醒重试。
- **全套生产力升级与 6 套 Metrolist 风格自适应图标**：一键文件交付卡片、纯 Dart CSV/ZIP 富预览、7 种图表可视化卡片、8 标签多终端（修复 Android 键盘回车/退格与二次点击唤起）、本地定时任务、52 周活跃热力图、子代理血缘面板、中英双语、平板横屏分屏、壁纸动态取色、精简模式，以及 6 套前背景独立配对的高对比自适应桌面图标。

---

## 📸 实机界面预览（Screenshots）

| 极光主页与桌宠「极其喵」 | 模型选择与 5h / 周额度 | MCP 手机操控（Shizuku 虚拟屏） |
| :---: | :---: | :---: |
| <img src="docs/screenshots/01_home_aurora_pet.jpg" width="240" alt="极光主页与桌宠极其喵" /> | <img src="docs/screenshots/02_model_quota_sheet.jpg" width="240" alt="模型与额度面板" /> | <img src="docs/screenshots/03_phone_control_mcp.jpg" width="240" alt="MCP 手机操控" /> |
| `Prism Aurora` 极光背景 + 液态玻璃 + 站立在输入胶囊上的「极其喵」 | 支持 Gemini / Claude 切换、思考深度与 5h / 周额度实时查看 | 内置 15 项 MCP 工具、Shizuku 特权虚拟屏与无障碍自动回退 |

| 本机引擎（三态无缝切换） | 双认证与多运行环境管理 | 外观与 Liquid Glass 液态玻璃 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/04_local_engine.jpg" width="240" alt="本机引擎切换" /> | <img src="docs/screenshots/05_engine_auth_runtime.jpg" width="240" alt="认证与运行环境" /> | <img src="docs/screenshots/06_liquid_glass_appearance.jpg" width="240" alt="外观与液态玻璃" /> |
| Appine Debian 13、原生 Bionic 与 PRoot Ubuntu 24.04 一键切换，共享登录态与存储 | 官方 Google OAuth / `GEMINI_API_KEY` 双认证与 CLI 一键升级 | Impeller GLSL 实时透镜折射、动态取色与 6 套自适应图标 |

---

## 🐱 双形态像素桌宠「极其喵」（Pixel Pet Showcase）

内置 **正常蓝紫形态** 与 **炫彩星光形态** 两套 `504×864`（7 列 × 12 行 `72×72` 最近邻像素帧）动画图集，随 Agent 实时状态自动切换 12 种动作，支持 App 内胶囊吸附、边缘转向避让，以及应用外桌面悬浮窗「问一句」快速提问：

| 正常形态 · 巡逻漫步 | 正常形态 · 认真敲代码 | 正常形态 · 完成庆祝 | 正常形态 · 抱星枕打盹 | 炫彩形态 · 深度思考 | 炫彩形态 · 炫彩敲代码 |
| :---: | :---: | :---: | :---: | :---: | :---: |
| <img src="docs/pet/normal_walk.gif" width="110" alt="极其喵巡逻漫步" /> | <img src="docs/pet/normal_coding.gif" width="110" alt="极其喵敲代码" /> | <img src="docs/pet/normal_happy.gif" width="110" alt="极其喵庆祝" /> | <img src="docs/pet/normal_sleep.gif" width="110" alt="极其喵打盹" /> | <img src="docs/pet/prism_thinking.gif" width="110" alt="炫彩极其喵思考" /> | <img src="docs/pet/prism_coding.gif" width="110" alt="炫彩极其喵敲代码" /> |

---

## 📦 下载与安装（Download）

前往 **[GitHub Releases](https://github.com/Kailian5922/agy-go/releases/latest)** 下载 Android `arm64-v8a` 安装包（Android 8.0+，免 Root，与 `v1.0.0` 同包名同签名，支持直接覆盖升级及应用内「设置 › 检查应用更新」一键校验安装）：

- **`agy-go-arm64.apk`（标准版，推荐，~20 MB）**：已内置 **Appine 无头引擎（`libappine_run.so`）** 与 136 套官方插件图标，Android 11+ 默认使用 **Appine Debian 13**（应用内按需拉取校验镜像），同时支持无缝切换 **原生 Android Bionic** 及按需下载 **PRoot Ubuntu 24.04**。
- **`agy-go-arm64-proot.apk`（PRoot 离线版，~38 MB）**：除内置 Appine 引擎外，额外在 APK 内离线打包 PRoot 与完整 **Ubuntu 24.04 arm64 rootfs**，弱网或离线环境下也能开箱即用完整 Linux 容器工具链。

---

## ✨ 核心能力

- **手机本机三态运行引擎（Android 8+，`arm64-v8a` / `x86_64`，免 Root、免 Termux）**
  - **首次启动与三态平铺切换**：打开应用即可在「**Appine Linux（Debian 13，默认）**」「**原生运行（Android Bionic）**」「**PRoot Linux（Ubuntu 24.04，兜底）**」之间自由切换；三种模式共享同一套宿主机 `HOME`（Google 登录态、工作区、会话与全部扩展配置），切换后端零重登，并自动同步全局 `GEMINI.md` 中的当前引擎与系统环境上下文。
  - **默认 Appine Debian 13 模式（Android 11+ `arm64-v8a`）**：基于 [Appine](https://github.com/mthli/appine)（通过固定提交 Git Submodule `third_party/appine` 引入）在应用进程内运行用户态 Linux 内核与 ARM64 动态二进制翻译（无头引擎 `libappine_run.so`），免 Root、零 `ptrace` 开销、支持真 PTY 终端与隔离 `TMPDIR`；自动拉取 SHA-256 校验的 Debian 13 (`trixie`) arm64 镜像与 SHA-512 校验的官方 `linux_arm64` `agy`，通过 Host-FUSE 直通挂载 `$HOME`、手机共享存储与 SAF 授权目录。
  - **原生 Bionic 模式**：直接拉取并校验（SHA-512）Google 官方发布的 Android 原生 Bionic `agy` 二进制，体积最轻、路径直通，同时作为 Android 8–10（API < 30）设备的自动默认回退。
  - **PRoot Ubuntu 24.04 容器模式（完整保留兜底）**：支持应用内按需下载（Termux `proot`/`libtalloc`/`libandroid-shmem` + Ubuntu 24.04 Base 镜像 + Linux 版 `agy`），也支持通过 `runtime/build-rootfs.sh` 离线打包进 APK，作为 Appine 之外的稳定兜底及 `x86_64` 模拟器运行方案。
  - **双认证与进程树回收**：支持官方 Google OAuth 登录（`agy acp --login` 浏览器授权流）与 `GEMINI_API_KEY`（可选自定义 `GOOGLE_GEMINI_BASE_URL`）；划掉应用时通过免 Root `/proc` 后代进程回收器 `ProcessReaper` 自动清理整棵托管进程树。
- **官方 Antigravity 插件商店、原生 OAuth 2.1 与全套扩展管理**
  - **官方插件商店（136 款 Google & Partner 插件）**：实时同步 `https://antigravity.google/api/marketplace` 并在 APK 内离线预置全部 136 款插件目录及 96×96 官方品牌 WebP 图标；提供桌面端同款详情页（截图画廊、完整 README、`Shields.io` 原生徽章、GitHub 图片规范化、示例提示词一键填槽、Skills / MCP / Agents / Rules / Hooks 标签页），支持商店 ID、GitHub 仓库 URL 与本地目录一键安装。
  - **原生 OAuth 2.1、Google Workspace CLI 与内置 GitHub 兼容版**：
    - 内置 **MCP OAuth 2.1**（RFC 9728/8414 自动发现、DCR、PKCE、回环回调与手动粘贴回退），一键授权 Cloudflare、Linear、Figma、Notion 等远程 MCP；
    - 内置 **Google Workspace CLI OAuth 2.0**（`gdrive` / `gmail` / `gdocs` / `gsheets` / `gslides` / `gcalendar`），纯 Dart 预下载对应 CLI 二进制（零 `curl` 依赖）、自动对齐 `.gemini/antigravity-cli` 数据目录、支持 `--client-id` / `--scopes` 安全透传与 `agy /plugin` 托管授权重置入口；
    - **内置官方兼容 GitHub 插件**：因 Google 官方 `github` 插件尚未上架 `agy` CLI 公共源，AGY Go 自动落地官方兼容包（直连 GitHub 官方远程 MCP `https://api.githubcopilot.com/mcp/` + `gh` CLI 启动器），填入 Personal Access Token 后同时激活远程 MCP 与本地 `gh` / `git` 认证。
  - **系统级 MCP 自动桥接、插件运行库与实时预检**：自动将已启用插件的免密 / 变量 / 混合 OAuth / 可用 Stdio MCP 服务桥接至对话会话；提供 Appine / PRoot 一键安装插件运行库（`curl` / `git` / `jq` / `python3` / `node` / `gh`）；详情页展示实时预检体检卡；聊天消息原生渲染 `<plugin-card catalog-id="..."></plugin-card>` 交互式毛玻璃授权卡片。
  - **全套原生扩展可视化管理**：同步读写官方 `~/.gemini/config/mcp_config.json`、`SKILL.md` 技能、全局/工作区 `GEMINI.md`、Custom Agents（`mainAgent` / `subagent`）与 Lifecycle Hooks（`hooks.json`）。
- **SAF Host-FUSE 直挂、DocumentsProvider 与多工作区管理**
  - **SAF Host-FUSE 目录直挂**：无需全盘存储权限，通过 Android SAF 授权任意外部文件夹后，由 `SafBridgeServer` + Appine `saf_fuse.rs` 直接挂载到容器 `/mnt/saf/...`，聊天与终端均可原生读写。
  - **AGY Go DocumentsProvider**：将工作区与容器文件直接暴露给 Android 系统「文件」App 及第三方编辑器（如 MT 管理器、代码编辑器）无缝打开、编辑与分享。
  - **多工作区与共享存储**：支持多工作区注册、置顶、分组、两步目录选择器，以及 `PhoneStorage` 手机共享存储直挂（Appine Host-FUSE `/sdcard`、原生 `~/手机存储` 软链、PRoot `/sdcard` 绑定与 ACP `session/new` `cwd` 精确绑定）。
- **文件交付卡片、CSV/ZIP 富预览与交互式可视化卡片**
  - **一键文件交付 (`phone_deliver_file`)**：内置 MCP 文件交付工具，把工作区生成的 APK、PDF、图片、文档或压缩包直接以交付卡片呈现在对话流中，提供一键安装 APK、预览、存至公共 `Downloads/AGY-Go`、系统分享与路径复制。
  - **纯 Dart CSV / ZIP 富预览**：内建 RFC-4180 CSV 表格切换视图与 ZIP 目录树浏览器，支持一键刷新、保存与分享。
  - **交互式可视化卡片 + 内置 Skill**：流式安全解析 `agy-card` 代码块，零外部依赖内置 7 种 `CustomPainter` 图表（折线/柱状/饼图/雷达/散点/甘特/热力图，支持全屏缩放与 3x PNG 导出）及计算器、待办清单、倒计时、互动测验、草稿回填表单与迷你预览卡片，并自动预置 `~/.gemini/skills/agy-visual-cards/SKILL.md`。
- **SSH 远程遥控、多标签终端与官方网页版（Remote Control）**
  - 基于 `dartssh2` 通过 SSH `exec` 直跑远端 `agy acp`（支持密码/私钥、Host Key 指纹钉死，远端无需开放额外端口），并在「本机引擎 / SSH 主机」之间一键切换。
  - **官方网页版快速切换**：内置 `agy remote-control` 守护监督器，支持一键注册设备并在侧边栏通过 Chrome Custom Tabs 直达官方 Web 会话页（`/r/<id>`）；支持扫描并清理空会话。
  - 内置工作区文件管理器（本机文件系统 + SAF 挂载 + SSH SFTP 浏览与在线编辑）、虚拟化大文件 / HTML / CSV / ZIP / Diff 阅读器及**多标签 `xterm` 交互终端**（最多 8 标签并发、SSH PTY + Appine 真 PTY / PRoot / 原生 Shell、粘性 `Ctrl`/`Alt` 快捷键条、字号调节、复制/粘贴，完整修复 Android 软键盘回车/退格与反复点击唤起输入法）。
- **本地定时自动化任务、活跃热力图与子代理协作面板**
  - **定时自动化任务**：基于 Android `AlarmManager` 与无头 `agy -p` 执行（按单次 / 每天 / 每周 / 每隔 N 小时调度），每项任务可配置独立权限级别，支持立即运行、系统通知与最近 20 次运行日志持久化。
  - **来过的日子（52 周活跃热力图）**：按日统计过去 52 周对话频次、当前/最长连续活跃天数，点击任意色块直接回溯并打开当日对话。
  - **子代理血缘与轨迹跳转**：自动识别并展示 `invoke_subagent` / `swarm` 子代理并发协作进度树；对话详情页轨迹支持一键直达对应轮次，并支持消息时间戳与自动中文会话标题推导。
- **MCP 手机操控（纯 Shizuku 多虚拟屏 + 原生无障碍 + 分应用规则 + 脚本录制回放）**
  - 内置标准 MCP Streamable HTTP 服务（`PhoneMcpServer.kt`，Bearer 鉴权，共 15 项工具），自动通过 ACP `mcpServers` 与官方 `~/.gemini/config/mcp_config.json` 挂载给本机 `agy`，无需修改引擎二进制。
  - **双后端与纯 Shizuku 多虚拟屏**：支持 Shizuku 特权 `UserService`（含 `VirtualDisplay` 后台虚拟屏并发运行、进程内 `UiAutomation.getWindowsOnAllDisplays()` 精准多屏 UI 树捕获、Chromium/WebView 懒加载唤醒重试、独立隔离输入法、全帧 GPU 实时预览与一键接管）与原生 Android 多屏无障碍自动回退。
  - `SafetyGate` 三档确认 + **分应用权限规则**（始终确认 / 禁止操控 / 放行非敏感操作，金融/支付/密码类受保护应用与敏感关键词底线永不可绕过）+ 紧急停止按钮 + 审计日志 + **操作脚本录制与一键回放**。
- **双形态像素风桌宠「极其喵」与桌面悬浮输入**
  - **双形态 12 动作像素图集**：内置 `504×864`（7 列 × 12 行 `72×72` 最近邻像素帧）正常蓝紫形态与炫彩星光形态（高思考自动切换炫彩形态**默认关闭**，可在「极其喵」设置页按需开启并调整小/中/大尺寸）。
  - **实时状态联动与打断恢复**：完整覆盖待命、巡逻漫步、思考中、7 帧敲代码情绪循环、完成庆祝、待确认提醒、指挥子代理、打扫压缩上下文、出错/重试晕眩、抱小星枕打盹、拎起、连戳 5 下委屈等 12 种动作；采用分层状态机，打断或拖拽结束后自动恢复实时状态。
  - **App 内底部胶囊吸附（Perch）与桌面悬浮窗**：App 内自动吸附底部最上方可见胶囊并随键盘同帧抬升；应用外支持悬浮窗与无障碍双通道、单击弹出「问一句」悬浮输入条、长按快捷菜单、手机操控审批气泡与后台回复提醒。
- **液态玻璃视觉、6 套自适应图标、多端自适应与防冻结保活 v2**
  - **Liquid Glass 光学与个性化**：适配 [DSH Go](https://github.com/ccch1mneyyy/dsh-go)（GNU AGPL-3.0）三栏雾面/液态玻璃架构、6 套 OKLCH 预设 + 8 色自定义色盘 + **随壁纸动态取色**、**6 套 Metrolist 风格高对比前背景配对自适应桌面图标**（`Original Mist` / `Agymallow` / `Gradient Dark` / `Gradient Light` / `Zenith Dark` / `Zenith Light`）、Impeller GLSL 折射色散滤镜、统一 32dp 内联状态胶囊与 `Prism Aurora` 流动极光背景。
  - **中英双语、平板横屏分屏与精简模式**：支持中文 / English 实时切换；宽屏设备（`>= 840dp`）自动启用可折叠常驻左侧会话栏分屏布局；内置「精简模式」可按需隐藏可选功能入口。
  - **Android 12–16 与国产 ROM 防冻结后台保活 v2**：`AgyService` 三级前台服务回退（`specialUse` → `dataSync` → legacy）、原生 ACP 流量滚动 WakeLock 心跳、可选常驻引擎 WakeLock 与无焦点静音 `AudioTrack` 防冻结锚点、实时 FGS/WakeLock 遥测诊断；Shizuku 保活 v2 完整豁免应用待机/休眠/幽灵进程并在断线重连后自动续期；支持小米/华为/荣耀/OPPO/vivo/三星省电引导与 GitHub Releases APK 应用内自更新。
  - **语音、分享卡与对话回放**：原生 Android `SpeechRecognizer` 语音转文字 + `TextToSpeech` 朗读；自动脱敏密钥/Token 的高分辨率 PNG 分享卡、Markdown 导出、JSON 回放包与内置回放器。

## 仓库结构

```text
agy-go/
├── packages/acp_client/     # 纯 Dart Agent Client Protocol (ACP) JSON-RPC 2.0 客户端 + ChatTranscript 折叠器
├── packages/agy_remote/     # 传输层：Android 本机回环令牌桥接 + SSH exec `agy acp`（含指纹钉死）
├── app/                     # Flutter Android 应用（Riverpod 3 + Liquid Glass UI + 官方 136 插件商店 / OAuth 2.1 + SAF / DocumentsProvider + 6 套自适应图标 + 极其喵桌宠 + Kotlin Appine/原生/PRoot 运行时 / Shizuku 虚拟屏 / 防冻结保活 v2）
├── third_party/appine/      # 固定提交的 Appine 上游 Git Submodule（v1.4.0 / ad9590ed，AGPL-3.0-or-later）
├── runtime/                 # Appine 无头适配层（appine/runner + saf_fuse.rs + 最小补丁 + build-appine.sh / upgrade-appine.sh）与 PRoot Ubuntu 24.04 构建脚本（build-rootfs.sh）
├── tooling/                 # Android APK 打包脚本（build-apk.sh）
├── docs/architecture.md     # 完整架构设计文档
├── CHANGELOG.md             # 版本更新日志（v1.0.0 → v2.0.0）
├── THIRD_PARTY_NOTICES.md   # 第三方开源组件与版权声明
└── .github/workflows/       # CI & Test APK（ci.yml）与 GitHub Release 自动发布（release.yml）
```

## 快速构建与验证

```bash
# 0. 初始化子模块（首次克隆或切换分支时）
git submodule update --init --recursive

# 1. Appine 最小内核补丁校验 + Host-FUSE / SAF-FUSE 单元测试 + AArch64 ELF 端到端测试
bash runtime/build-appine.sh --host-test

# 2. 纯 Dart 协议与传输包测试
(cd packages/acp_client && dart pub get && dart analyze && dart test)
(cd packages/agy_remote && dart pub get && dart analyze && dart test)

# 3. Flutter 应用静态检查与全量测试（257 项）
(cd app && flutter pub get && flutter analyze && flutter test)

# 4. Android Kotlin 单元测试
(cd app/android && ./gradlew :app:testDebugUnitTest)

# 5. 交叉编译 Appine 无头运行器 libappine_run.so（需 Android NDK；可加 --with-rootfs 预打包 Debian 13）
bash runtime/build-appine.sh

# 6. 构建 Android arm64 APK
bash tooling/build-apk.sh --release --abi arm64

# 7.（可选）构建 PRoot Ubuntu 24.04 离线兜底容器资产
bash runtime/build-rootfs.sh arm64-v8a

# 8.（可选）升级固定的 Appine 上游版本并自动跑测试
bash runtime/upgrade-appine.sh <tag-or-commit>
```

## 合规与服务条款说明

AGY Go 严格遵循 Google Antigravity 服务条款（[antigravity.google/terms](https://antigravity.google/terms/)）第 6 条关于第三方客户端与扩展集成的明确约定：

> *"However, running the unmodified Antigravity harness through its supported interfaces—such as wrapping it with a third-party UI (e.g., via agent client protocol), calling it as a tool or subagent from another harness, using the Antigravity CLI in headless mode, or configuring it through supported customization and extension mechanisms (such as custom agents, MCP servers, skills, rules, hooks, plugins, or supported prompt extensions)—is permitted."*

- **AGY Go 的实现边界**：
  - 仅运行**未经修改**的 Google 官方 `agy` 二进制，由用户自行通过官方登录流（`agy acp --login`）或个人 `GEMINI_API_KEY` 完成认证。
  - 全部交互均通过官方支持的公开接口完成：ACP 协议（`agy acp`）、无头 CLI（如 `agy -p /usage --output-format json`）、官方远程控制（`agy remote-control`）及标准扩展机制（MCP / Skills / Custom Agents / Hooks / Plugins / `GEMINI.md`）。
  - **不提取或复用 OAuth Token，不直连未公开内部接口，不提供裸模型反向代理，也不支持多账号池化或自动轮换**。
- **用户侧使用须知**：
  - 请仅使用个人合法账号在正常额度范围内使用，勿共享、池化或转售个人订阅权益，勿在官方运行时之外提取凭据调用。
  - 按当前条款第 6 条说明，若触发 Antigravity 条款违规，限制仅针对 Antigravity 访问权限（并提供申诉恢复途径），不会影响您的 Google 主账号；如选择第三方模型，还需同时遵守对应模型提供商的服务条款（详见 [antigravity.google/terms](https://antigravity.google/terms/)）。

## 致谢与许可

- 本项目以 [GNU AGPL-3.0](LICENSE) 协议开源。
- **Appine 运行时与 AGPL-3.0 许可证说明**：本项目通过 Git Submodule（`third_party/appine`，固定于 `v1.4.0` / `ad9590ed`）集成 [Appine](https://github.com/mthli/appine)（`AGPL-3.0-or-later`，Copyright © 2026 Matthew Lee）并将其内核/翻译引擎构建为独立无头可执行文件 `libappine_run.so`。由于 AGY Go 本身已采用 **GNU AGPL-3.0** 许可证，与 Appine 的 `AGPL-3.0-or-later` **完全兼容且无重许可冲突**；所有包含 `libappine_run.so` 的发行包及衍生修改均须继续遵守 AGPL-3.0 条款，保留版权与修改日期声明，并向分发对象提供对应完整源代码（包括 `third_party/appine`、`runtime/appine/patches/` 与 `runtime/appine/runner/`）。
- 雾面/液态玻璃 UI 架构、主题参考并适配自 [DSH Go](https://github.com/ccch1mneyyy/dsh-go)（GNU AGPL-3.0）、[AndroidLiquidGlass](https://github.com/Kyant0/AndroidLiquidGlass)（Apache-2.0）、[Ruto-GLM](https://github.com/iamr0s/Ruto-GLM)（Apache-2.0）等开源项目；无壁纸主页极光与点阵波浪背景移植自 [Obsidian Prism](https://github.com/RMvdesi/obsidian-prism)（GPL-3.0）与 [agy-claude-style](https://github.com/0DNANCY/agy-claude-style)（MIT），详情见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。所有 DSH Go 保留所有权利的品牌与吉祥物素材均未引入。桌宠「极其喵」的角色形象源自网络上广泛流传的 AI 生成形象（无明确版权归属）；本项目基于该形象二次创作，双形态像素图集（AI 辅助绘制）、动画、状态切换与交互均由 AGY Go 作者制作，与 DSH Go 无关。
- AGY Go 是非官方社区客户端，与 Google 无隶属关系（详见上方「合规与服务条款说明」）。
