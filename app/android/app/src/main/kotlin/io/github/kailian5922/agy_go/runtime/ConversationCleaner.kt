package io.github.kailian5922.agy_go.runtime

import android.content.Context
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Safely deletes conversations from on-device Antigravity CLI storage using the official
 * `agy conversations clean -y <ids...>` subcommand, and cleans up the known residual artifacts
 * documented in `google-antigravity/antigravity-cli#1984`:
 *  - `~/.gemini/antigravity-cli/brain/<id>/`
 *  - `<id>` entry in `~/.gemini/antigravity-cli/cache/conversation_metadata.json`
 *  - matching top-level field-1 protobuf map entries in `jetbox_summaries_proto.pb` and
 *    `agyhub_summaries_proto.pb` (so cleaned conversations do not resurrect on restart)
 */
object ConversationCleaner {

    private val SAFE_ID_REGEX = Regex("^[A-Za-z0-9_-]{8,128}$")

    data class CleanResult(
        val requested: Int,
        val cleanedIds: List<String>,
        val skippedNonEmpty: Int,
        val cliExitCode: Int,
        val output: String,
    )

    fun clean(
        context: Context,
        installer: AgyInstaller,
        authConfig: AgyAuthHelper.AuthConfig,
        useProot: Boolean,
        sessionIds: List<String>,
        onlyEmpty: Boolean,
    ): CleanResult {
        val validIds = sessionIds
            .map { it.trim() }
            .filter { SAFE_ID_REGEX.matches(it) }
            .distinct()
        if (validIds.isEmpty()) {
            return CleanResult(
                requested = 0,
                cleanedIds = emptyList(),
                skippedNonEmpty = 0,
                cliExitCode = 0,
                output = "",
            )
        }

        val cliDataDirs = listOf(
            File(installer.homeDir, ".gemini/antigravity-cli"),
            File(installer.homeDir, ".gemini/antigravity"),
        ).filter { it.isDirectory }

        val targetIds = if (onlyEmpty) {
            validIds.filter { id -> isSafeEmptyOnDisk(cliDataDirs, id) }
        } else {
            validIds
        }
        val skipped = validIds.size - targetIds.size
        if (targetIds.isEmpty()) {
            return CleanResult(
                requested = validIds.size,
                cleanedIds = emptyList(),
                skippedNonEmpty = skipped,
                cliExitCode = 0,
                output = "",
            )
        }

        // Run official `agy conversations clean -y <ids...>` in bounded batches.
        var lastExit = 0
        val outBuf = StringBuilder()
        val canRunCli = if (useProot) {
            installer.isProotAvailable()
        } else {
            installer.agyBinary.exists() && installer.agyBinary.canExecute()
        }
        if (canRunCli) {
            for (batch in targetIds.chunked(40)) {
                val (code, out) = runCliCleanBatch(
                    context = context,
                    installer = installer,
                    authConfig = authConfig,
                    useProot = useProot,
                    ids = batch,
                )
                lastExit = code
                if (out.isNotBlank()) {
                    if (outBuf.isNotEmpty()) outBuf.append('\n')
                    outBuf.append(out.trim())
                }
            }
        }

        // Clean up #1984 leftovers (brain/<id>, conversation_metadata.json, summary proto maps)
        // plus fallback removal of conversations/<id>.db if the CLI version lacked `conversations clean`.
        val targetSet = targetIds.toSet()
        for (dataDir in cliDataDirs) {
            for (id in targetIds) {
                runCatching { File(dataDir, "brain/$id").deleteRecursively() }
                runCatching { File(dataDir, "annotations/$id.pbtxt").delete() }
                runCatching { File(dataDir, "presence/$id.lock").delete() }
                if (lastExit != 0 || !canRunCli) {
                    runCatching { File(dataDir, "conversations/$id.db").delete() }
                    runCatching { File(dataDir, "conversations/$id.pb").delete() }
                }
            }
            pruneMetadataJson(File(dataDir, "cache/conversation_metadata.json"), targetSet)
            pruneSummaryProtoMap(File(dataDir, "jetbox_summaries_proto.pb"), targetSet)
            pruneSummaryProtoMap(File(dataDir, "agyhub_summaries_proto.pb"), targetSet)
        }

        return CleanResult(
            requested = validIds.size,
            cleanedIds = targetIds,
            skippedNonEmpty = skipped,
            cliExitCode = lastExit,
            output = outBuf.toString(),
        )
    }

