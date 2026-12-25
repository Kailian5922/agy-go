package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class AgyHubProcessTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun extractHubUrl_parsesOpenUrlPrefixAndNormalizesToLocalhost() {
        val openLine = "\u001B[32mANTIGRAVITY_OPEN_URL: http://127.0.0.1:4400/#t=secret-boot-123\u001B[0m"
        val extracted = AgyHubProcess.extractHubUrl(openLine)
        assertEquals("http://127.0.0.1:4400/#t=secret-boot-123", extracted)
        assertEquals(
            "http://localhost:4400/#t=secret-boot-123",
            AgyHubProcess.normalizeToLocalhost(extracted!!),
        )
        assertEquals(4400, AgyHubProcess.extractPortFromUrl(extracted))
        assertEquals("secret-boot-123", AgyHubProcess.extractBootstrapToken(extracted))

        val plainLine = "Local Web UI available at http://localhost:51418/ (use ssh -L 51418:localhost:51418)."
        assertEquals(
            "http://localhost:51418/",
            AgyHubProcess.extractHubUrl(plainLine),
        )
        assertNull(AgyHubProcess.extractHubUrl("https://antigravity.google.com/r/abc"))
    }

    @Test
    fun buildHubEntryUrl_buildsLocalhostRouteThemeWorkspaceAndBootstrapToken() {
        val url = AgyHubProcess.buildHubEntryUrl(
            port = 4400,
            route = "/c/conv-42",
            hostTheme = "dark",
            workspaceUri = "file:///root/workspace",
            bootstrapToken = "tok-abc",
        )
        assertEquals(
            "http://localhost:4400/c/conv-42?hostTheme=dark&workspaceUri=file%3A%2F%2F%2Froot%2Fworkspace#t=tok-abc",
            url,
        )
        assertEquals(
            "http://localhost:4400/",
            AgyHubProcess.buildHubEntryUrl(port = 4400),
        )
    }

    @Test
    fun redactHubLogLine_stripsBootstrapTokensCsrfTokensAndApiKeys() {
        val line =
            "ANTIGRAVITY_OPEN_URL: http://localhost:4400/#t=boot_super_secret {\"csrfToken\":\"csrf_secret_99\",\"bootstrapToken\":\"b2\"} x-codeium-csrf-token: hdr_secret AIzaSyD123456789012345678901234"
        val redacted = AgyHubProcess.redactHubLogLine(line, apiKey = "my-custom-secret-key")
        assertFalse(redacted.contains("boot_super_secret"))
        assertFalse(redacted.contains("csrf_secret_99"))
        assertFalse(redacted.contains("hdr_secret"))
        assertFalse(redacted.contains("AIzaSyD"))
        assertTrue(redacted.contains("#t=[REDACTED_TOKEN]"))
        assertTrue(redacted.contains("\"csrfToken\":\"[REDACTED_TOKEN]\""))
    }

    @Test
    fun parseDiscoveryFile_validatesPortCsrfAndFreshnessAcrossCliAndLegacyDirs() {
        val home = tempFolder.newFolder("home")
        val cliDaemon = File(home, ".gemini/antigravity-cli/daemon").apply { mkdirs() }
        val file = File(cliDaemon, "hub_4400.json")
        file.writeText(
            """
            {
              "pid": 42,
              "httpPort": 4400,
              "httpsPort": 4401,
              "lsVersion": "2.42.0",
              "csrfToken": "master-csrf-123"
            }
            """.trimIndent(),
        )
        val now = file.lastModified()

        val found = AgyHubProcess.findFreshDiscoveryRecord(home, port = 4400, minModifiedMs = now - 5000)
        assertNotNull(found)
        assertEquals(4400, found!!.httpPort)
        assertEquals("master-csrf-123", found.csrfToken)
        assertEquals("2.42.0", found.lsVersion)

        // Stale file older than minModifiedMs must be ignored.
        assertNull(
            AgyHubProcess.findFreshDiscoveryRecord(home, port = 4400, minModifiedMs = now + 10_000),
        )
        // Wrong port must be ignored.
        assertNull(
            AgyHubProcess.parseDiscoveryFile(file, expectedPort = 5500, minModifiedMs = 0L),
        )
    }

    @Test
    fun detectHubError_mapsUnknownHubFlagPortConflictAndSignInErrors() {
        assertTrue(
            AgyHubProcess.detectHubError("Error: unknown flag: --hub")?.contains("v1.6.0") == true,
        )
        assertTrue(
            AgyHubProcess.detectHubError("listen tcp 127.0.0.1:4400: bind: address already in use")
                ?.contains("端口被占用") == true,
        )
        assertTrue(
            AgyHubProcess.detectHubError("not signed in: run agy first")?.contains("Google 账号") == true,
        )
        assertNull(AgyHubProcess.detectHubError("Serving embedded Web UI on http://localhost:4400"))
    }

    @Test
    fun discoveryScan_supportsLsHashJsonIgnoresSidecarsAndPrioritizesExactPort() {
        val home = tempFolder.newFolder("home-ls")
        val cliDaemon = File(home, ".gemini/antigravity-cli/daemon").apply { mkdirs() }

        // Sidecar files must NEVER be treated as discovery descriptors.
        File(cliDaemon, "ls_deadbeef.json.keeper").writeText(
            """{"pid": 11, "httpPort": 4400, "csrfToken": "sidecar-csrf"}""",
        )
        File(cliDaemon, "ls_deadbeef.json.host").writeText(
            """{"pid": 12, "httpPort": 4400, "csrfToken": "host-sidecar-csrf"}""",
        )
        // Oversized (> 4 KiB) files must be rejected.
        val oversized = File(cliDaemon, "ls_oversized.json")
        oversized.writeText(
            """{"pid": 13, "httpPort": 4400, "csrfToken": "${"x".repeat(5000)}"}""",
        )

        // Fresh ls_<hash>.json matching Hub port 4400.
        val lsMatch = File(cliDaemon, "ls_a1b2c3d4.json")
        lsMatch.writeText(
            """{"pid": 77, "httpPort": 4400, "httpsPort": 4401, "lsVersion": "2.50.0", "csrfToken": "ls-csrf-4400"}""",
        )
        // Secondary fresh ls_<hash>.json on an internal LS port.
        val lsInternal = File(cliDaemon, "ls_99887766.json")
        lsInternal.writeText(
            """{"pid": 78, "httpPort": 49123, "csrfToken": "ls-csrf-internal"}""",
        )
        val baseTime = lsMatch.lastModified() - 5_000L

        val exact = AgyHubProcess.findFreshDiscoveryRecord(home, port = 4400, minModifiedMs = baseTime)
        assertNotNull(exact)
        assertEquals("ls-csrf-4400", exact!!.csrfToken)
        assertEquals("ls_a1b2c3d4.json", exact.sourceName)

        val ordered = AgyHubProcess.findFreshDiscoveryRecords(home, port = 4400, minModifiedMs = baseTime)
        assertEquals(listOf("ls-csrf-4400", "ls-csrf-internal"), ordered.map { it.csrfToken })

        // Verify exact-port match is absent when only internal port exists, yet fallback list still finds it.
        assertTrue(lsMatch.delete())
        assertNull(AgyHubProcess.findFreshDiscoveryRecord(home, port = 4400, minModifiedMs = baseTime))
        val fallbackOnly = AgyHubProcess.findFreshDiscoveryRecords(home, port = 4400, minModifiedMs = baseTime)
        assertEquals(listOf("ls-csrf-internal"), fallbackOnly.map { it.csrfToken })
    }

    @Test
    fun waitUntilPortReleased_waitsUntilSocketClosesAndRespectsDeadline() {
        var probes = 0
        val released = AgyHubProcess.waitUntilPortReleased(
            port = 4400,
            maxWaitMs = 400L,
            pollIntervalMs = 15L,
        ) {
            probes++
            probes < 3
        }
        assertTrue(released)
        assertEquals(3, probes)

        val timedOut = AgyHubProcess.waitUntilPortReleased(
            port = 4400,
            maxWaitMs = 40L,
            pollIntervalMs = 15L,
        ) { true }
        assertFalse(timedOut)
    }

    @Test
    fun candidateDaemonDirs_includesXdgCacheAndDataFallbackLocations() {
        val home = tempFolder.newFolder("home-xdg")
        val paths = AgyHubProcess.candidateDaemonDirs(home).map { it.absolutePath }
        assertTrue(paths.any { it.endsWith("/.gemini/antigravity-cli/daemon") })
        assertTrue(paths.any { it.endsWith("/.cache/antigravity-cli/daemon") })
        assertTrue(paths.any { it.endsWith("/.local/share/antigravity-cli/daemon") })
    }

    @Test
    fun nextRotatedHubPort_cyclesAcross4400To4499() {
        assertEquals(4401, AgyHubProcess.nextRotatedHubPort(4400))
        assertEquals(4402, AgyHubProcess.nextRotatedHubPort(4401))
        assertEquals(4499, AgyHubProcess.nextRotatedHubPort(4498))
        assertEquals(4400, AgyHubProcess.nextRotatedHubPort(4499))
        assertEquals(4400, AgyHubProcess.nextRotatedHubPort(9999))
    }

    @Test
    fun pruneStaleHubDiscoveryFiles_removesMatchingPortDescriptorOnly() {
        val home = tempFolder.newFolder("home-prune")
        val daemonDir = File(home, ".gemini/antigravity-cli/daemon").apply { mkdirs() }
        val target = File(daemonDir, "hub_4400.json").apply { writeText("""{"pid":1}""") }
        val other = File(daemonDir, "hub_4401.json").apply { writeText("""{"pid":2}""") }

        AgyHubProcess.pruneStaleHubDiscoveryFiles(home, 4400)

        assertFalse(target.exists())
        assertTrue(other.exists())
    }

    @Test
    fun shouldForwardHubServerLogLine_keepsGlogWarningsErrorsAndTimeouts() {
        assertTrue(AgyHubProcess.shouldForwardHubServerLogLine("W1225 02:41:49.166807 709 aicode.go:117] failed"))
        assertTrue(AgyHubProcess.shouldForwardHubServerLogLine("E1225 02:41:55.261628 87 errorreport.go:271] EOF"))
        assertTrue(AgyHubProcess.shouldForwardHubServerLogLine("rpc error: context deadline exceeded"))
        assertFalse(AgyHubProcess.shouldForwardHubServerLogLine("I1225 02:41:00.000001 12 server.go:42] serving request"))
        assertFalse(AgyHubProcess.shouldForwardHubServerLogLine("   "))
    }

    @Test
    fun redactHubLogLine_alsoRedactsSessionTokenJsonField() {
        val redacted = AgyHubProcess.redactHubLogLine("""{"sessionToken":"sess_secret_42"}""")
        assertFalse(redacted.contains("sess_secret_42"))
        assertTrue(redacted.contains("\"sessionToken\":\"[REDACTED_TOKEN]\""))
    }

    @Test
    fun loopbackAuthExchangeAndMint_sendsMatchingOriginAndMintsUnlimitedFreshTokens() {
        val server = java.net.ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"))
        val port = server.localPort
        val capturedOrigins = mutableListOf<String>()
        val capturedHosts = mutableListOf<String>()
        var mintSeq = 0
        val worker = Thread {
            try {
                // Serve 3 requests: 1x POST /auth + 2x POST /auth/mint (one chunked)
                repeat(3) { idx ->
                    server.accept().use { sock ->
                        val reader = java.io.BufferedReader(java.io.InputStreamReader(sock.getInputStream(), Charsets.ISO_8859_1))
                        val requestLine = reader.readLine().orEmpty()
                        val hdrs = HashMap<String, String>()
                        while (true) {
                            val line = reader.readLine() ?: break
                            if (line.isEmpty()) break
                            val colon = line.indexOf(':')
                            if (colon > 0) {
                                hdrs[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
                            }
                        }
                        val contentLen = hdrs["content-length"]?.toIntOrNull() ?: 0
                        val bodyChars = CharArray(contentLen)
                        var read = 0
                        while (read < contentLen) {
                            val n = reader.read(bodyChars, read, contentLen - read)
                            if (n <= 0) break
                            read += n
                        }
                        val body = String(bodyChars, 0, read)
                        val host = hdrs["host"].orEmpty()
                        val origin = hdrs["origin"].orEmpty()
                        synchronized(capturedOrigins) {
                            capturedHosts.add(host)
                            capturedOrigins.add(origin)
                        }
                        val out = sock.getOutputStream()
                        if (requestLine.startsWith("POST /auth ")) {
                            if (origin != "http://localhost:$port" || host != "localhost:$port") {
                                val resp = "HTTP/1.1 403 Forbidden\r\nContent-Length: 16\r\nConnection: close\r\n\r\nForbidden Origin"
                                out.write(resp.toByteArray(Charsets.UTF_8))
                            } else if (body.contains("boot-stdout-once")) {
                                val json = """{"sessionToken":"session-csrf-36-char-token"}"""
                                val resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: ${json.length}\r\nConnection: close\r\n\r\n$json"
                                out.write(resp.toByteArray(Charsets.UTF_8))
                            } else {
                                val resp = "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                                out.write(resp.toByteArray(Charsets.UTF_8))
                            }
                        } else if (requestLine.startsWith("POST /auth/mint ")) {
                            val csrf = hdrs["x-codeium-csrf-token"].orEmpty()
                            if (csrf != "session-csrf-36-char-token") {
                                val resp = "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                                out.write(resp.toByteArray(Charsets.UTF_8))
                            } else {
                                mintSeq++
                                val json = """{"bootstrapToken":"minted-fresh-$mintSeq"}"""
                                if (idx == 2) {
                                    // Verify chunked Transfer-Encoding response decoding as well.
                                    val chunkHex = Integer.toHexString(json.toByteArray(Charsets.UTF_8).size)
                                    val resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n$chunkHex\r\n$json\r\n0\r\n\r\n"
                                    out.write(resp.toByteArray(Charsets.UTF_8))
                                } else {
                                    val resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: ${json.length}\r\nConnection: close\r\n\r\n$json"
                                    out.write(resp.toByteArray(Charsets.UTF_8))
                                }
                            }
                        }
                        out.flush()
                    }
                }
            } catch (_: Exception) {
                // Socket closed at end of test.
            }
        }
        worker.isDaemon = true
        worker.start()

        try {
            val exchanged = AgyHubProcess.exchangeBootstrapForSessionToken(port, "boot-stdout-once")
            assertTrue("expected Token, got $exchanged", exchanged is AgyHubProcess.SessionOutcome.Token)
            val sessionTok = (exchanged as AgyHubProcess.SessionOutcome.Token).sessionToken
            assertEquals("session-csrf-36-char-token", sessionTok)

            val mint1 = AgyHubProcess.requestMintedBootstrapToken(port, sessionTok)
            assertEquals(AgyHubProcess.MintOutcome.Token("minted-fresh-1"), mint1)

            val mint2 = AgyHubProcess.requestMintedBootstrapToken(port, sessionTok)
            assertEquals(AgyHubProcess.MintOutcome.Token("minted-fresh-2"), mint2)

            worker.join(2000)
            assertEquals(listOf("localhost:$port", "localhost:$port", "localhost:$port"), capturedHosts)
            assertEquals(
                listOf("http://localhost:$port", "http://localhost:$port", "http://localhost:$port"),
                capturedOrigins,
            )
        } finally {
            runCatching { server.close() }
        }
    }
}
