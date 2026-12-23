// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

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
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat

/// The keyboard runs inside the app's own process, so it can read the latest
/// transcript the app saved without any extra permission or network access.
class LocalWhisperInputMethodService : InputMethodService() {
    private val verificationToken = "[[LOCAL_WHISPER_KEYBOARD_VERIFIED]]"
    private var statusLabel: TextView? = null

    override fun onCreateInputView(): View = buildKeyboard()

    // The default hides the input view while a hardware keyboard is attached.
    // A hardware keyboard has no Insert latest transcript or Verify key, so
    // this keyboard stays visible; otherwise selecting it shows nothing.
    override fun onEvaluateInputViewShown(): Boolean {
        super.onEvaluateInputViewShown()
        return true
    }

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
        // A keyboard rebuilt for the next text field starts with the insets
        // the window already has, so its height is right on the first layout.
        val known = window?.window?.decorView?.let { ViewCompat.getRootWindowInsets(it) }
        val root =
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(18, 14, 18, known?.let(::bottomPadding) ?: 44)
                setBackgroundColor(Color.rgb(9, 16, 19))
            }
        // The keyboard window reaches under the navigation bar, whose hide
        // and switch-keyboard buttons would cover the bottom row of keys.
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val bottom = bottomPadding(insets)
            if (view.paddingBottom != bottom) view.setPadding(18, 14, 18, bottom)
            insets
        }
        root.addView(
            LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(4, 0, 4, 10)
                addView(
                    TextView(this@LocalWhisperInputMethodService).apply {
                        text = KEYBOARD_TITLE
                        setTextColor(Color.rgb(200, 208, 218))
                        textSize = 15f
                        gravity = Gravity.CENTER
                        // Notices replace the title; a live region reads them out.
                        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
                    }.also { statusLabel = it },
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
                // Like a keyboard's Enter key: a line break where the field
                // takes several lines, the field's own action (Next, Done,
                // Send) in a single-line field.
                key("New line", "New line") { sendKeyChar('\n') },
                // A key event lets the text field delete the selection or the
                // whole character before the cursor; deleting one UTF-16 unit
                // split emoji and other surrogate pairs in half.
                key("Delete", "Delete") {
                    sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL)
                },
            ),
        )
        return root
    }

    // With gesture navigation the bar itself is short, but the hide and
    // switch-keyboard buttons drawn for keyboards are tappable and reach
    // higher.
    private fun bottomPadding(insets: WindowInsetsCompat): Int {
        val navigation =
            maxOf(
                insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom,
                insets.getInsets(WindowInsetsCompat.Type.tappableElement()).bottom,
            )
        return if (navigation > 0) navigation + 14 else 44
    }

    private fun insertLatestTranscript() {
        val text =
            prefs().getString(MainActivity.LATEST_TRANSCRIPT_KEY, null)?.trim().orEmpty()
        if (text.isEmpty()) {
            showNotice("No transcript yet. Record in Local Whisper first.")
            return
        }
        commit(text)
    }

    // A keyboard is not the foreground app, so Android drops its toasts while
    // the app's notifications are off (the default); the notice shows in the
    // keyboard's own title line instead.
    private fun showNotice(message: String) {
        val label = statusLabel ?: return
        label.removeCallbacks(restoreTitle)
        label.text = message
        label.postDelayed(restoreTitle, 3000)
    }

    private val restoreTitle = Runnable { statusLabel?.text = KEYBOARD_TITLE }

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

    private companion object {
        const val KEYBOARD_TITLE = "Local Whisper Keyboard"
    }
}
