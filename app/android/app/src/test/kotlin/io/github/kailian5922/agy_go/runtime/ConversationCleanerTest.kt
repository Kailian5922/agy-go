package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files

class ConversationCleanerTest {

    private fun writeVarint(out: ByteArrayOutputStream, value: Long) {
        var v = value
        while ((v and 0x7FL.inv()) != 0L) {
            out.write(((v and 0x7FL) or 0x80L).toInt())
            v = v ushr 7
        }
        out.write((v and 0x7FL).toInt())
    }

    private fun encodeMapEntry(key: String, payloadBytes: ByteArray): ByteArray {
        val inner = ByteArrayOutputStream()
        val keyBytes = key.toByteArray(Charsets.UTF_8)
        // field 1 (string key), wire type 2 => 0x0A
        inner.write(0x0A)
        writeVarint(inner, keyBytes.size.toLong())
        inner.write(keyBytes)
        // field 2 (bytes/message value), wire type 2 => 0x12
        inner.write(0x12)
        writeVarint(inner, payloadBytes.size.toLong())
        inner.write(payloadBytes)

        val innerBytes = inner.toByteArray()
        val outer = ByteArrayOutputStream()
        // top-level field 1 (map entry), wire type 2 => 0x0A
        outer.write(0x0A)
        writeVarint(outer, innerBytes.size.toLong())
        outer.write(innerBytes)
        return outer.toByteArray()
    }

    private fun encodeMapEntry(key: String, payloadText: String): ByteArray =
        encodeMapEntry(key, payloadText.toByteArray(Charsets.UTF_8))

    private fun encodeSummaryPayload(
        title: String? = null,
        stepCount: Int? = null,
        hasUserInputTime: Boolean = false,
    ): ByteArray {
        val out = ByteArrayOutputStream()
        if (title != null) {
            val bytes = title.toByteArray(Charsets.UTF_8)
            // field 1 (summary string), wire type 2 => 0x0A
            out.write(0x0A)
            writeVarint(out, bytes.size.toLong())
            out.write(bytes)
        }
        if (stepCount != null) {
            // field 2 (step_count uint32), wire type 0 => 0x10
            out.write(0x10)
            writeVarint(out, stepCount.toLong())
        }
        if (hasUserInputTime) {
            // field 10 (last_user_input_time Timestamp), wire type 2 => (10 << 3) | 2 = 0x52
            val ts = ByteArrayOutputStream()
            ts.write(0x08) // seconds = field 1 varint
            writeVarint(ts, 1_796_250_000L)
            val tsBytes = ts.toByteArray()
            out.write(0x52)
            writeVarint(out, tsBytes.size.toLong())
            out.write(tsBytes)
        }
        return out.toByteArray()
    }

    @Test
    fun stripSummaryProtoBytes_removesExactDeletedEntriesAndPreservesOthersVerbatim() {
        val keep1 = encodeMapEntry("keep-conv-1111", "Real Conversation One")
        val drop1 = encodeMapEntry("empty-conv-2222", "Untitled Conversation")
        val keep2 = encodeMapEntry("keep-conv-3333", "Real Conversation Two")
        val combined = keep1 + drop1 + keep2

        val stripped = ConversationCleaner.stripSummaryProtoBytes(
            combined,
            setOf("empty-conv-2222"),
        )
        assertNotNull(stripped)
        assertArrayEquals(keep1 + keep2, stripped)

        // When no IDs match, returns null (caller does not rewrite file).
        assertNull(
            ConversationCleaner.stripSummaryProtoBytes(combined, setOf("nonexistent-id")),
        )
    }

    @Test
    fun stripSummaryProtoBytes_returnsNullOnCorruptWireStream() {
        val corrupt = byteArrayOf(0x0A, 0x7F, 0x01) // truncated length-delimited record
        assertNull(ConversationCleaner.stripSummaryProtoBytes(corrupt, setOf("anything")))
    }

    @Test
    fun parseCliConversationsList_parsesUntitledNamedAndActiveRows() {
        val sample = """
            ID                                    SIZE      MODIFIED          STATUS  TITLE
            0f6f107f-c720-4c9a-8e12-7d4b1f9a2c08  21.6 MB   2026-11-20 14:32  idle    Workspace File Summary And Purpose
            11111111-2222-3333-4444-555555555555  16.0 KB   2026-12-03 14:50  idle    (untitled)
            aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee  24.0 KB   2026-12-03 14:55  active  (untitled)
        """.trimIndent()

        val parsed = ConversationCleaner.parseCliConversationsList(sample)
        assertEquals(3, parsed.size)
        assertEquals("0f6f107f-c720-4c9a-8e12-7d4b1f9a2c08", parsed[0].id)
        assertEquals("Workspace File Summary And Purpose", parsed[0].title)
        assertFalse(parsed[0].active)

        assertEquals("11111111-2222-3333-4444-555555555555", parsed[1].id)
        assertEquals("(untitled)", parsed[1].title)
        assertFalse(parsed[1].active)

        assertEquals("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", parsed[2].id)
        assertTrue(parsed[2].active)
    }

