// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

package info.gabrimatic.localwhisper

import android.Manifest
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.StatFs
import android.os.TransactionTooLargeException
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.inputmethod.InputMethodManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyStore
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.math.abs
import kotlin.math.max

class MainActivity : FlutterActivity() {
    private val speechChannelName = "local_whisper/speech"
    private val levelsChannel = "local_whisper/levels"
    private val setupChannel = "local_whisper/setup"
    private val permissionRequestCode = 4417
    private val audioSampleRate = 16000
    private val audioChannel = AudioFormat.CHANNEL_IN_MONO
    private val audioEncoding = AudioFormat.ENCODING_PCM_16BIT
    private val keyAlias = "local_whisper_remote_keys"
    private val handler = Handler(Looper.getMainLooper())
    private var speechChannel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    private var levelSink: EventChannel.EventSink? = null
    private var recorder: AudioRecord? = null
    private var recordingFile: File? = null
    private var recordingThread: Thread? = null
    private var recordingStartedAt: Long = 0
    private var recordingLocale = "en-US"
    private var recordingCallback: AudioManager.AudioRecordingCallback? = null
    private val recordingActive = AtomicBoolean(false)
    private val interruptionSent = AtomicBoolean(false)

    @Volatile private var latestLevel: Double = 0.0

    @Volatile private var recordedPcmBytes: Long = 0
    private val levelTicker =
        object : Runnable {
            override fun run() {
                levelSink?.success(latestLevel.coerceIn(0.0, 1.0))
                if (recordingActive.get()) {
                    handler.postDelayed(this, 120)
                }
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val speech = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, speechChannelName)
        speechChannel = speech
        speech.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> {
                    result.success(speechStatus(call.argument<String>("locale") ?: "en-US"))
                }

                "requestPermissions" -> {
                    requestMicrophonePermission(result)
                }

                "start" -> {
                    startRecording(call.argument<String>("locale") ?: "en-US", result)
                }

                "stop" -> {
                    stopRecording(result)
                }

                "cancel" -> {
                    cancelRecording()
                    result.success(null)
                }

                else -> {
                    result.notImplemented()
                }
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, levelsChannel)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(
                        arguments: Any?,
                        events: EventChannel.EventSink?,
                    ) {
                        levelSink = events
                    }

