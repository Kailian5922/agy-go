package io.github.kailian5922.agy_go.runtime

import io.github.kailian5922.agy_go.storage.SafMountStore
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Paths

/**
 * Maintains managed workspace context instructions (`GEMINI.md` / `AGENTS.md`) inside the
 * on-device runtime home directory so `agy` immediately knows about the active runtime engine
 * (Appine Debian 13 / PRoot Ubuntu / Native Bionic), mounted Android storage paths, workspaces,
 * and optional MCP phone control.
 *
 * Uses block markers (`<!-- agy-go:managed:start` ... `<!-- agy-go:managed:end -->`) so switching
 * engines updates ONLY the environment section while preserving any custom user memory written
 * above or below it.
 */
object GuestWorkspaceSetup {
    private const val MARKER_LEGACY = "<!-- agy-go:managed"
    private const val MARKER_START_PREFIX = "<!-- agy-go:managed:start"
    private const val MARKER_START =
        "<!-- agy-go:managed:start — AGY Go 会随运行引擎自动同步本区块；区块外可自由追加个人记忆与规则 -->"
    private const val MARKER_END = "<!-- agy-go:managed:end -->"
    private const val MANAGED_HEADING = "# 运行环境（AGY Go Android）"
    private const val PHONE_HEADING = "## 手机操控（MCP `phone`）"

    fun writeInstructions(
        homeDir: File,
        workspaceDir: File,
        useProot: Boolean,
        phoneStorageMounted: Boolean,
        phoneControlEnabled: Boolean,
    ) = writeInstructions(
        homeDir = homeDir,
        workspaceDir = workspaceDir,
        backend = if (useProot) RuntimeBackend.PROOT else RuntimeBackend.NATIVE_BIONIC,
        phoneStorageMounted = phoneStorageMounted,
        phoneControlEnabled = phoneControlEnabled,
    )