    /**
     * Conservative on-disk guard: returns false if any real transcript, step output, or
     * non-empty message artifacts exist under `brain/<id>/`, preventing accidental deletion
     * of a conversation that actually contains user/agent messages.
     */
    internal fun isSafeEmptyOnDisk(dataDirs: List<File>, id: String): Boolean {
        for (dataDir in dataDirs) {
            val brain = File(dataDir, "brain/$id")
            if (!brain.isDirectory) continue
            val transcript = File(brain, ".system_generated/logs/transcript.jsonl")
            if (transcript.isFile && transcript.length() > 2L) return false
            val fullTranscript = File(brain, ".system_generated/logs/transcript_full.jsonl")
            if (fullTranscript.isFile && fullTranscript.length() > 2L) return false
            val stepsDir = File(brain, ".system_generated/steps")
            if (stepsDir.isDirectory && (stepsDir.list()?.isNotEmpty() == true)) return false
            val messagesDir = File(brain, ".system_generated/messages")
            if (messagesDir.isDirectory && (messagesDir.list()?.isNotEmpty() == true)) return false
        }
        return true
    }

    internal fun pruneMetadataJson(file: File, idsToRemove: Set<String>): Boolean {
        if (!file.isFile || idsToRemove.isEmpty()) return false
        return try {
            val json = JSONObject(file.readText(Charsets.UTF_8))
            var changed = false
            for (id in idsToRemove) {
                if (json.has(id)) {
                    json.remove(id)
                    changed = true
                }
            }
            if (changed) {
                writeBytesAtomic(file, json.toString(2).toByteArray(Charsets.UTF_8))
            }
            changed
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * Losslessly removes top-level protobuf field-1 length-delimited map entries whose
     * nested field-1 UTF-8 key matches one of [idsToRemove]. Returns null if the wire
     * stream is malformed so the caller leaves the original file untouched.
     */
    internal fun stripSummaryProtoBytes(raw: ByteArray, idsToRemove: Set<String>): ByteArray? {
        if (raw.isEmpty() || idsToRemove.isEmpty()) return null
        val out = ByteArrayOutputStream(raw.size)
        var pos = 0
        var removedAny = false

        while (pos < raw.size) {
            val recordStart = pos
            val tagPair = readVarint(raw, pos) ?: return null
            val tag = tagPair.first
            pos = tagPair.second
            val fieldNumber = (tag ushr 3).toInt()
            val wireType = (tag and 0x07L).toInt()

            val recordEnd: Int
            var matchedKey: String? = null
            when (wireType) {
                0 -> { // varint
                    val v = readVarint(raw, pos) ?: return null
                    recordEnd = v.second
                }
                1 -> { // 64-bit
                    if (pos + 8 > raw.size) return null
                    recordEnd = pos + 8
                }
                2 -> { // length-delimited
                    val lenPair = readVarint(raw, pos) ?: return null
                    val len = lenPair.first
                    if (len < 0L || len > Int.MAX_VALUE) return null
                    val bodyStart = lenPair.second
                    val bodyEnd = bodyStart + len.toInt()
                    if (bodyEnd < bodyStart || bodyEnd > raw.size) return null
                    recordEnd = bodyEnd
                    if (fieldNumber == 1) {
                        matchedKey = extractMapEntryStringKey(raw, bodyStart, bodyEnd)
                    }
                }
                5 -> { // 32-bit
                    if (pos + 4 > raw.size) return null
                    recordEnd = pos + 4
                }
                else -> return null
            }

            if (matchedKey != null && matchedKey in idsToRemove) {
                removedAny = true
            } else {
                out.write(raw, recordStart, recordEnd - recordStart)
            }
            pos = recordEnd
        }

        return if (removedAny) out.toByteArray() else null
    }

    private fun pruneSummaryProtoMap(file: File, idsToRemove: Set<String>): Boolean {
        if (!file.isFile || idsToRemove.isEmpty()) return false
        return try {
            val bytes = file.readBytes()
            val stripped = stripSummaryProtoBytes(bytes, idsToRemove) ?: return false
            writeBytesAtomic(file, stripped)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun extractMapEntryStringKey(buf: ByteArray, start: Int, end: Int): String? {
        var pos = start
        while (pos < end) {
            val tagPair = readVarint(buf, pos, end) ?: return null
            val tag = tagPair.first
            pos = tagPair.second
            val fieldNumber = (tag ushr 3).toInt()
            val wireType = (tag and 0x07L).toInt()
            when (wireType) {
                0 -> pos = readVarint(buf, pos, end)?.second ?: return null
                1 -> {
                    if (pos + 8 > end) return null
                    pos += 8
                }
                2 -> {
                    val lenPair = readVarint(buf, pos, end) ?: return null
                    val len = lenPair.first
                    if (len < 0L || len > Int.MAX_VALUE) return null
                    val s = lenPair.second
                    val e = s + len.toInt()
                    if (e < s || e > end) return null
                    if (fieldNumber == 1) {
                        return String(buf, s, len.toInt(), Charsets.UTF_8)
                    }
                    pos = e
                }
                5 -> {
                    if (pos + 4 > end) return null
                    pos += 4
                }
                else -> return null
            }
        }
        return null
    }

    private fun readVarint(buf: ByteArray, start: Int, limit: Int = buf.size): Pair<Long, Int>? {
        var result = 0L
        var shift = 0
        var pos = start
        while (pos < limit && shift < 64) {
            val b = buf[pos++].toInt() and 0xFF
            result = result or ((b and 0x7F).toLong() shl shift)
            if ((b and 0x80) == 0) {
                return result to pos
            }
            shift += 7
        }
        return null
    }

    private fun writeBytesAtomic(file: File, bytes: ByteArray) {
        val parent = file.parentFile ?: return
        parent.mkdirs()
        val tmp = File.createTempFile(".clean.", ".tmp", parent)
        try {
            tmp.writeBytes(bytes)
            if (!tmp.renameTo(file)) {
                tmp.copyTo(file, overwrite = true)
                tmp.delete()
            }
        } catch (t: Throwable) {
            tmp.delete()
            throw t
        }
    }

    private fun runCliCleanBatch(
        context: Context,
        installer: AgyInstaller,
        authConfig: AgyAuthHelper.AuthConfig,
        useProot: Boolean,
        ids: List<String>,
    ): Pair<Int, String> {
        val cmd = if (useProot) {
            AgyProcess.buildProotCommand(
                installer = installer,
                guestWorkDir = "/root/workspace",
                guestEnv = listOf(
                    "NO_BROWSER=1",
                    "GEMINI_FORCE_FILE_STORAGE=true",
                ),
                guestArgs = buildList {
                    add(installer.resolveProotAgyGuestPath())
                    add("conversations")
                    add("clean")
                    add("-y")
                    addAll(ids)
                },
            )
        } else {
            buildList {
                add(installer.agyBinary.absolutePath)
                add("conversations")
                add("clean")
                add("-y")
                addAll(ids)
            }
        }

        return try {
            val pb = ProcessBuilder(cmd).apply {
                directory(installer.workspaceDir)
                redirectErrorStream(true)
                val devNull = File("/dev/null")
                if (devNull.exists()) redirectInput(ProcessBuilder.Redirect.from(devNull))
                val env = environment()
                env["HOME"] = installer.homeDir.absolutePath
                env["USER"] = "agy"
                env["SHELL"] = if (useProot) "/bin/sh" else "/system/bin/sh"
                env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
                env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
                env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
                env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
                env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                env["GEMINI_FORCE_FILE_STORAGE"] = "true"
                env["NO_BROWSER"] = "1"
                val currentPath = env["PATH"] ?: "/system/bin:/system/xbin"
                env["PATH"] = "${installer.binDir.absolutePath}:$currentPath"
                if (useProot) {
                    AgyProcess.applyProotHostEnvironment(context, installer, env)
                }
                for ((k, v) in AgyAuthHelper.environmentOverrides(authConfig)) {
                    env[k] = v
                }
            }
            val proc = pb.start()
            val out = proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val finished = proc.waitFor(25, TimeUnit.SECONDS)
            if (!finished) {
                proc.destroyForcibly()
                return -1 to "agy conversations clean 超时"
            }
            proc.exitValue() to AgyAuthHelper.redactLine(out, authConfig.apiKey)
        } catch (t: Throwable) {
            -1 to (t.message ?: t.javaClass.simpleName)
        }
    }
}