                    override fun onCancel(arguments: Any?) {
                        levelSink = null
                    }
                },
            )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, setupChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openKeyboardSettings" -> result.success(openKeyboardSettings())
                    "openAppSettings" -> result.success(openAppSettings())
                    "keyboardStatus" -> result.success(keyboardStatus())
                    "markKeyboardSeen" -> {
                        prefs().edit().putBoolean("keyboardSeen", true).apply()
                        result.success(null)
                    }

                    "syncKeyboardSettings" -> {
                        prefs()
                            .edit()
                            .putBoolean("haptics", call.argument<Boolean>("haptics") ?: true)
                            .putBoolean("quickInsert", call.argument<Boolean>("quickInsert") ?: true)
                            .apply()
                        result.success(null)
                    }

                    "setLatestTranscript" -> {
                        prefs()
                            .edit()
                            .putString(LATEST_TRANSCRIPT_KEY, call.argument<String>("text") ?: "")
                            .apply()
                        result.success(null)
                    }

                    "beginTranscriptionWork" -> result.success(TranscriptionService.start(this))
                    "endTranscriptionWork" -> {
                        TranscriptionService.stop(call.argument<Int>("token"))
                        result.success(null)
                    }

                    "freeDiskBytes" -> result.success(freeDiskBytes(call.argument<String>("path")))
                    "networkStatus" -> result.success(networkStatus())
                    "copyText" -> {
                        try {
                            result.success(copySensitive(call.argument<String>("text") ?: ""))
                        } catch (error: RuntimeException) {
                            // The clipboard travels in one binder transaction;
                            // a very large history does not fit in it.
                            result.error(
                                "copy_failed",
                                if (error.cause is TransactionTooLargeException) {
                                    "It is too large for the clipboard."
                                } else {
                                    "It could not be copied."
                                },
                                null,
                            )
                        }
                    }
                    "secretGet" -> {
                        try {
                            result.success(readSecret(call.argument<String>("account") ?: ""))
                        } catch (error: Exception) {
                            result.error("keystore", "The saved key could not be read.", null)
                        }
                    }

                    "secretSet" -> {
                        try {
                            saveSecret(
                                call.argument<String>("account") ?: "",
                                call.argument<String>("value") ?: "",
                            )
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("keystore", "The key could not be saved on this phone.", null)
                        }
                    }

                    "secretDelete" -> result.success(deleteSecret(call.argument<String>("account") ?: ""))
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs().edit().putBoolean("appOpened", true).apply()
        // Recordings left by a crash or a forced stop hold someone's voice
        // and nothing can resume them, so they are removed at launch.
        cacheDir.listFiles { file -> file.name.startsWith("local-whisper-android-") && file.name.endsWith(".wav") }
            ?.forEach { it.delete() }
    }

    // The Flutter engine that runs a transcription ends with the activity,
    // so its foreground service must not outlive it.
    override fun onDestroy() {
        if (isFinishing) TranscriptionService.stopAll()
        super.onDestroy()
    }

    // Back on the first screen sends the app to the background, as Android
    // 12 and later do for launcher apps, instead of closing it. Closing
    // destroyed the Flutter engine, which lost a recording that was being
    // stopped and transcribed, and a recording kept for Try again.
    override fun popSystemNavigator(): Boolean {
        moveTaskToBack(true)
        return true
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequestCode) {
            val microphone = permissions.indexOf(Manifest.permission.RECORD_AUDIO)
            val granted = grantResults.getOrNull(microphone) == PackageManager.PERMISSION_GRANTED
            permissionResult?.success(granted)
            permissionResult = null
        }
    }

    private fun speechStatus(locale: String): Map<String, Any> {
        val granted = hasMicrophonePermission()
        return mapOf(
            "permissionsGranted" to granted,
            "onDeviceAvailable" to true,
            "recognitionAvailable" to true,
            "localeId" to locale,
            "message" to
                if (granted) {
                    "The microphone is allowed."
                } else {
                    "Microphone access is not allowed yet. Tap Allow, or turn it on in Settings > Apps > Local Whisper."
                },
        )
    }

    private fun requestMicrophonePermission(result: MethodChannel.Result) {
        if (hasMicrophonePermission()) {
            result.success(true)
            return
        }
        if (permissionResult != null) {
            result.error("permission_in_progress", "The microphone request is already open.", null)
            return
        }
        permissionResult = result
        // The notification shown while a recording is transcribed in the
        // background needs its own permission on Android 13 and later; it is
        // asked together with the microphone. Saying no only hides it.
        val permissions =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                arrayOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS)
            } else {
                arrayOf(Manifest.permission.RECORD_AUDIO)
            }
        ActivityCompat.requestPermissions(this, permissions, permissionRequestCode)
    }

    private fun startRecording(
        locale: String,
        result: MethodChannel.Result,
    ) {
        if (!hasMicrophonePermission()) {
            result.error("microphone_permission", "Microphone access is not allowed. Turn it on in Settings > Apps > Local Whisper.", null)
            return
        }
        if (recorder != null || recordingActive.get()) {
            result.error("already_recording", "A recording is already running.", null)
            return
        }
        val target = File.createTempFile("local-whisper-android-", ".wav", cacheDir)
        val minBufferSize = AudioRecord.getMinBufferSize(audioSampleRate, audioChannel, audioEncoding)
        if (minBufferSize <= 0) {
            target.delete()
            result.error("recording_start_failed", "The microphone could not be opened. Try again.", null)
            return
        }
        val bufferSize = max(minBufferSize, audioSampleRate / 5 * 2)
        val nextRecorder =
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                audioSampleRate,
                audioChannel,
                audioEncoding,
                bufferSize,
            )
        if (nextRecorder.state != AudioRecord.STATE_INITIALIZED) {
            nextRecorder.release()
            target.delete()
            result.error("recording_start_failed", "The microphone could not be opened. Another app may be using it.", null)
            return
        }

        try {
            writeWavHeader(target, 0)
            nextRecorder.startRecording()
            if (nextRecorder.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                throw IllegalStateException("The microphone is in use by another app.")
            }
            recordingActive.set(true)
            interruptionSent.set(false)
            recordedPcmBytes = 0
            latestLevel = 0.0
            recorder = nextRecorder
            recordingFile = target
            recordingLocale = locale
            recordingStartedAt = System.currentTimeMillis()
            recordingThread =
                Thread(
                    { recordPcmToWav(nextRecorder, target, bufferSize) },
                    "LocalWhisperAndroidRecorder",
                ).also { it.start() }
            watchForSilencing(nextRecorder)
            handler.post(levelTicker)
            result.success(null)
        } catch (error: Exception) {
            recordingActive.set(false)
            nextRecorder.release()
            target.delete()
            recorder = null
            recordingFile = null
            result.error("recording_start_failed", error.localizedMessage ?: "The microphone could not start.", null)
        }
    }

    /// A call or another app with priority silences this recording without
    /// an error. The app is told so it can stop and keep what was captured.
    private fun watchForSilencing(activeRecorder: AudioRecord) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val manager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val sessionId = activeRecorder.audioSessionId
        val callback =
            object : AudioManager.AudioRecordingCallback() {
                override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>) {
                    val silenced = configs.any { it.clientAudioSessionId == sessionId && it.isClientSilenced }
                    if (silenced) {
                        notifyInterrupted(
                            "Recording stopped because a call or another app took the microphone. The text so far is ready.",
                        )
                    }
                }
            }
        manager.registerAudioRecordingCallback(callback, handler)
        recordingCallback = callback
    }

    private fun stopWatchingForSilencing() {
        val callback = recordingCallback ?: return
        recordingCallback = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.unregisterAudioRecordingCallback(callback)
        }
    }

    private fun notifyInterrupted(message: String) {
        if (!interruptionSent.compareAndSet(false, true)) return
        handler.post {
            speechChannel?.invokeMethod("recordingInterrupted", mapOf("message" to message))
        }
    }

    private fun stopRecording(result: MethodChannel.Result) {
        val activeRecorder = recorder
        if (activeRecorder == null) {
            result.error("not_recording", "No recording is running.", null)
            return
        }
        val duration = ((System.currentTimeMillis() - recordingStartedAt).coerceAtLeast(0)) / 1000.0
        val activeFile = recordingFile
        stopWatchingForSilencing()
        try {
            recordingActive.set(false)
            activeRecorder.stop()
        } catch (error: RuntimeException) {
            // Stop fails on a recorder that already died; the bytes written
            // before that are still a usable recording.
        } finally {
            recordingThread?.join(1200)
            activeRecorder.release()
            recorder = null
            recordingThread = null
            handler.removeCallbacks(levelTicker)
            latestLevel = 0.0
            levelSink?.success(0.0)
        }
        if (activeFile == null || !activeFile.exists() || recordedPcmBytes <= 0) {
            activeFile?.delete()
            recordingFile = null
            result.error("recording_empty", "No sound was recorded. Check that the microphone is not blocked.", null)
            return
        }
        updateWavHeader(activeFile, recordedPcmBytes)
        recordingFile = null
        val capturedSeconds = recordedPcmBytes / 2.0 / audioSampleRate
        result.success(
            mapOf(
                "audioPath" to activeFile.absolutePath,
                "duration" to if (capturedSeconds > 0) capturedSeconds else duration,
                "localeId" to recordingLocale,
                "onDevice" to true,
                "sampleRate" to audioSampleRate,
            ),
        )
    }

    private fun cancelRecording() {
        val activeRecorder = recorder
        recorder = null
        recordingActive.set(false)
        stopWatchingForSilencing()
        handler.removeCallbacks(levelTicker)
        latestLevel = 0.0
        levelSink?.success(0.0)
        try {
            activeRecorder?.stop()
        } catch (_: RuntimeException) {
        } finally {
            recordingThread?.join(1200)
            activeRecorder?.release()
            recordingThread = null
            recordingFile?.delete()
            recordingFile = null
        }
    }

    private fun recordPcmToWav(
        audioRecord: AudioRecord,
        target: File,
        bufferSize: Int,
    ) {
        val samples = ShortArray(bufferSize / 2)
        val bytes = ByteArray(samples.size * 2)
        try {
            FileOutputStream(target, true).use { output ->
                while (recordingActive.get()) {
                    val read = audioRecord.read(samples, 0, samples.size)
                    if (read < 0) {
                        // A dead or invalid recorder returns errors forever;
                        // retrying would spin the CPU at 100%.
                        notifyInterrupted(
                            "Recording stopped because the microphone stopped working. The text so far is ready.",
                        )
                        break
                    }
                    if (read == 0) continue
                    val byteBuffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    var peak = 0
                    for (index in 0 until read) {
                        val sample = samples[index]
                        peak = max(peak, abs(sample.toInt()))
                        byteBuffer.putShort(sample)
                    }
                    output.write(bytes, 0, read * 2)
                    recordedPcmBytes += read * 2L
                    latestLevel = (peak / 32767.0).coerceIn(0.0, 1.0)
                }
            }
        } catch (_: Exception) {
            notifyInterrupted(
                "Recording stopped because the audio could not be saved. The text so far is ready.",
            )
        }
    }

    private fun writeWavHeader(
        file: File,
        dataBytes: Long,
    ) {
        RandomAccessFile(file, "rw").use { access ->
            access.setLength(0)
            writeWavHeader(access, dataBytes)
        }
    }

    private fun updateWavHeader(
        file: File,
        dataBytes: Long,
    ) {
        RandomAccessFile(file, "rw").use { access ->
            access.seek(0)
            writeWavHeader(access, dataBytes)
        }
    }

    private fun writeWavHeader(
        access: RandomAccessFile,
        dataBytes: Long,
    ) {
        val byteRate = audioSampleRate * 2
        access.writeBytes("RIFF")
        access.writeIntLe((36 + dataBytes).coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
        access.writeBytes("WAVE")
        access.writeBytes("fmt ")
        access.writeIntLe(16)
        access.writeShortLe(1)
        access.writeShortLe(1)
        access.writeIntLe(audioSampleRate)
        access.writeIntLe(byteRate)
        access.writeShortLe(2)
        access.writeShortLe(16)
        access.writeBytes("data")
        access.writeIntLe(dataBytes.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
    }

    private fun RandomAccessFile.writeIntLe(value: Int) {
        write(
            ByteBuffer
                .allocate(4)
                .order(ByteOrder.LITTLE_ENDIAN)
                .putInt(value)
                .array(),
        )
    }

    private fun RandomAccessFile.writeShortLe(value: Int) {
        write(
            ByteBuffer
                .allocate(2)
                .order(ByteOrder.LITTLE_ENDIAN)
                .putShort(value.toShort())
                .array(),
        )
    }

    private fun freeDiskBytes(path: String?): Long? =
        try {
            StatFs(path ?: filesDir.absolutePath).availableBytes
        } catch (_: Exception) {
            null
        }

    private fun networkStatus(): Map<String, Boolean> {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return mapOf("connected" to true, "metered" to false, "constrained" to false)
        val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
        val connected = capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        val constrained =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                manager.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
        return mapOf(
            "connected" to connected,
            "metered" to manager.isActiveNetworkMetered,
            "constrained" to constrained,
        )
    }

    /// Marks the copy sensitive so the clipboard preview and keyboards that
    /// show clipboard history hide it.
    private fun copySensitive(text: String): Boolean {
        val manager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
        val clip = ClipData.newPlainText("Local Whisper", text)
        clip.description.extras =
            PersistableBundle().apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                } else {
                    putBoolean("android.content.extra.IS_SENSITIVE", true)
                }
            }
        manager.setPrimaryClip(clip)
        return true
    }

    // Keys are encrypted with an AES key that lives in the Android Keystore
    // and cannot be exported; only the ciphertext is stored, in a file that
    // is excluded from backups.
    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry(keyAlias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec
                .Builder(keyAlias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private fun secretPrefs(): SharedPreferences = getSharedPreferences(SECRETS_FILE, Context.MODE_PRIVATE)

    private fun saveSecret(
        account: String,
        value: String,
    ) {
        require(account.isNotEmpty() && value.isNotEmpty())
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val sealed = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val saved =
            secretPrefs()
                .edit()
                .putString("key:$account", Base64.encodeToString(sealed, Base64.NO_WRAP))
                .commit()
        check(saved)
    }

    private fun readSecret(account: String): String? {
        if (account.isEmpty()) return null
        val encoded = secretPrefs().getString("key:$account", null) ?: return null
        val sealed = Base64.decode(encoded, Base64.NO_WRAP)
        if (sealed.size <= 12) return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, sealed.copyOfRange(0, 12)))
        return String(cipher.doFinal(sealed.copyOfRange(12, sealed.size)), Charsets.UTF_8)
    }

    private fun deleteSecret(account: String): Boolean {
        if (account.isEmpty()) return false
        val prefs = secretPrefs()
        if (!prefs.contains("key:$account")) return false
        return prefs.edit().remove("key:$account").commit()
    }

    private fun openKeyboardSettings(): Boolean = openIntent(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))

    private fun openAppSettings(): Boolean =
        openIntent(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            },
        )

    private fun openIntent(intent: Intent): Boolean =
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            false
        }

    private fun keyboardStatus(): Map<String, Any> {
        val enabled = isKeyboardEnabled()
        val seen = prefs().getBoolean("keyboardSeen", false)
        val message =
            when {
                seen -> "Local Whisper Keyboard was opened and verified."
                enabled -> "Local Whisper Keyboard is on. Select it in the practice field, then tap Verify."
                else -> "Turn on Local Whisper Keyboard in Android keyboard settings, return here, then verify it in the practice field."
            }
        return mapOf("keyboardSeen" to seen, "message" to message)
    }

    private fun isKeyboardEnabled(): Boolean {
        val manager = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        return manager.enabledInputMethodList.any { info ->
            info.packageName == packageName
        }
    }

    private fun hasMicrophonePermission(): Boolean =
        ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED

    private fun prefs(): SharedPreferences = getSharedPreferences(SETUP_FILE, Context.MODE_PRIVATE)

    companion object {
        const val SETUP_FILE = "local_whisper_setup"
        const val SECRETS_FILE = "local_whisper_secrets"
        const val LATEST_TRANSCRIPT_KEY = "latestTranscript"
    }
}