    fun writeInstructions(
        homeDir: File,
        workspaceDir: File,
        backend: RuntimeBackend,
        phoneStorageMounted: Boolean,
        phoneControlEnabled: Boolean,
        safMounts: List<SafMountStore.SafMount> = emptyList(),
    ) {
        val envDesc = when (backend) {
            RuntimeBackend.APPINE -> "Debian 13 (trixie) Linux 环境（Appine 用户态内核 + ARM64 DBT，免 Root）"
            RuntimeBackend.PROOT -> "Ubuntu 24.04 Linux 环境（PRoot，免 Root）"
            RuntimeBackend.NATIVE_BIONIC -> "Android 原生 Bionic 运行环境（免 Root、免 PRoot）"
        }
        val storageRoot = if (backend.isLinuxContainer) PhoneStorage.GUEST_PATH else PhoneStorage.hostRoot()

        val storageBlock = if (phoneStorageMounted) {
            """
            |- 手机共享存储访问权限已开启（根目录 `$storageRoot`）：仅当用户将其子目录设为当前会话工作区或明确点名路径时才读写，修改/删除已有用户文件前请先说明并等待确认。
            """.trimMargin()
        } else {
            """
            |- 手机共享存储（相册、下载、文档）当前未挂载；如果任务需要读写手机文件，请提示用户前往「设置 › 手机存储挂载」开启「允许 agy 访问手机文件」。
            """.trimMargin()
        }

        val safBlock = if (backend == RuntimeBackend.APPINE && safMounts.isNotEmpty()) {
            val summary = safMounts.joinToString("、") {
                val ro = if (it.readOnly) "（只读）" else ""
                "`${it.guestPath}`（${it.displayName}$ro）"
            }
            "\n- 外部应用目录（Android SAF 零拷贝直挂，根目录 `${SafMountStore.GUEST_ROOT}`）：$summary；仅当设为当前会话工作区或用户明确点名路径时读写。"
        } else {
            ""
        }

        val toolEnvBlock = when (backend) {
            RuntimeBackend.APPINE -> """
            |- 当前处于 Appine Debian 13 (`trixie`) Linux 容器中，具备完整 GNU `bash`、glibc 2.41 与 `apt` 包管理（已预置 DNS `127.0.0.53`、系统 CA 证书与宿主机实时 FUSE 目录挂载），可按需安装 `git`、`python3`、`nodejs`/`npm`、`curl`、`ripgrep` 等工具。
            """.trimMargin()
            RuntimeBackend.PROOT -> """
            |- 当前处于 Ubuntu 24.04 PRoot Linux 容器中，具备完整 GNU `bash` 与 `apt` 包管理（已预置 `APT::Sandbox::User "root"` 与系统 CA 证书），可按需安装 `git`、`python3`、`nodejs`/`npm`、`curl`、`ripgrep` 等工具。
            """.trimMargin()
            RuntimeBackend.NATIVE_BIONIC -> """
            |- 本机原生 Bionic 环境的终端命令通过 `PATH` 中的 `bash` 兼容垫片转交给 `/system/bin/sh`（Android mksh + toybox，支持 `ls`/`cat`/`cp`/`mv`/`rm`/`mkdir`/`find`/`grep`/`sed`/`head`/`tail`/`wc`/`tar`/`gzip`/`chmod`/`stat`/`sha256sum` 等标准 POSIX 命令），未预装 `git`/`python3`/`node`/`jq`/`rg`/`curl`；请使用标准 POSIX sh 语法。
            """.trimMargin()
        }

        val phoneControlBlock = if (phoneControlEnabled) {
            """
            |
            |$PHONE_HEADING
            |- 当前会话已挂载本机 `phone` MCP 服务（双后端：Shizuku Ruto 引擎优先，无障碍服务自动兜底），支持读屏、截图、点击/双击/长按/平滑滑动、中文输入/清空、按键与按应用名模糊启动；所有敏感动作受本机 SafetyGate 审批保护。
            |- 后台虚拟屏能力（需 Shizuku 就绪）：需要不打扰用户当前前台操作时，可先调用 `phone_create_display` 创建独立虚拟屏，后续在 `phone_launch_app` / `phone_screenshot` / `phone_tap` / `phone_swipe` / `phone_input_text` 中传入 `displayId`（支持 `normalized: true` 使用 0..1000 归一化坐标），任务完成后调用 `phone_release_display` 释放。
            |- 交付文件卡片：编译完 APK、生成 PDF / 图片 / CSV / ZIP / HTML 等需要交给用户的文件后，调用 `phone_deliver_file`（传入文件路径与简短说明），聊天界面会自动渲染交付卡片，方便用户一键预览、保存至下载目录、系统分享或安装 APK。
            """.trimMargin()
        } else {
            ""
        }

        val managedBlock = """
            |$MARKER_START
            |$MANAGED_HEADING
            |
            |- 当前运行在 $envDesc 中，由 AGY Go 通过官方 `agy acp` 协议驱动。
            |- 工作区隔离规则：只将当前 ACP 会话指定的 `cwd`（以及本会话显式附加的目录）视为唯一工作区，不要主动读取或列出应用私有目录（如 `files/home/workspace`）或其他无关目录。
            |$storageBlock$safBlock${if (toolEnvBlock.isNotEmpty()) "\n$toolEnvBlock" else ""}
            |- 手机屏幕较窄：回复尽量清晰精炼，代码块避免过宽行；使用与用户相同的语言回复。$phoneControlBlock
            |$MARKER_END
            |
        """.trimMargin()

        for (target in listOf(
            File(homeDir, ".gemini/GEMINI.md"),
            File(homeDir, "AGENTS.md"),
        )) {
            writeManagedBlockIfAllowed(target, managedBlock)
        }

        writeManagedSkillIfAllowed(
            File(homeDir, ".gemini/skills/agy-visual-cards/SKILL.md"),
            VISUAL_CARDS_SKILL_MD,
        )
    }

