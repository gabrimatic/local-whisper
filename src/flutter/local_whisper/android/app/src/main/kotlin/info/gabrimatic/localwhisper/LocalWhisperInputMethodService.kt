package info.gabrimatic.localwhisper

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/// The keyboard runs inside the app's own process, so it can read the latest
/// transcript the app saved without any extra permission or network access.
class LocalWhisperInputMethodService : InputMethodService() {
    private val verificationToken = "[[LOCAL_WHISPER_KEYBOARD_VERIFIED]]"

    override fun onCreateInputView(): View = buildKeyboard()

    // Settings can change while the keyboard is hidden; rebuilding when it
    // shows again applies them.
    override fun onStartInputView(
        info: EditorInfo?,
        restarting: Boolean,
    ) {
        super.onStartInputView(info, restarting)
        setInputView(buildKeyboard())
    }

    private fun buildKeyboard(): View {
        val root =
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(18, 14, 18, 44)
                setBackgroundColor(Color.rgb(9, 16, 19))
            }
        root.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(4, 0, 4, 10)
                addView(
                    TextView(this@LocalWhisperInputMethodService).apply {
                        text = "Local Whisper Keyboard"
                        setTextColor(Color.rgb(200, 208, 218))
                        textSize = 15f
                        gravity = Gravity.CENTER
                    },
                    LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
                )
                addView(
                    key("Settings", "Open keyboard settings") {
                        startActivity(
                            Intent(Settings.ACTION_INPUT_METHOD_SETTINGS).addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK,
                            ),
                        )
                    },
                    LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    ),
                )
            },
        )
        root.addView(
            row(
                key("Insert latest transcript", "Insert the latest transcript") {
                    insertLatestTranscript()
                },
            ),
        )
        root.addView(
            row(
                key("Verify", "Verify keyboard setup") {
                    markKeyboardSeen()
                    commit(verificationToken)
                },
            ),
        )
        if (quickInsertEnabled()) {
            root.addView(
                row(
                    key(",", "Comma") { commit(", ") },
                    key(".", "Period") { commit(". ") },
                    key("?", "Question mark") { commit("? ") },
                    key("!", "Exclamation mark") { commit("! ") },
                ),
            )
        }
        root.addView(
            row(
                key("Space", "Space") { commit(" ") },
                key("New line", "New line") { commit("\n") },
                key("Delete", "Delete") {
                    currentInputConnection?.deleteSurroundingText(1, 0)
                },
            ),
        )
        return root
    }

    private fun insertLatestTranscript() {
        val text =
            prefs().getString(MainActivity.LATEST_TRANSCRIPT_KEY, null)?.trim().orEmpty()
        if (text.isEmpty()) {
            Toast
                .makeText(this, "No transcript yet. Record in Local Whisper first.", Toast.LENGTH_SHORT)
                .show()
            return
        }
        commit(text)
    }

    private fun row(vararg buttons: Button): LinearLayout =
        LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, 4, 0, 4)
            buttons.forEach { button ->
                addView(
                    button,
                    LinearLayout
                        .LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
                        .apply { setMargins(4, 0, 4, 0) },
                )
            }
        }

    private fun key(
        label: String,
        spoken: String,
        action: () -> Unit,
    ): Button =
        Button(this).apply {
            text = label
            contentDescription = spoken
            isAllCaps = false
            setOnClickListener {
                maybeVibrate()
                action()
            }
        }

    private fun commit(text: String) {
        currentInputConnection?.commitText(text, 1)
    }

    private fun markKeyboardSeen() {
        prefs().edit().putBoolean("keyboardSeen", true).apply()
    }

    private fun maybeVibrate() {
        if (!prefs().getBoolean("haptics", true)) return
        val vibrator: Vibrator =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            } ?: return
        if (!vibrator.hasVibrator()) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(18, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(18)
            }
        } catch (_: SecurityException) {
        }
    }

    private fun quickInsertEnabled(): Boolean = prefs().getBoolean("quickInsert", true)

    private fun prefs() = getSharedPreferences(MainActivity.SETUP_FILE, Context.MODE_PRIVATE)
}
