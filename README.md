<p align="center">
  <img src="docs/logo.png" width="108" height="108" alt="AGY Go Logo" />
</p>

<h1 align="center">AGY Go</h1>

<p align="center">
  <b>Google <a href="https://github.com/google-antigravity/antigravity-cli">Antigravity CLI (<code>agy</code>)</a> 的 Android 手机客户端、本机运行环境与全功能助手</b><br />
  <sub>Android mobile client &amp; on-device runtime for Google Antigravity CLI (<code>agy</code>) — Appine Debian 13, Native Bionic, PRoot Ubuntu, ACP, SSH, MCP phone control, Liquid Glass UI &amp; pixel pet</sub>
</p>

<p align="center">
  <a href="https://github.com/Kailian5922/agy-go/releases/latest"><img src="https://img.shields.io/github/v/release/Kailian5922/agy-go?style=flat-square&color=5E81F4&logo=github" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Android-8.0%2B%20%7C%20arm64-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android 8.0+ arm64" />
  <img src="https://img.shields.io/badge/Flutter%20%26%20Kotlin-Appine%20%2B%20Native%20%2B%20PRoot-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter & Kotlin" />
  <img src="https://img.shields.io/badge/Protocol-ACP%20%26%20MCP-8B5CF6?style=flat-square" alt="ACP & MCP" />
  <a href="https://antigravity.google/terms/"><img src="https://img.shields.io/badge/ToS-Unmodified%20agy%20CLI-2BB673?style=flat-square" alt="ToS Compliant" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-lightgrey?style=flat-square" alt="AGPL-3.0" /></a>
</p>

---