    /**
     * Migrates and mirrors downloaded official CLI plugin binaries (such as `gdrive`, `gmail`,
     * `gdocs`, `gsheets`, `gslides`, `gcalendar`) between `.gemini/antigravity` and
     * `.gemini/antigravity-cli` (where `agy` CLI sets `ANTIGRAVITY_APP_DATA_DIR`), and mirrors
     * `bin/<tool>` shims across both directories so chat sessions never hit `curl: not found`.
     */
    fun syncCliPluginBinaries(homeDir: File) {
        runCatching {
            val legacyRoot = File(homeDir, ".gemini/antigravity")
            val cliRoot = File(homeDir, ".gemini/antigravity-cli")
            val legacyPluginData = File(legacyRoot, "plugin_data")
            val cliPluginData = File(cliRoot, "plugin_data")

            // 1. Migrate real binaries from `.gemini/antigravity/plugin_data/<p>/bin/` to
            //    `.gemini/antigravity-cli/plugin_data/<p>/bin/` and leave a relative symlink behind.
            legacyPluginData.listFiles()?.filter { it.isDirectory }?.forEach { pluginDir ->
                val pluginName = pluginDir.name
                val legacyBinDir = File(pluginDir, "bin")
                legacyBinDir.listFiles()?.forEach { legacyBin ->
                    val legacyPath = legacyBin.toPath()
                    if (Files.isSymbolicLink(legacyPath) || !legacyBin.isFile || legacyBin.length() <= 1024L) {
                        return@forEach
                    }
                    val cliBin = File(cliPluginData, "$pluginName/bin/${legacyBin.name}")
                    val cliPath = cliBin.toPath()
                    if (!Files.exists(cliPath, LinkOption.NOFOLLOW_LINKS)) {
                        cliBin.parentFile?.mkdirs()
                        if (!legacyBin.renameTo(cliBin)) {
                            legacyBin.copyTo(cliBin, overwrite = true)
                            legacyBin.delete()
                        }
                    } else if (Files.isSymbolicLink(cliPath) || (cliBin.isFile && cliBin.length() <= 1024L)) {
                        Files.deleteIfExists(cliPath)
                        if (!legacyBin.renameTo(cliBin)) {
                            legacyBin.copyTo(cliBin, overwrite = true)
                            legacyBin.delete()
                        }
                    }
                    if (cliBin.isFile && cliBin.length() > 1024L) {
                        cliBin.setExecutable(true, false)
                        ensureRelativeSymlink(
                            linkFile = legacyBin,
                            target = "../../../../antigravity-cli/plugin_data/$pluginName/bin/${legacyBin.name}",
                        )
                    }
                }
            }

            // 2. Ensure all binaries in `.gemini/antigravity-cli/plugin_data/<p>/bin/` are
            //    executable and mirrored via relative symlink into `.gemini/antigravity`.
            cliPluginData.listFiles()?.filter { it.isDirectory }?.forEach { pluginDir ->
                val pluginName = pluginDir.name
                val cliBinDir = File(pluginDir, "bin")
                cliBinDir.listFiles()?.forEach { cliBin ->
                    val cliPath = cliBin.toPath()
                    if (Files.isSymbolicLink(cliPath) || !cliBin.isFile || cliBin.length() <= 1024L) {
                        return@forEach
                    }
                    cliBin.setExecutable(true, false)
                    val legacyBin = File(legacyPluginData, "$pluginName/bin/${cliBin.name}")
                    ensureRelativeSymlink(
                        linkFile = legacyBin,
                        target = "../../../../antigravity-cli/plugin_data/$pluginName/bin/${cliBin.name}",
                    )
                }
            }

            // 3. Mirror `bin/<tool>` launcher shims in both directions.
            mirrorBinShims(File(legacyRoot, "bin"), File(cliRoot, "bin"))
            mirrorBinShims(File(cliRoot, "bin"), File(legacyRoot, "bin"))

            // 4. Mirror `plugin_data/<p>/token.json` across both roots (newest non-empty wins)
            //    so CLI tools like `gmail`/`gdrive`/`gcalendar` work consistently whether invoked
            //    with or without `ANTIGRAVITY_APP_DATA_DIR`.
            mirrorPluginTokenFiles(legacyPluginData, cliPluginData)
        }
    }

