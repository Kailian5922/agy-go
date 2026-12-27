package io.github.kailian5922.agy_go.i18n

import android.content.Context
import java.util.Locale

/**
 * Native Android bilingual (zh-CN / en) locale helper kept in sync with
 * Flutter's `settingsProvider.localeCode` (`"system"` | `"zh"` | `"en"`).
 */
object AppLocale {
    private const val UI_PREFS = "agy_ui_prefs"
    private const val KEY_LOCALE_CODE = "locale_code"
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val FLUTTER_KEY_LOCALE_CODE = "flutter.agy.localeCode"

    @Volatile
    private var cachedCode: String? = null

    fun syncFromPrefs(context: Context): String {
        val uiPrefs = context.applicationContext.getSharedPreferences(UI_PREFS, Context.MODE_PRIVATE)
        val direct = uiPrefs.getString(KEY_LOCALE_CODE, null)
        if (!direct.isNullOrBlank()) {
            cachedCode = direct
            return direct
        }
        val flutterPrefs = context.applicationContext.getSharedPreferences(
            FLUTTER_PREFS,
            Context.MODE_PRIVATE,
        )
        val fromFlutter = flutterPrefs.getString(FLUTTER_KEY_LOCALE_CODE, null) ?: "system"
        cachedCode = fromFlutter
        return fromFlutter
    }

    fun setLocaleCode(context: Context, code: String) {
        val normalized = code.trim().lowercase(Locale.ROOT).ifEmpty { "system" }
        cachedCode = normalized
        context.applicationContext
            .getSharedPreferences(UI_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_LOCALE_CODE, normalized)
            .apply()
    }

    /** Primarily for JVM unit tests without an Android [Context]. */
    fun setOverrideForTest(code: String?) {
        cachedCode = code?.trim()?.lowercase(Locale.ROOT)
    }

    fun isEnglish(context: Context? = null): Boolean {
        val code = cachedCode ?: if (context != null) syncFromPrefs(context) else null
        return when (code) {
            "en" -> true
            "zh" -> false
            "system" -> Locale.getDefault().language.lowercase(Locale.ROOT) != "zh"
            // Uninitialized JVM unit test without Android Context defaults to zh for backwards compatibility.
            null -> false
            else -> Locale.getDefault().language.lowercase(Locale.ROOT) != "zh"
        }
    }

    fun tr(zh: String, en: String, context: Context? = null): String =
        if (isEnglish(context)) en else zh
}