> **English Summary:** **AGY Go** is an unofficial open-source Android client and on-device runtime for Google **Antigravity CLI (`agy`)** — no root and no Termux required. It runs the **unmodified official `agy` binary** across three switchable on-device backends — **Appine Linux (Debian 13 `trixie`, default)** with an in-process user-space Linux kernel and zero `ptrace` overhead, **Native Android Bionic**, and **PRoot Ubuntu 24.04** (one-tap fallback) — connects over **ACP (`agy acp`)** or **SSH**, manages **MCP / Skills / Custom Agents / Hooks / Plugins**, includes **Shizuku Virtual Display + Accessibility MCP phone control**, renders an Impeller **Liquid Glass + Prism Aurora** UI, and comes with a dual-form animated pixel pet (**极其喵**). Fully compliant with [Antigravity Terms of Service §6](https://antigravity.google/terms/).

---

## 📸 实机界面预览（Screenshots）

| 极光主页与桌宠「极其喵」 | 模型选择与 5h / 周额度 | MCP 手机操控（Shizuku 虚拟屏） |
| :---: | :---: | :---: |
| <img src="docs/screenshots/01_home_aurora_pet.jpg" width="240" alt="极光主页与桌宠极其喵" /> | <img src="docs/screenshots/02_model_quota_sheet.jpg" width="240" alt="模型与额度面板" /> | <img src="docs/screenshots/03_phone_control_mcp.jpg" width="240" alt="MCP 手机操控" /> |
| `Prism Aurora` 极光背景 + 液态玻璃 + 站立在输入胶囊上的「极其喵」 | 支持 Gemini / Claude 切换、思考深度与 5h / 周额度实时查看 | 内置 14 项 MCP 工具、Shizuku 特权虚拟屏与无障碍自动回退 |

| 本机引擎（双模式无缝切换） | 双认证与双运行环境版本 | 外观与 Liquid Glass 液态玻璃 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/04_local_engine.jpg" width="240" alt="本机引擎双模式" /> | <img src="docs/screenshots/05_engine_auth_runtime.jpg" width="240" alt="认证与运行环境" /> | <img src="docs/screenshots/06_liquid_glass_appearance.jpg" width="240" alt="外观与液态玻璃" /> |
| 原生 Bionic 与 PRoot Ubuntu 24.04 一键切换，支持手机存储挂载与保活 | 官方 Google OAuth / `GEMINI_API_KEY` 双认证与 CLI 一键升级 | Impeller GLSL 实时透镜折射、通透度、色散与折射强度调节 |

---

## 🐱 双形态像素桌宠「极其喵」（Pixel Pet Showcase）

内置 **正常蓝紫形态** 与 **炫彩星光形态** 两套 `504×864`（7 列 × 12 行 `72×72` 最近邻像素帧）动画图集，随 Agent 实时状态自动切换 12 种动作，支持 App 内胶囊吸附、边缘转向避让，以及应用外桌面悬浮窗「问一句」快速提问：

| 正常形态 · 巡逻漫步 | 正常形态 · 认真敲代码 | 正常形态 · 完成庆祝 | 正常形态 · 抱星枕打盹 | 炫彩形态 · 深度思考 | 炫彩形态 · 炫彩敲代码 |
| :---: | :---: | :---: | :---: | :---: | :---: |
| <img src="docs/pet/normal_walk.gif" width="110" alt="极其喵巡逻漫步" /> | <img src="docs/pet/normal_coding.gif" width="110" alt="极其喵敲代码" /> | <img src="docs/pet/normal_happy.gif" width="110" alt="极其喵庆祝" /> | <img src="docs/pet/normal_sleep.gif" width="110" alt="极其喵打盹" /> | <img src="docs/pet/prism_thinking.gif" width="110" alt="炫彩极其喵思考" /> | <img src="docs/pet/prism_coding.gif" width="110" alt="炫彩极其喵敲代码" /> |

---

## 📦 下载与安装（Download）

前往 **[GitHub Releases](https://github.com/Kailian5922/agy-go/releases/latest)** 下载 Android `arm64-v8a` 安装包（Android 8.0+，免 Root，支持应用内「设置 › 检查应用更新」自动校验并覆盖升级）：

- **`agy-go-arm64.apk`（标准版，推荐，~15 MB）**：默认以原生 Android Bionic 直接运行官方 `agy`，同时支持在应用内按需下载 PRoot Ubuntu 24.04 容器环境。
- **`agy-go-arm64-proot.apk`（PRoot 离线版，~33 MB）**：APK 内已离线打包 PRoot 与完整 Ubuntu 24.04 arm64 rootfs，安装即用完整 Linux 工具链。

---

## ✨ 核心能力

- **手机本机直接运行（Android 8+，`arm64-v8a` / `x86_64`，免 Root、免 Termux）**
  - **首次启动与三态平铺切换**：打开应用即提供「**Appine Linux（Debian 13，默认）**」「**原生运行（Android Bionic）**」「**PRoot Linux（Ubuntu 24.04，兜底）**」平铺三态选择，后续可随时在「设置 › 本机运行模式」或「本机引擎」中自由切换；三种模式共享同一套宿主机 `HOME`（Google 登录态、工作区、会话与 MCP / Skills / Agents / Hooks / Plugins 配置），切换后端零重登。
  - **默认 Appine Debian 13 模式（Android 11+ `arm64-v8a`）**：基于 [Appine](https://github.com/mthli/appine)（通过固定提交 Git Submodule `third_party/appine` 引入）在应用进程内运行用户态 Linux 内核与 ARM64 动态二进制翻译（无头引擎 `libappine_run.so`），免 Root、零 `ptrace` 开销；自动拉取 SHA-256 校验的官方 Debian 13 (`trixie`) arm64 镜像与 SHA-512 校验的官方 `linux_arm64` `agy`，通过宿主机 FUSE 直通挂载 `$HOME` 与手机存储；零依赖任何 Appine 在线服务，且 Appine 运行异常时可在「本机引擎」一键切回 PRoot Ubuntu 兜底。
  - **原生 Bionic 模式**：直接拉取并校验（SHA-512）Google 官方发布的 Android 原生 Bionic `agy` 二进制，体积最轻、路径直通，同时作为 Android 8–10（API < 30）设备的自动默认回退。
  - **PRoot Ubuntu 24.04 容器模式（完整保留兜底）**：支持应用内按需下载（自动拉取并校验 Termux `proot`/`libtalloc`/`libandroid-shmem`、官方 Ubuntu 24.04 Base 镜像与官方 Linux 版 `agy`），也支持通过 `runtime/build-rootfs.sh` 离线打包进 APK，作为 Appine 之外的稳定兜底及 `x86_64` 模拟器运行方案。
  - 前台保活、进程树回收与双认证：Android 前台服务（`AgyService`）托管 `agy acp` 并通过随机令牌鉴权的 `127.0.0.1` 回环桥接给 Flutter，锁屏/切后台不断流；划掉应用时通过免 Root `ProcessReaper` 自动回收整棵托管进程树；支持官方 Google OAuth 登录（`agy acp --login` 浏览器授权流）与 `GEMINI_API_KEY`（可选自定义 `GOOGLE_GEMINI_BASE_URL`）。
- **文件交付卡片、CSV/ZIP 富预览与交互式可视化卡片**
  - **一键文件交付 (`phone_deliver_file`)**：内置 MCP 文件交付工具，支持把工作区生成的 APK、PDF、图片、文档或压缩包直接以交付卡片呈现在对话流中，提供一键安装 APK、预览、存至公共 `Downloads/AGY-Go`、系统分享与路径复制。
  - **纯 Dart CSV / ZIP 富预览**：内建 RFC-4180 CSV 表格切换视图与 ZIP 目录树浏览器，支持一键刷新、保存与分享。
  - **交互式可视化卡片 + 内置 Skill**：流式安全解析 `agy-card` 代码块，零外部依赖内置 7 种 `CustomPainter` 图表（折线/柱状/饼图/雷达/散点/甘特/热力图，支持全屏缩放与 3x PNG 导出）及计算器、待办清单、倒计时、互动测验、草稿回填表单与迷你预览卡片，并自动预置 `~/.gemini/skills/agy-visual-cards/SKILL.md`。
- **SSH 远程遥控、多标签终端与官方网页版（Remote Control）**
  - 基于 `dartssh2` 通过 SSH `exec` 直跑远端 `agy acp`（支持密码/私钥、Host Key 指纹钉死，远端无需开放额外端口），并在「本机引擎 / SSH 主机」之间一键切换。
  - **官方网页版快速切换**：内置 `agy remote-control` 守护监督器，支持一键注册设备并在侧边栏通过 Chrome Custom Tabs 直达官方 Web 会话页（`/r/<id>`）；支持扫描并清理空会话。
  - 内置工作区文件管理器（本机文件系统 + SSH SFTP 浏览与在线编辑）、虚拟化大文件 / HTML / CSV / ZIP / Diff 阅读器及**多标签 `xterm` 交互终端**（最多 8 标签并发、SSH PTY + Appine Debian 13 / PRoot Ubuntu / 本机原生 Shell、粘性 `Ctrl`/`Alt` 快捷键条、字号调节与复制/粘贴）。
- **本地定时自动化任务、活跃热力图与子代理协作面板**
  - **定时自动化任务**：基于 Android `AlarmManager` 与无头 `agy -p` 执行（按单次 / 每天 / 每周 / 每隔 N 小时调度），每项任务可配置独立权限级别，支持立即运行、系统通知与最近 20 次运行日志持久化。
  - **来过的日子（52 周活跃热力图）**：按日统计过去 52 周对话频次、当前/最长连续活跃天数，点击任意色块直接回溯并打开当日对话。
  - **子代理血缘与轨迹跳转**：自动识别并展示 `invoke_subagent` / `swarm` 子代理并发协作进度树；对话详情页轨迹支持一键直达对应轮次，并支持消息时间戳与自动中文会话标题推导。
- **Antigravity 原生自定义扩展全套管理**
  - **MCP 服务管理**：读写官方 `~/.gemini/config/mcp_config.json`，支持 Stdio / HTTP / SSE 配置与内置手机操控服务。
  - **Skills 与记忆规则**：扫描与新建 `SKILL.md` 技能、编辑全局与工作区 `GEMINI.md`。
  - **Custom Agents**：扫描、新建与编辑 `~/.gemini/config/agents/` 及工作区 `.agents/agents/` 下的专职 Agent（支持 `mainAgent` / `subagent` 开关与模板）。
  - **Lifecycle Hooks**：可视化与原始 JSON 管理 `~/.gemini/config/hooks.json` 及 `.agents/hooks.json`（支持 `PreToolUse`、`PostToolUse`、`SessionStart`、`PreInvocation`、`PostInvocation`、`Stop`）。
  - **Plugins 插件管理**：自动发现全局、工作区及 `plugins.json` 声明的插件目录，支持创建本地插件模板并按官方规范在 `~/.gemini/config/config.json` 中启停。
- **MCP 手机操控（Shizuku 虚拟屏 + 原生无障碍 + 分应用规则 + 脚本录制回放）**
  - 内置标准 MCP Streamable HTTP 服务（`PhoneMcpServer.kt`，Bearer 鉴权，共 15 项工具），自动通过 ACP `mcpServers` 与官方 `~/.gemini/config/mcp_config.json` 挂载给本机 `agy`，无需修改引擎二进制。
  - **双后端与多虚拟屏**：支持 Shizuku 特权 `UserService`（含 `VirtualDisplay` 后台虚拟屏并发运行、独立隔离输入法、全帧 GPU 实时画面预览与一键接管）与原生 Android 无障碍自动切换。
  - `SafetyGate` 三档确认 + **分应用权限规则**（始终确认 / 禁止操控 / 放行非敏感操作，金融/支付/密码类受保护应用与敏感关键词底线永不可绕过）+ 紧急停止按钮 + 审计日志 + **操作脚本录制与一键回放**。
- **双形态像素风桌宠「极其喵」与桌面悬浮输入**
  - **双形态 12 动作像素图集**：内置 `504×864`（7 列 × 12 行 `72×72` 最近邻像素帧）正常蓝紫形态与炫彩星光形态（高思考自动切换炫彩形态**默认关闭**，可在「极其喵」设置页按需开启并调整小/中/大尺寸）。
  - **实时状态联动与打断恢复**：完整覆盖待命、巡逻漫步、思考中、7 帧敲代码情绪循环（专注 / 眨眼 / 沉思 / 小开心）、完成庆祝、待确认提醒、指挥子代理、打扫压缩上下文、出错/重试晕眩、抱小星枕打盹、拎起、连戳 5 下委屈等 12 种动作；采用分层状态机，无论拖拽拎起缓落、连戳委屈还是任务被中途停止/打断，结束后均准确恢复当前最新实时状态。
  - **App 内底部胶囊吸附（Perch）**：默认站在聊天页底部最上方可见胶囊（输入框 / 思考与权限条 / 排队条 / 虚拟屏条 / 告警与审批卡）的上沿靠左 1/4 处，随键盘同帧平滑抬升、跨条抛物线小跳、自动避让「回到底部」按钮、打开 `/` 或 `@` 面板时自动淡出让位，并为消息流底部预留高度不遮正文。
  - **Android 应用外桌面悬浮窗与「问一句」悬浮输入**：支持标准悬浮窗权限与无障碍免额外权限双通道；默认右侧 62% 处停靠、甩手左右贴边吸附、拖拽至底部中央「×」快速隐藏、空闲 10 秒原地淡化至 60% 省电；单击弹出「问一句」悬浮输入条（支持发往当前对话/并发新对话与停止），长按打开快捷菜单，并同步弹出手机操控审批气泡与后台回复提醒。
- **液态玻璃视觉、个性化定制、多端自适应与后台保活**
  - **Liquid Glass 光学、动态取色与多套图标**：适配 [DSH Go](https://github.com/ccch1mneyyy/dsh-go)（GNU AGPL-3.0）三栏雾面/液态玻璃架构、6 套 OKLCH 预设 + 8 色自定义色盘 + **随壁纸动态取色**、4 套 Android `activity-alias` 桌面应用图标、Impeller GLSL 折射色散滤镜与 60–120fps 水滴放大镜交互控件；无壁纸主页内置 `Prism Aurora` 流动地平线体积极光与半调点阵波浪背景（着色器移植自 [Obsidian Prism](https://github.com/RMvdesi/obsidian-prism)（GPL-3.0）与 [agy-claude-style](https://github.com/0DNANCY/agy-claude-style)（MIT））。
  - **中英双语、平板横屏分屏与精简模式**：支持中文 / English 实时切换；宽屏设备（`>= 840dp`）自动启用可折叠常驻左侧会话栏分屏布局；内置「精简模式」可按需隐藏可选功能入口。
  - **多工作区与手机存储挂载**：支持多工作区注册、置顶、分组、两步目录选择器，以及 Android 手机共享存储挂载（`PhoneStorage` + Appine Host-FUSE `/sdcard` 挂载 + 原生 `~/手机存储` 软链 + PRoot `/sdcard` 绑定 + ACP `session/new` `cwd` 精确绑定）。
  - **语音、分享卡与对话回放**：原生 Android `SpeechRecognizer` 语音转文字 + `TextToSpeech` 朗读；自动脱敏密钥/Token 的高分辨率 PNG 分享卡、Markdown 导出、JSON 回放包与内置回放器。
  - **后台保活与自更新**：Shizuku 深度保活 + 小米/华为/荣耀/OPPO/vivo/三星省电豁免与厂商自启动引导 + GitHub Releases APK 自更新。

## 仓库结构

```text
agy-go/
├── packages/acp_client/     # 纯 Dart Agent Client Protocol (ACP) JSON-RPC 2.0 客户端 + ChatTranscript 折叠器
├── packages/agy_remote/     # 传输层：Android 本机回环令牌桥接 + SSH exec `agy acp`（含指纹钉死）
├── app/                     # Flutter Android 应用（Riverpod 3 + Liquid Glass UI + 双形态像素桌宠 / Perch 吸附 + Kotlin Appine/原生/PRoot 运行时 / Shizuku 虚拟屏手机操控 / 悬浮窗 / 语音 / 保活更新）
├── third_party/appine/      # 固定提交的 Appine 上游 Git Submodule（v1.4.0 / ad9590ed，AGPL-3.0-or-later）
├── runtime/                 # Appine 无头适配层（appine/runner + 最小增量补丁 + build-appine.sh / upgrade-appine.sh）与 PRoot Ubuntu 24.04 构建脚本（build-rootfs.sh）
├── tooling/                 # Android APK 打包脚本（build-apk.sh）
├── docs/architecture.md     # 完整架构设计文档
├── THIRD_PARTY_NOTICES.md   # 第三方开源组件与版权声明
└── .github/workflows/ci.yml # Dart/Flutter/Rust(Appine)/Android Gradle 静态分析、单元测试与 APK 构建 CI
```

## 快速构建与验证

```bash
# 0. 初始化子模块（首次克隆或切换分支时）
git submodule update --init --recursive

# 1. Appine 最小内核补丁校验 + Host-FUSE 单元测试 + AArch64 ELF 端到端测试
bash runtime/build-appine.sh --host-test

# 2. 纯 Dart 协议与传输包测试
(cd packages/acp_client && dart pub get && dart analyze && dart test)
(cd packages/agy_remote && dart pub get && dart analyze && dart test)

# 3. Flutter 应用静态检查与测试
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