    @Test
    fun extractSummaryProtoEntries_parsesTitleStepCountAndUserInputTimestamp() {
        val raw = encodeMapEntry(
            "empty-draft-1111",
            encodeSummaryPayload(title = "Untitled Conversation", stepCount = 2, hasUserInputTime = false),
        ) + encodeMapEntry(
            "real-chat-2222",
            encodeSummaryPayload(title = "Workspace File Summary And Purpose", stepCount = 12, hasUserInputTime = true),
        ) + encodeMapEntry(
            "untitled-prompted-3333",
            encodeSummaryPayload(title = "", stepCount = 1, hasUserInputTime = true),
        )

        val entries = ConversationCleaner.extractSummaryProtoEntries(raw)
        assertEquals(3, entries.size)

        val emptyRec = entries["empty-draft-1111"]!!
        assertEquals("Untitled Conversation", emptyRec.title)
        assertEquals(2, emptyRec.stepCount)
        assertFalse(emptyRec.hasUserInput)

        val realRec = entries["real-chat-2222"]!!
        assertEquals("Workspace File Summary And Purpose", realRec.title)
        assertEquals(12, realRec.stepCount)
        assertTrue(realRec.hasUserInput)

        val promptedRec = entries["untitled-prompted-3333"]!!
        assertEquals("", promptedRec.title)
        assertEquals(1, promptedRec.stepCount)
        assertTrue(promptedRec.hasUserInput)
    }

