package com.example.yaad

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity(), TextToSpeech.OnInitListener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var embedder: Embedder? = null
    private var cachedModelPath: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingSpeechResult: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    private fun findModelFile(): File? {
        val dir = getExternalFilesDir(null) ?: return null
        val preferred = File(dir, "embeddinggemma-2-text-270m.litertlm")
        if (preferred.exists() && preferred.isFile) return preferred
        return dir.listFiles()?.firstOrNull { it.isFile && it.name.endsWith(".litertlm") }
    }

    private fun getOrCreateEmbedder(): Embedder? {
        val modelFile = findModelFile() ?: return null
        if (embedder == null || cachedModelPath != modelFile.absolutePath) {
            cachedModelPath = modelFile.absolutePath
            embedder = Embedder(model = modelFile, cacheDir = cacheDir)
        }
        return embedder
    }

    override fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            tts?.language = Locale.getDefault()
            ttsReady = true
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tts = TextToSpeech(applicationContext, this)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.yaad/embedder"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isModelAvailable" -> {
                    val file = findModelFile()
                    val dirPath = getExternalFilesDir(null)?.absolutePath
                        ?: "/sdcard/Android/data/${packageName}/files"
                    result.success(
                        mapOf(
                            "available" to (file != null),
                            "modelPath" to file?.absolutePath,
                            "expectedDir" to dirPath,
                        )
                    )
                }

                "embed" -> {
                    val instance = getOrCreateEmbedder()
                    if (instance == null) {
                        result.error(
                            "MODEL_MISSING",
                            "EmbeddingGemma .litertlm model not found in ${getExternalFilesDir(null)?.absolutePath}",
                            null
                        )
                        return@setMethodCallHandler
                    }
                    val mode = call.argument<String>("mode") ?: "similarity"
                    val text = call.argument<String>("text") ?: ""
                    val title = call.argument<String>("title") ?: ""

                    scope.launch {
                        try {
                            val vec = when (mode) {
                                "query" -> instance.forQuery(text)
                                "document" -> instance.forDocument(title, text)
                                else -> instance.forSimilarity(text)
                            }
                            result.success(
                                mapOf(
                                    "vector" to vec.map { it.toDouble() },
                                    "modelId" to instance.modelId,
                                )
                            )
                        } catch (e: Exception) {
                            result.error("EMBED_FAILED", e.message ?: "Embedding failed", null)
                        }
                    }
                }

                "close" -> {
                    scope.launch {
                        embedder?.close()
                        embedder = null
                        result.success(null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.yaad/reminders"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.POST_NOTIFICATIONS
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    pendingPermissionResult = result
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        1019
                    )
                }

                "scheduleReminder" -> {
                    val message = call.argument<String>("message") ?: "Reminder"
                    val whenIso = call.argument<String>("whenIso") ?: ""
                    val delayMs = (call.argument<Number>("delayMs")?.toLong() ?: 0L).coerceAtLeast(0L)

                    val request = OneTimeWorkRequestBuilder<ReminderWorker>()
                        .setInitialDelay(delayMs, TimeUnit.MILLISECONDS)
                        .setInputData(workDataOf("message" to message))
                        .build()

                    WorkManager.getInstance(applicationContext).enqueueUniqueWork(
                        "reminder $whenIso $message",
                        ExistingWorkPolicy.KEEP,
                        request
                    )
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.yaad/voice"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> {
                    val hasMic = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!hasMic) {
                        pendingSpeechResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            2022
                        )
                        return@setMethodCallHandler
                    }
                    startSpeechRecognizer(result)
                }

                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    if (ttsReady && text.isNotBlank()) {
                        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "yaad")
                    }
                    result.success(null)
                }

                "stopSpeaking" -> {
                    tts?.stop()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 2021) {
            val heard = if (resultCode == Activity.RESULT_OK) {
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
            } else {
                null
            }
            pendingSpeechResult?.success(heard)
            pendingSpeechResult = null
        }
    }

    private fun startSpeechRecognizer(result: MethodChannel.Result) {
        tts?.stop()
        pendingSpeechResult?.success(null)
        pendingSpeechResult = result
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
            )
            putExtra(RecognizerIntent.EXTRA_PROMPT, "Talk to Yaad")
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, 2021)
        } catch (e: Exception) {
            pendingSpeechResult = null
            result.error("NO_STT", "Speech recognizer not available on this device.", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1019) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        } else if (requestCode == 2022) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val res = pendingSpeechResult
            pendingSpeechResult = null
            if (res != null) {
                if (granted) {
                    startSpeechRecognizer(res)
                } else {
                    res.error("MIC_DENIED", "Microphone permission denied.", null)
                }
            }
        }
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        scope.cancel()
        super.onDestroy()
    }
}
