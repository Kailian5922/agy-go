package io.github.kailian5922.agy_go.voice

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.kailian5922.agy_go.i18n.AppLocale
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.UUID

/**
 * Native Android speech-to-text (SpeechRecognizer) and text-to-speech (TextToSpeech) plugin.
 */
class VoicePlugin(
    private val context: Context,
    activityProvider: () -> Activity?,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private var activityRef: WeakReference<Activity>? = activityProvider()?.let(::WeakReference)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    @Volatile private var eventSink: EventChannel.EventSink? = null
    @Volatile private var disposed = false
    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    @Volatile private var ttsReady = false
    @Volatile private var ttsInitializing = false
    @Volatile private var isListening = false
    @Volatile private var activeUtteranceId: String? = null
    private var ttsRetryAttempted = false
    private var pendingSpeak: Pair<String, String?>? = null
    private var lastRmsEmitAtMs: Long = 0L

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_RECORD_AUDIO) return false
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        emit(mapOf("type" to "permission", "granted" to granted))
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                val stt = SpeechRecognizer.isRecognitionAvailable(context)
                result.success(mapOf("stt" to stt, "tts" to true))
            }
            "startListening" -> {
                val localeTag = call.argument<String>("locale") ?: Locale.getDefault().toLanguageTag()
                mainHandler.post {
                    if (disposed) {
                        result.error("DISPOSED", "VoicePlugin disposed", null)
                        return@post
                    }
                    startListeningInternal(localeTag, result)
                }
            }
            "stopListening" -> {
                mainHandler.post {
                    if (disposed) {
                        result.success(null)
                        return@post
                    }
                    try {
                        recognizer?.stopListening()
                    } catch (_: Throwable) {}
                    isListening = false
                    emit(mapOf("type" to "listening", "active" to false))
                    result.success(null)
                }
            }
            "speak" -> {
                val text = call.argument<String>("text") ?: ""
                val localeTag = call.argument<String>("locale")
                mainHandler.post {
                    if (!disposed) {
                        ttsRetryAttempted = false
                        speakInternal(text, localeTag)
                    }
                }
                result.success(null)
            }
            "stopSpeaking" -> {
                mainHandler.post {
                    if (disposed) return@post
                    pendingSpeak = null
                    activeUtteranceId = null
                    try {
                        tts?.stop()
                    } catch (_: Throwable) {}
                    emit(mapOf("type" to "ttsDone"))
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun destroyRecognizer() {
        val sr = recognizer ?: return
        recognizer = null
        try {
            sr.cancel()
        } catch (_: Throwable) {}
        try {
            sr.destroy()
        } catch (_: Throwable) {}
    }

    private fun startListeningInternal(localeTag: String, result: MethodChannel.Result) {
        if (disposed) {
            result.error("DISPOSED", "VoicePlugin disposed", null)
            return
        }
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            val activity = activityRef?.get()
            if (activity != null) {
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQ_RECORD_AUDIO)
                result.error(
                    "PERMISSION_REQUIRED",
                    AppLocale.tr(
                        "已请求麦克风权限，允许后请再次点击语音按钮。",
                        "Microphone permission requested. Please tap the voice button again after allowing.",
                        context,
                    ),
                    null,
                )
            } else {
                result.error(
                    "PERMISSION_DENIED",
                    AppLocale.tr("缺少麦克风权限 (RECORD_AUDIO)。", "Missing microphone permission (RECORD_AUDIO).", context),
                    null,
                )
            }
            return
        }

        if (!SpeechRecognizer.isRecognitionAvailable(context)) {
            result.error(
                "STT_UNAVAILABLE",
                AppLocale.tr("当前系统未安装可用的语音识别服务。", "No speech recognition service is installed on this device.", context),
                null,
            )
            return
        }

        try {
            destroyRecognizer()
            val sr = SpeechRecognizer.createSpeechRecognizer(context)
            recognizer = sr
            sr.setRecognitionListener(
                object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        isListening = true
                        emit(mapOf("type" to "listening", "active" to true))
                    }

                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(rmsdB: Float) {
                        val now = SystemClock.elapsedRealtime()
                        if (now - lastRmsEmitAtMs < RMS_THROTTLE_MS) return
                        lastRmsEmitAtMs = now
                        emit(mapOf("type" to "rms", "value" to rmsdB.toDouble()))
                    }

                    override fun onBufferReceived(buffer: ByteArray?) {}
                    override fun onEndOfSpeech() {
                        isListening = false
                        emit(mapOf("type" to "listening", "active" to false))
                    }

                    override fun onError(error: Int) {
                        isListening = false
                        if (recognizer === sr) destroyRecognizer()
                        emit(mapOf("type" to "listening", "active" to false))
                        emit(mapOf("type" to "error", "code" to error, "message" to errorMessage(error)))
                    }

                    override fun onResults(results: Bundle?) {
                        isListening = false
                        val text = results
                            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull()
                            .orEmpty()
                        if (recognizer === sr) destroyRecognizer()
                        emit(mapOf("type" to "listening", "active" to false))
                        if (text.isNotEmpty()) {
                            emit(mapOf("type" to "final", "text" to text))
                        }
                    }

                    override fun onPartialResults(partialResults: Bundle?) {
                        val text = partialResults
                            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull()
                            .orEmpty()
                        if (text.isNotEmpty()) {
                            emit(mapOf("type" to "partial", "text" to text))
                        }
                    }

                    override fun onEvent(eventType: Int, params: Bundle?) {}
                },
            )

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            sr.startListening(intent)
            result.success(true)
        } catch (e: Throwable) {
            destroyRecognizer()
            result.error("STT_FAILED", e.message, null)
        }
    }

    private fun shutdownTts() {
        val old = tts
        tts = null
        ttsReady = false
        ttsInitializing = false
        activeUtteranceId = null
        try {
            old?.stop()
        } catch (_: Throwable) {}
        try {
            old?.shutdown()
        } catch (_: Throwable) {}
    }

    private fun finishUtteranceIfCurrent(utteranceId: String?) {
        val current = activeUtteranceId
        if (utteranceId != null && current != null && utteranceId != current) {
            return
        }
        activeUtteranceId = null
        emit(mapOf("type" to "ttsDone"))
    }

    private fun speakInternal(text: String, localeTag: String?) {
        if (disposed || text.isBlank()) return
        val clean = text
            .replace(CODE_BLOCK_REGEX, AppLocale.tr("（代码块略）", " (code block omitted) ", context))
            .replace(MARKDOWN_SYNTAX_REGEX, "")
            .take(3500)

        fun doSpeak(engine: TextToSpeech, spokenText: String, lang: String?) {
            if (disposed) return
            val speakResult = try {
                if (!lang.isNullOrBlank()) {
                    val res = engine.setLanguage(Locale.forLanguageTag(lang))
                    if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                        engine.setLanguage(Locale.getDefault())
                    }
                }
                val uid = UUID.randomUUID().toString()
                activeUtteranceId = uid
                engine.speak(spokenText, TextToSpeech.QUEUE_FLUSH, null, uid)
            } catch (_: Throwable) {
                TextToSpeech.ERROR
            }
            if (speakResult == TextToSpeech.ERROR) {
                // Dead/unbound system TTS service: tear down and re-init once before giving up.
                shutdownTts()
                if (!ttsRetryAttempted) {
                    ttsRetryAttempted = true
                    speakInternal(spokenText, lang)
                } else {
                    emit(mapOf("type" to "ttsDone"))
                }
            }
        }

        val existing = tts
        if (existing != null && ttsReady) {
            doSpeak(existing, clean, localeTag)
            return
        }

        pendingSpeak = clean to localeTag
        if (ttsInitializing) {
            return
        }
        ttsInitializing = true

        lateinit var createdTts: TextToSpeech
        try {
            createdTts = TextToSpeech(context) { status ->
                mainHandler.post {
                    ttsInitializing = false
                    if (disposed || tts !== createdTts) {
                        try {
                            createdTts.shutdown()
                        } catch (_: Throwable) {}
                        return@post
                    }
                    if (status == TextToSpeech.SUCCESS) {
                        ttsReady = true
                        ttsRetryAttempted = false
                        createdTts.setOnUtteranceProgressListener(
                            object : UtteranceProgressListener() {
                                override fun onStart(utteranceId: String?) {
                                    val current = activeUtteranceId
                                    if (utteranceId == null || current == null || utteranceId == current) {
                                        emit(mapOf("type" to "ttsStart"))
                                    }
                                }

                                override fun onDone(utteranceId: String?) {
                                    finishUtteranceIfCurrent(utteranceId)
                                }

                                override fun onStop(utteranceId: String?, interrupted: Boolean) {
                                    finishUtteranceIfCurrent(utteranceId)
                                }

                                override fun onError(utteranceId: String?, errorCode: Int) {
                                    finishUtteranceIfCurrent(utteranceId)
                                }

                                @Deprecated("Deprecated in Java")
                                override fun onError(utteranceId: String?) {
                                    finishUtteranceIfCurrent(utteranceId)
                                }
                            },
                        )
                        val next = pendingSpeak
                        pendingSpeak = null
                        if (next != null) {
                            doSpeak(createdTts, next.first, next.second)
                        }
                    } else {
                        ttsReady = false
                        tts = null
                        pendingSpeak = null
                        activeUtteranceId = null
                        try {
                            createdTts.shutdown()
                        } catch (_: Throwable) {}
                        emit(mapOf("type" to "ttsDone"))
                    }
                }
            }
            tts = createdTts
        } catch (_: Throwable) {
            ttsInitializing = false
            ttsReady = false
            tts = null
            pendingSpeak = null
            activeUtteranceId = null
            emit(mapOf("type" to "ttsDone"))
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emit(event: Map<String, Any?>) {
        if (disposed) return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            try {
                eventSink?.success(event)
            } catch (_: Throwable) {}
        } else {
            mainHandler.post {
                if (disposed) return@post
                try {
                    eventSink?.success(event)
                } catch (_: Throwable) {}
            }
        }
    }

    private fun errorMessage(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_AUDIO -> AppLocale.tr("音频录制失败", "Audio recording failed", context)
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
            AppLocale.tr("语音识别网络超时", "Speech recognition network timeout", context)
        SpeechRecognizer.ERROR_NO_MATCH -> AppLocale.tr("未识别到清晰语音", "No clear speech recognized", context)
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> AppLocale.tr("长时间未检测到说话", "No speech detected for too long", context)
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> AppLocale.tr("缺少麦克风权限", "Missing microphone permission", context)
        else -> AppLocale.tr("语音识别错误 ($code)", "Speech recognition error ($code)", context)
    }

    fun dispose() {
        disposed = true
        activityRef = null
        pendingSpeak = null
        ttsReady = false
        ttsInitializing = false
        isListening = false
        mainHandler.removeCallbacksAndMessages(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null

        val cleanup = Runnable {
            destroyRecognizer()
            val engine = tts
            tts = null
            try {
                engine?.stop()
                engine?.shutdown()
            } catch (_: Throwable) {}
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            cleanup.run()
        } else {
            mainHandler.post(cleanup)
        }
    }

    companion object {
        const val METHOD_CHANNEL = "agy/voice"
        const val EVENT_CHANNEL = "agy/voice/events"
        private const val REQ_RECORD_AUDIO = 4201
        private const val RMS_THROTTLE_MS = 80L
        private val CODE_BLOCK_REGEX = Regex("```[\\s\\S]*?```")
        private val MARKDOWN_SYNTAX_REGEX = Regex("[`*_#>]")
    }
}