    @Test
    fun transcriptHasRealMessages_ignoresMetadataOnlyLinesAndProtectsRealTurns() {
        val root = Files.createTempDirectory("agy-transcript-test").toFile()
        try {
            val configOnly = File(root, "config_only.jsonl")
            configOnly.writeText(
                """
                {"step_index":0,"type":"USER_SETTINGS_CHANGE","content":"Gemini 4 Neon High"}
                {"step_index":1,"type":"CONVERSATION_HISTORY","content":""}
                """.trimIndent() + "\n",
            )
            assertFalse(ConversationCleaner.transcriptHasRealMessages(configOnly))

            val realTurn = File(root, "real_turn.jsonl")
            realTurn.writeText(
                """
                {"step_index":0,"type":"USER_SETTINGS_CHANGE","content":"Gemini 4 Neon High"}
                {"step_index":1,"type":"USER_INPUT","content":"hello"}
                """.trimIndent() + "\n",
            )
            assertTrue(ConversationCleaner.transcriptHasRealMessages(realTurn))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun discoverEmptyIds_findsDiskOnlyEmptyConversationsAndProtectsRealAndSubagentSessions() {
        val root = Files.createTempDirectory("agy-discover-test").toFile()
        try {
            val convDir = File(root, "conversations").apply { mkdirs() }
            val cacheDir = File(root, "cache").apply { mkdirs() }

            // 1. Empty disk-only conversation (only in conversations/*.db + conversation_summaries.db)
            val emptyDbId = "empty-disk-0001"
            File(convDir, "$emptyDbId.db").writeBytes(ByteArray(1024))

            // 2. Empty draft that had model/effort config applied (stepCount=2, no user input, config-only transcript)
            val emptyConfigDraftId = "empty-cfg-0002"
            File(convDir, "$emptyConfigDraftId.db").writeBytes(ByteArray(1024))
            val cfgTranscript = File(root, "brain/$emptyConfigDraftId/.system_generated/logs/transcript.jsonl")
            cfgTranscript.parentFile?.mkdirs()
            cfgTranscript.writeText("{\"type\":\"USER_SETTINGS_CHANGE\",\"content\":\"Gemini 4\"}\n")

            // 3. Real titled conversation (must be protected)
            val titledId = "real-titled-0003"
            File(convDir, "$titledId.db").writeBytes(ByteArray(4096))

            // 4. Untitled subagent with parentConversationId (must be protected)
            val subagentId = "subagent-0004"
            File(convDir, "$subagentId.db").writeBytes(ByteArray(4096))

            // 5. Untitled conversation with user input timestamp in proto summary (must be protected)
            val untitledPromptedId = "prompted-0005"
            File(convDir, "$untitledPromptedId.db").writeBytes(ByteArray(2048))

            // 6. Active untitled conversation in CLI list (must be protected)
            val activeUntitledId = "active-0006"
            File(convDir, "$activeUntitledId.db").writeBytes(ByteArray(1024))

            // 7. Untitled conversation whose SQLite DB has executed turn / planner response (must be protected)
            val sqliteContentId = "sqlite-turn-0007"
            File(convDir, "$sqliteContentId.db").writeBytes(ByteArray(8192))

            // 8. Empty orphan only present in cache/conversation_metadata.json
            val metaOrphanId = "meta-orphan-0008"
            File(cacheDir, "conversation_metadata.json").writeText(
                """{"$metaOrphanId":{"title":"Untitled Conversation","stepCount":0}}""",
            )

            // Proto summary file covering emptyConfigDraftId, untitledPromptedId, titledId
            val protoBytes = encodeMapEntry(
                emptyConfigDraftId,
                encodeSummaryPayload(title = "Untitled Conversation", stepCount = 2, hasUserInputTime = false),
            ) + encodeMapEntry(
                untitledPromptedId,
                encodeSummaryPayload(title = "", stepCount = 1, hasUserInputTime = true),
            ) + encodeMapEntry(
                titledId,
                encodeSummaryPayload(title = "Workspace File Summary And Purpose", stepCount = 10, hasUserInputTime = true),
            )
            File(root, "agyhub_summaries_proto.pb").writeBytes(protoBytes)

            val sqliteSummaries = mapOf(
                emptyDbId to ConversationCleaner.SummaryRecord(title = "Untitled Conversation"),
                titledId to ConversationCleaner.SummaryRecord(title = "Workspace File Summary And Purpose"),
                subagentId to ConversationCleaner.SummaryRecord(
                    title = "(untitled)",
                    parentConversationId = titledId,
                ),
            )

            val cliListed = listOf(
                ConversationCleaner.CliListedConversation(emptyDbId, 16_384, active = false, title = "(untitled)"),
                ConversationCleaner.CliListedConversation(activeUntitledId, 16_384, active = true, title = "(untitled)"),
                ConversationCleaner.CliListedConversation(titledId, 1_048_576, active = false, title = "Workspace File Summary And Purpose"),
            )

            val scan = ConversationCleaner.discoverEmptyIds(
                dataDirs = listOf(root),
                cliListed = cliListed,
                sqliteSummaries = sqliteSummaries,
                sqliteContentChecker = { dbFile -> dbFile.name == "$sqliteContentId.db" },
            )

            assertEquals(
                setOf(emptyDbId, emptyConfigDraftId, metaOrphanId),
                scan.emptyIds.toSet(),
            )
            assertEquals(8, scan.totalDiscovered)
            assertEquals(5, scan.skippedNonEmpty)
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun isSafeEmptyOnDisk_protectsConversationsWithTranscriptOrSteps() {
        val root = Files.createTempDirectory("agy-clean-test").toFile()
        try {
            val emptyId = "empty-conv-0001"
            File(root, "brain/$emptyId/.user_uploaded").mkdirs()
            File(root, "brain/$emptyId/scratch").mkdirs()
            assertTrue(ConversationCleaner.isSafeEmptyOnDisk(listOf(root), emptyId))

            val realId = "real-conv-0002"
            val transcript = File(root, "brain/$realId/.system_generated/logs/transcript.jsonl")
            transcript.parentFile?.mkdirs()
            transcript.writeText("{\"role\":\"user\",\"text\":\"hello\"}\n")
            assertFalse(ConversationCleaner.isSafeEmptyOnDisk(listOf(root), realId))

            val stepsId = "steps-conv-0003"
            val stepFile = File(root, "brain/$stepsId/.system_generated/steps/1/output.txt")
            stepFile.parentFile?.mkdirs()
            stepFile.writeText("ok")
            assertFalse(ConversationCleaner.isSafeEmptyOnDisk(listOf(root), stepsId))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun hasOAuthCredentials_detectsTokenFilesAccurately() {
        val home = Files.createTempDirectory("agy-auth-test").toFile()
        try {
            assertFalse(AgyAuthHelper.hasOAuthCredentials(home))
            val token = File(home, ".gemini/antigravity-cli/antigravity-oauth-token")
            token.parentFile?.mkdirs()
            token.writeText("{\"access_token\":\"ya29.fake-token-1234567890\"}")
            assertTrue(AgyAuthHelper.hasOAuthCredentials(home))
        } finally {
            home.deleteRecursively()
        }
    }
}
