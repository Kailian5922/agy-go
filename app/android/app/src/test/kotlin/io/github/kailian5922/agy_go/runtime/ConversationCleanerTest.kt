package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertArrayEquals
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

    private fun encodeMapEntry(key: String, payloadText: String): ByteArray {
        val inner = ByteArrayOutputStream()
        val keyBytes = key.toByteArray(Charsets.UTF_8)
        val valBytes = payloadText.toByteArray(Charsets.UTF_8)
        // field 1 (string key), wire type 2 => 0x0A
        inner.write(0x0A)
        writeVarint(inner, keyBytes.size.toLong())
        inner.write(keyBytes)
        // field 2 (bytes/message value), wire type 2 => 0x12
        inner.write(0x12)
        writeVarint(inner, valBytes.size.toLong())
        inner.write(valBytes)

        val innerBytes = inner.toByteArray()
        val outer = ByteArrayOutputStream()
        // top-level field 1 (map entry), wire type 2 => 0x0A
        outer.write(0x0A)
        writeVarint(outer, innerBytes.size.toLong())
        outer.write(innerBytes)
        return outer.toByteArray()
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