    private fun mirrorPluginTokenFiles(legacyPluginData: File, cliPluginData: File) {
        val pluginNames = LinkedHashSet<String>()
        legacyPluginData.listFiles()?.filter { it.isDirectory }?.forEach { pluginNames.add(it.name) }
        cliPluginData.listFiles()?.filter { it.isDirectory }?.forEach { pluginNames.add(it.name) }
        for (pluginName in pluginNames) {
            runCatching {
                val legacyToken = File(legacyPluginData, "$pluginName/token.json")
                val cliToken = File(cliPluginData, "$pluginName/token.json")
                val legacyValid = legacyToken.isFile && legacyToken.length() > 10L
                val cliValid = cliToken.isFile && cliToken.length() > 10L
                val (src, dst) = when {
                    legacyValid && !cliValid -> legacyToken to cliToken
                    cliValid && !legacyValid -> cliToken to legacyToken
                    legacyValid && cliValid -> {
                        if (legacyToken.lastModified() == cliToken.lastModified() &&
                            legacyToken.length() == cliToken.length()
                        ) {
                            return@runCatching
                        }
                        if (cliToken.lastModified() > legacyToken.lastModified()) {
                            cliToken to legacyToken
                        } else if (legacyToken.lastModified() > cliToken.lastModified()) {
                            legacyToken to cliToken
                        } else {
                            return@runCatching
                        }
                    }
                    else -> return@runCatching
                }
                dst.parentFile?.mkdirs()
                val tmp = File(dst.parentFile, ".token.json.tmp.${System.nanoTime()}")
                try {
                    src.copyTo(tmp, overwrite = true)
                    tmp.setReadable(false, false)
                    tmp.setReadable(true, true)
                    tmp.setWritable(false, false)
                    tmp.setWritable(true, true)
                    if (!tmp.renameTo(dst)) {
                        tmp.copyTo(dst, overwrite = true)
                        dst.setReadable(false, false)
                        dst.setReadable(true, true)
                        dst.setWritable(false, false)
                        dst.setWritable(true, true)
                        tmp.delete()
                    }
                    dst.setLastModified(src.lastModified())
                } catch (_: Throwable) {
                    tmp.delete()
                }
            }
        }
    }

