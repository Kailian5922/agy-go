package io.github.kailian5922.agy_go.phone

import android.inputmethodservice.InputMethodService
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight zero-UI auxiliary InputMethodService adapted from iamr0s/Ruto-GLM (Apache-2.0).
 *
 * Temporarily switched in via Shizuku (`ime enable` / `ime set`) during AI text input so
 * arbitrary Chinese, emoji, and Unicode text commits reliably into WebViews, custom editors,
 * and background virtual displays where Accessibility `ACTION_SET_TEXT` fails, then immediately
 * restored to the user's original keyboard.
 */
class AgyPhoneInputMethodService : InputMethodService() {
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile var editorInfo: EditorInfo? = null
        private set

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onDestroy() {
        if (instance === this) {
            instance = null
        }
        editorInfo = null
        super.onDestroy()
    }

    override fun onEvaluateInputViewShown(): Boolean = false

    override fun onEvaluateFullscreenMode(): Boolean = false

    override fun onCreateInputView(): View = View(this)

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        super.onStartInput(attribute, restarting)
        editorInfo = attribute
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        editorInfo = info
    }

    override fun onFinishInput() {
        editorInfo = null
        super.onFinishInput()
    }

    fun currentDisplayId(): Int = try {
        window?.window?.decorView?.display?.displayId ?: -1
    } catch (_: Throwable) {
        -1
    }

    fun hasActiveInputConnection(): Boolean = currentInputConnection != null

    fun commitText(text: String): Boolean = runOnMainSync {
        val ic = currentInputConnection ?: return@runOnMainSync false
        ic.commitText(text, 1)
    }

    fun clearText(): Boolean = runOnMainSync {
        val ic = currentInputConnection ?: return@runOnMainSync false
        val extracted = try {
            ic.getExtractedText(ExtractedTextRequest(), 0)?.text
        } catch (_: Throwable) {
            null
        }
        val len = extracted?.length ?: 0
        if (len > 0) {
            ic.setSelection(0, len)
            ic.commitText("", 1)
        } else {
            ic.deleteSurroundingText(4096, 4096)
        }
        true
    }

    private fun runOnMainSync(action: () -> Boolean): Boolean {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return try {
                action()
            } catch (_: Throwable) {
                false
            }
        }
        val latch = CountDownLatch(1)
        val ok = AtomicBoolean(false)
        mainHandler.post {
            try {
                ok.set(action())
            } catch (_: Throwable) {
                ok.set(false)
            } finally {
                latch.countDown()
            }
        }
        latch.await(2, TimeUnit.SECONDS)
        return ok.get()
    }

    companion object {
        @Volatile var instance: AgyPhoneInputMethodService? = null
            private set
    }
}