    private fun mirrorBinShims(srcBinDir: File, dstBinDir: File) {
        srcBinDir.listFiles()?.forEach { src ->
            runCatching {
                val srcPath = src.toPath()
                if (!Files.isSymbolicLink(srcPath)) return@runCatching
                val target = Files.readSymbolicLink(srcPath).toString()
                val dst = File(dstBinDir, src.name)
                if (!Files.exists(dst.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                    ensureRelativeSymlink(dst, target)
                }
            }
        }
    }

    private fun ensureRelativeSymlink(linkFile: File, target: String) {
        runCatching {
            linkFile.parentFile?.mkdirs()
            val p = linkFile.toPath()
            if (Files.isSymbolicLink(p)) {
                if (Files.readSymbolicLink(p).toString() == target) return
                Files.deleteIfExists(p)
            } else if (Files.exists(p, LinkOption.NOFOLLOW_LINKS)) {
                return
            }
            Files.createSymbolicLink(p, Paths.get(target))
        }
    }

    internal fun mergeManagedDocument(existing: String, managedBlock: String): String? {
        val blockClean = managedBlock.trimEnd()

        // 1. Modern block-delimited managed section: replace ONLY the managed block,
        //    preserving any user-authored memory above and below it.
        val startIdx = existing.indexOf(MARKER_START_PREFIX)
        if (startIdx >= 0) {
            val endIdx = existing.indexOf(MARKER_END, startIdx)
            if (endIdx >= 0) {
                val before = existing.substring(0, startIdx)
                val after = existing.substring(endIdx + MARKER_END.length)
                val merged = buildString {
                    append(before)
                    append(blockClean)
                    if (after.isEmpty()) {
                        append('\n')
                    } else {
                        append(after)
                    }
                }
                return merged
            }
        }

        // 2. Legacy single-line `<!-- agy-go:managed` file: upgrade to block-delimited format
        //    while preserving any custom Markdown sections appended below AGY Go's block.
        val trimmedStart = existing.trimStart()
        if (trimmedStart.startsWith(MARKER_LEGACY)) {
            val userTail = extractUserTailAfterLegacyManagedBlock(trimmedStart)
            return if (userTail.isEmpty()) {
                "$blockClean\n"
            } else {
                "$blockClean\n\n$userTail"
            }
        }

        // 3. Previously auto-generated AGY Go environment block whose top comment line was
        //    edited/removed: refresh ONLY that AGY Go environment block, keeping user content.
        val headingIdx = existing.indexOf(MANAGED_HEADING)
        if (headingIdx >= 0) {
            val slice = existing.substring(headingIdx)
            val firstLines = slice.lineSequence().take(6).joinToString("\n")
            if (firstLines.contains("由 AGY Go 通过官方") && firstLines.contains("当前运行在")) {
                val before = existing.substring(0, headingIdx)
                val userTail = extractUserTailAfterLegacyManagedBlock(slice)
                return buildString {
                    append(before)
                    append(blockClean)
                    if (userTail.isEmpty()) {
                        append('\n')
                    } else {
                        append("\n\n")
                        append(userTail)
                    }
                }
            }
        }

        // Purely user-authored file: do not touch.
        return null
    }

    private fun extractUserTailAfterLegacyManagedBlock(section: String): String {
        val lines = section.lines()
        val headingPattern = Regex("^#{1,3}\\s+")
        for (i in lines.indices) {
            val trimmed = lines[i].trim()
            if (!headingPattern.containsMatchIn(trimmed)) continue
            if (trimmed == MANAGED_HEADING || trimmed == PHONE_HEADING) continue
            return lines.subList(i, lines.size).joinToString("\n").trimStart('\n')
        }
        return ""
    }

    private const val VISUAL_CARDS_SKILL_MD =
        """<!-- agy-go:managed — 删除此行后，AGY Go 将不再自动更新本文件 -->
---
name: agy-visual-cards
description: Render rich interactive charts (line, bar, pie, donut, radar, scatter, gantt, heatmap), live formula calculators, checklists, countdown timers, quizzes, forms, and HTML mini-apps natively inside AGY Go chat replies. Use whenever visual data, interactive widgets, or step-by-step checklists improve clarity.
---
# AGY Go Interactive Visual Cards

Emit a fenced `agy-card` JSON block anywhere in your reply to render a native interactive widget:

## 1. Charts (`type: "chart"`)
Supported `chartType`: `"line"`, `"bar"`, `"pie"`, `"donut"`, `"radar"`, `"scatter"`, `"gantt"`, `"heatmap"`.
```agy-card
{"type":"chart","chartType":"bar","title":"Monthly Downloads","labels":["Oct","Nov","Dec"],"series":[{"name":"Android","data":[120,260,410]}]}
```

## 2. Live Formula Calculator (`type: "calculator"`)
```agy-card
{"type":"calculator","title":"API Cost Estimator","inputs":[{"id":"tokens","label":"Million Tokens","min":1,"max":100,"value":10,"unit":"M"},{"id":"price","label":"Price/M","min":0.1,"max":15,"value":1.25,"unit":"$"}],"outputs":[{"label":"Total","expr":"tokens * price","unit":"$","decimals":2}]}
```

## 3. Checklist (`type: "checklist"`)
```agy-card
{"type":"checklist","title":"Release Checklist","items":[{"text":"Run flutter test","done":true},{"text":"Build arm64 APK","done":false}]}
```

## 4. Countdown Timer (`type: "timer"`)
```agy-card
{"type":"timer","title":"Focus Session","minutes":25}
```

## 5. Quiz (`type: "quiz"`) & Form (`type: "form"`) & HTML Mini-App (`type: "html_app"`)
- Quiz: `{"type":"quiz","title":"...","questions":[{"prompt":"...","options":["A","B"],"answerIndex":0,"explanation":"..."}]}`
- Form: `{"type":"form","title":"...","fields":[{"id":"env","label":"Target","type":"select","options":["Appine","PRoot"]}],"submitLabel":"填入对话"}`
- HTML Mini-App: `{"type":"html_app","title":"...","description":"...","html":"<!doctype html>..."}`
"""

    private fun writeManagedBlockIfAllowed(file: File, managedBlock: String) {
        try {
            val nextContent = if (file.exists()) {
                val existing = file.readText()
                val merged = mergeManagedDocument(existing, managedBlock) ?: return
                if (merged == existing) return
                merged
            } else {
                managedBlock
            }
            writeAtomic(file, nextContent)
        } catch (_: Exception) {
            // Non-fatal: never block engine launch.
        }
    }

    private fun writeManagedSkillIfAllowed(file: File, content: String) {
        try {
            if (file.exists()) {
                val existing = file.readText()
                if (!existing.startsWith(MARKER_LEGACY)) return
                if (existing == content) return
            }
            writeAtomic(file, content)
        } catch (_: Exception) {
            // Non-fatal: never block engine launch.
        }
    }

    private fun writeAtomic(file: File, content: String) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, ".${file.name}.tmp")
        tmp.writeText(content)
        if (!tmp.renameTo(file)) {
            file.writeText(content)
            tmp.delete()
        }
    }
}
