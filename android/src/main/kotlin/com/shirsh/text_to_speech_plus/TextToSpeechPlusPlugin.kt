package com.shirsh.text_to_speech_plus

import android.content.ContentValues
import android.content.Context
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.io.File
import java.lang.reflect.Field
import java.util.ArrayList
import java.util.HashMap
import java.util.Locale
import java.util.MissingResourceException
import java.util.UUID
import android.media.AudioFocusRequest
import android.media.AudioManager

/** TextToSpeechPlusPlugin  */
class TextToSpeechPlusPlugin : MethodCallHandler, FlutterPlugin {
    private var handler: Handler? = null
    private var methodChannel: MethodChannel? = null
    private var speakResult: Result? = null
    private var synthResult: Result? = null
    private var awaitSpeakCompletion = false
    private var speaking = false
    private var awaitSynthCompletion = false
    private var synth = false
    private var context: Context? = null
    private var tts: TextToSpeech? = null
    private val tag = "TTS_PLUS"
    private val pendingMethodCalls = ArrayList<Runnable>()
    private val utterances = HashMap<String, String>()
    private var bundle: Bundle? = null
    private var silencems = 0
    private var lastProgress = 0
    private var currentText: String? = null
    private var pauseText: String? = null
    private var isPaused: Boolean = false
    private var queueMode: Int = TextToSpeech.QUEUE_FLUSH
    private var ttsStatus: Int? = null
    private var selectedEngine: String? = null
    private var engineResult: Result? = null
    private var parcelFileDescriptor: ParcelFileDescriptor? = null
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null

    companion object {
        private const val SILENCE_PREFIX = "SIL_"
        private const val SYNTHESIZE_TO_FILE_PREFIX = "STF_"
    }

    private fun initInstance(messenger: BinaryMessenger, context: Context) {
        this.context = context
        methodChannel = MethodChannel(messenger, "text_to_speech_plus")
        methodChannel!!.setMethodCallHandler(this)
        handler = Handler(Looper.getMainLooper())
        bundle = Bundle()
        tts = TextToSpeech(context, onInitListenerWithoutCallback)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        initInstance(binding.binaryMessenger, binding.applicationContext)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stop()
        tts?.shutdown()
        context = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
    }

    private val utteranceProgressListener: UtteranceProgressListener =
        object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String) {
                if (utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    invokeMethod("synth.onStart", true)
                } else {
                    if (isPaused) {
                        invokeMethod("speak.onContinue", true)
                        isPaused = false
                    } else {
                        Log.d(tag, "Utterance ID has started: $utteranceId")
                        invokeMethod("speak.onStart", true)
                    }
                }
                if (Build.VERSION.SDK_INT < 26) {
                    onProgress(utteranceId, 0, utterances[utteranceId]?.length ?: 0)
                }
            }

            override fun onDone(utteranceId: String) {
                if (utteranceId.startsWith(SILENCE_PREFIX)) return
                if (utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    closeParcelFileDescriptor(false)
                    Log.d(tag, "Utterance ID has completed: $utteranceId")
                    if (awaitSynthCompletion) {
                        synthCompletion(1)
                    }
                    invokeMethod("synth.onComplete", true)
                } else {
                    Log.d(tag, "Utterance ID has completed: $utteranceId")
                    if (awaitSpeakCompletion && queueMode == TextToSpeech.QUEUE_FLUSH) {
                        speakCompletion(1)
                    }
                    invokeMethod("speak.onComplete", true)
                    
                    if (utterances.size == 1) {
                         invokeMethod("speak.onQueueFinished", true)
                    }
                }
                lastProgress = 0
                pauseText = null
                utterances.remove(utteranceId)
                releaseAudioFocus()
            }

            override fun onStop(utteranceId: String, interrupted: Boolean) {
                Log.d(
                    tag,
                    "Utterance ID has been stopped: $utteranceId. Interrupted: $interrupted"
                )
                if (awaitSpeakCompletion) {
                    speaking = false
                }
                if (isPaused) {
                    invokeMethod("speak.onPause", true)
                } else {
                    invokeMethod("speak.onCancel", true)
                }
                releaseAudioFocus()
            }

            private fun onProgress(utteranceId: String?, startAt: Int, endAt: Int) {
                if (utteranceId != null && !utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    val text = utterances[utteranceId] ?: ""
                    val data = HashMap<String, String?>()
                    data["text"] = text
                    data["start"] = startAt.toString()
                    data["end"] = endAt.toString()
                    data["word"] = if (text.isNotEmpty() && endAt <= text.length) text.substring(startAt, endAt) else ""
                    data["type"] = "word"
                    invokeMethod("speak.onProgress", data)
                }
            }

            override fun onRangeStart(utteranceId: String, startAt: Int, endAt: Int, frame: Int) {
                if (!utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    lastProgress = startAt
                    super.onRangeStart(utteranceId, startAt, endAt, frame)
                    onProgress(utteranceId, startAt, endAt)
                }
            }

            @Deprecated("")
            override fun onError(utteranceId: String) {
                if (utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    closeParcelFileDescriptor(true)
                    if (awaitSynthCompletion) {
                        synth = false
                    }
                    invokeMethod("synth.onError", "Error from TextToSpeech (synth)")
                } else {
                    if (awaitSpeakCompletion) {
                        speaking = false
                    }
                    invokeMethod("speak.onError", "Error from TextToSpeech (speak)")
                }
                releaseAudioFocus()
            }

            override fun onError(utteranceId: String, errorCode: Int) {
                if (utteranceId.startsWith(SYNTHESIZE_TO_FILE_PREFIX)) {
                    closeParcelFileDescriptor(true)
                    if (awaitSynthCompletion) {
                        synth = false
                    }
                    invokeMethod("synth.onError", "Error from TextToSpeech (synth) - $errorCode")
                } else {
                    if (awaitSpeakCompletion) {
                        speaking = false
                    }
                    invokeMethod("speak.onError", "Error from TextToSpeech (speak) - $errorCode")
                }
                releaseAudioFocus()
            }
        }

    fun speakCompletion(success: Int) {
        speaking = false
        handler?.post {
            speakResult?.success(success)
            speakResult = null
        }
    }

    fun synthCompletion(success: Int) {
        synth = false
        handler?.post {
            synthResult?.success(success)
            synthResult = null
        }
    }

    private val onInitListenerWithCallback: TextToSpeech.OnInitListener =
        TextToSpeech.OnInitListener { status ->
            synchronized(this@TextToSpeechPlusPlugin) {
                ttsStatus = status
                for (call in pendingMethodCalls) {
                    call.run()
                }
                pendingMethodCalls.clear()
            }

            if (status == TextToSpeech.SUCCESS) {
                tts?.setOnUtteranceProgressListener(utteranceProgressListener)
                try {
                    val locale: Locale = tts?.defaultVoice?.locale ?: Locale.getDefault()
                    if (isLanguageAvailable(locale)) {
                        tts?.language = locale
                    }
                } catch (e: Exception) {
                    Log.e(tag, "getDefaultLocale: " + e.message)
                }

                engineResult?.success(1)
            } else {
                engineResult?.error("TtsError","Failed to initialize TextToSpeech with status: $status", null)
            }
        }

    private val onInitListenerWithoutCallback: TextToSpeech.OnInitListener =
        TextToSpeech.OnInitListener { status ->
            synchronized(this@TextToSpeechPlusPlugin) {
                ttsStatus = status
                for (call in pendingMethodCalls) {
                    call.run()
                }
                pendingMethodCalls.clear()
            }

            if (status == TextToSpeech.SUCCESS) {
                tts?.setOnUtteranceProgressListener(utteranceProgressListener)
                try {
                    val locale: Locale = tts?.defaultVoice?.locale ?: Locale.getDefault()
                    if (isLanguageAvailable(locale)) {
                        tts?.language = locale
                    }
                } catch (e: Exception) {
                    Log.e(tag, "getDefaultLocale: " + e.message)
                }
            } else {
                Log.e(tag, "Failed to initialize TextToSpeech with status: $status")
            }
        }

    override fun onMethodCall(call: MethodCall, result: Result) {
        synchronized(this@TextToSpeechPlusPlugin) {
            if (ttsStatus == null) {
                val suspendedCall = Runnable { onMethodCall(call, result) }
                pendingMethodCalls.add(suspendedCall)
                return
            }
        }
        when (call.method) {
            "speak" -> {
                var text: String = call.argument("text")!!
                val focus: Boolean = call.argument("focus")!!
                val isSsml: Boolean = call.argument("isSsml") ?: false
                val enqueue: Boolean = call.argument("enqueue") ?: false
                val style: String? = call.argument("style")
                val emotion: String? = call.argument("emotion")
                val voice: HashMap<String?, String>? = call.argument("voice")
                
                if (pauseText == null) {
                    pauseText = text
                    currentText = pauseText!!
                }
                if (isPaused) {
                    if (currentText == text) {
                        text = pauseText!!
                    } else {
                        pauseText = text
                        currentText = pauseText!!
                        lastProgress = 0
                    }
                }
                if (speaking && !enqueue) {
                    if (queueMode == TextToSpeech.QUEUE_FLUSH) {
                        result.success(0)
                        return
                    }
                }
                
                if (voice != null) {
                    setVoiceInternal(voice)
                }
                
                var finalText = text
                val effectiveStyle = emotion ?: style
                if (effectiveStyle != null && !isSsml) {
                   finalText = "<speak>$text</speak>" 
                   bundle?.putString("style", effectiveStyle)
                   bundle?.putString("emotion", effectiveStyle)
                }

                val b = speak(finalText, focus, isSsml, enqueue)
                if (!b) {
                    synchronized(this@TextToSpeechPlusPlugin) {
                        val suspendedCall = Runnable { onMethodCall(call, result) }
                        pendingMethodCalls.add(suspendedCall)
                    }
                    return
                }
                if (awaitSpeakCompletion && queueMode == TextToSpeech.QUEUE_FLUSH) {
                    speaking = true
                    speakResult = result
                } else {
                    result.success(1)
                }
            }

            "awaitSpeakCompletion" -> {
                awaitSpeakCompletion = java.lang.Boolean.parseBoolean(call.arguments.toString())
                result.success(1)
            }

            "awaitSynthCompletion" -> {
                awaitSynthCompletion = java.lang.Boolean.parseBoolean(call.arguments.toString())
                result.success(1)
            }

            "getMaxSpeechInputLength" -> {
                result.success(TextToSpeech.getMaxSpeechInputLength())
            }

            "synthesizeToFile" -> {
                val text: String? = call.argument("text")
                if (synth) {
                    result.success(0)
                    return
                }
                val fileName: String? = call.argument("fileName")
                val isFullPath: Boolean? = call.argument("isFullPath")
                synthesizeToFile(text!!, fileName!!, isFullPath!!)
                if (awaitSynthCompletion) {
                    synth = true
                    synthResult = result
                } else {
                    result.success(1)
                }
            }

            "pause" -> {
                isPaused = true
                if (pauseText != null) {
                    pauseText = pauseText?.substring(lastProgress)
                }
                stop()
                result.success(1)
                if (speakResult != null) {
                    speakResult?.success(0)
                    speakResult = null
                }
            }

            "stop" -> {
                isPaused = false
                pauseText = null
                stop()
                lastProgress = 0
                result.success(1)
                if (speakResult != null) {
                    speakResult?.success(0)
                    speakResult = null
                }
            }

            "setEngine" -> {
                val engine: String = call.arguments.toString()
                setEngine(engine, result)
            }

            "setSpeechRate" -> {
                val rate: String = call.arguments.toString()
                tts?.setSpeechRate(rate.toFloat() * 2.0f)
                result.success(1)
            }

            "setVolume" -> {
                val volume: String = call.arguments.toString()
                val vol = volume.toFloat()
                if (vol in (0.0f..1.0f)) {
                    bundle?.putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, vol)
                    result.success(1)
                } else {
                    result.success(0)
                }
            }

            "setPitch" -> {
                val pitch: String = call.arguments.toString()
                val p = pitch.toFloat()
                if (p in (0.5f..2.0f)) {
                    tts?.setPitch(p)
                    result.success(1)
                } else {
                    result.success(0)
                }
            }

            "setLanguage" -> {
                val language: String = call.arguments.toString()
                setLanguage(language, result)
            }

            "getLanguages" -> getLanguages(result)
            "getVoices" -> getVoices(result)
            "getSpeechRateValidRange" -> getSpeechRateValidRange(result)
            "getEngines" -> getEngines(result)
            "getDefaultEngine" -> result.success(tts?.defaultEngine)
            "getDefaultVoice" -> getDefaultVoice(result)
            "setVoice" -> {
                val voice: HashMap<String?, String>? = call.arguments()
                if (setVoiceInternal(voice!!)) result.success(1) else result.success(0)
            }

            "clearVoice" -> {
                tts?.voice = tts?.defaultVoice
                result.success(1)
            }

            "isLanguageAvailable" -> {
                val language: String = call.arguments.toString()
                val locale: Locale = Locale.forLanguageTag(language)
                result.success(isLanguageAvailable(locale))
            }

            "setSilence" -> {
                val silencemsStr: String = call.arguments.toString()
                this.silencems = silencemsStr.toInt()
                result.success(1)
            }

            "setSharedInstance" -> result.success(1)
            "isLanguageInstalled" -> {
                val language: String = call.arguments.toString()
                result.success(isLanguageInstalled(language))
            }

            "areLanguagesInstalled" -> {
                val languages: List<String?>? = call.arguments()
                result.success(areLanguagesInstalled(languages!!))
            }

            "setQueueMode" -> {
                val queueModeStr: String = call.arguments.toString()
                this.queueMode = queueModeStr.toInt()
                result.success(1)
            }

            "setAudioAttributesForNavigation" -> {
                setAudioAttributesForNavigation()
                result.success(1)
            }

            "detectLanguage" -> {
                val text: String = call.arguments.toString()
                result.success(detectLanguage(text))
            }

            else -> result.notImplemented()
        }
    }

    private fun detectLanguage(text: String): String? {
        return when {
            text.any { it in '\u0900'..'\u097F' } -> "hi"
            text.any { it in '\u0600'..'\u06FF' } -> "ar"
            text.any { it in '\u4E00'..'\u9FFF' } -> "zh"
            text.any { it in '\u0400'..'\u04FF' } -> "ru"
            text.all { it.isDigit() || it.isWhitespace() || it in '\u0000'..'\u007F' } -> "en"
            else -> null
        }
    }

    private fun isLanguageAvailable(locale: Locale?): Boolean {
        return tts?.isLanguageAvailable(locale) ?: -1 >= TextToSpeech.LANG_AVAILABLE
    }

    private fun areLanguagesInstalled(languages: List<String?>): Map<String?, Boolean> {
        val result: MutableMap<String?, Boolean> = HashMap()
        for (language in languages) {
            result[language] = isLanguageInstalled(language)
        }
        return result
    }

    private fun isLanguageInstalled(language: String?): Boolean {
        val locale: Locale = Locale.forLanguageTag(language!!)
        if (isLanguageAvailable(locale)) {
            var voiceToCheck: Voice? = null
            for (v in tts?.voices ?: emptySet()) {
                if (v.locale == locale && !v.isNetworkConnectionRequired) {
                    voiceToCheck = v
                    break
                }
            }
            if (voiceToCheck != null) {
                val features: Set<String> = voiceToCheck.features
                return (!features.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED))
            }
        }
        return false
    }

    private fun setEngine(engine: String?, result: Result) {
        ttsStatus = null
        selectedEngine = engine
        engineResult = result
        tts = TextToSpeech(context, onInitListenerWithCallback, engine)
    }

    private fun setLanguage(language: String?, result: Result) {
        val locale: Locale = Locale.forLanguageTag(language!!)
        if (isLanguageAvailable(locale)) {
            tts?.language = locale
            invokeMethod("voice.onChanged", true)
            result.success(1)
        } else {
            result.success(0)
        }
    }

    private fun setVoiceInternal(voice: HashMap<String?, String>): Boolean {
        for (ttsVoice in tts?.voices ?: emptySet()) {
            if (ttsVoice.name == voice["name"] && ttsVoice.locale.toLanguageTag() == voice["locale"]) {
                tts?.voice = ttsVoice
                invokeMethod("voice.onChanged", true)
                return true
            }
        }
        return false
    }

    private fun getDefaultVoice(result: Result) {
        val defaultVoice: Voice? = tts?.defaultVoice
        val voiceMap = HashMap<String, String>()
        if (defaultVoice != null) {
            readVoiceProperties(voiceMap, defaultVoice)
        }
        result.success(voiceMap)
    }

    private fun getVoices(result: Result) {
        val voicesList = ArrayList<HashMap<String, String>>()
        try {
            for (v in tts?.voices ?: emptySet()) {
                val vMap = HashMap<String, String>()
                readVoiceProperties(vMap, v)
                voicesList.add(vMap)
            }
            result.success(voicesList)
        } catch (e: Exception) {
            result.success(null)
        }
    }

    private fun getEngines(result: Result) {
        val engines = ArrayList<String>()
        try {
            for (engineInfo in tts?.engines ?: emptyList()) {
                engines.add(engineInfo.name)
            }
        } catch (e: Exception) {
            Log.d(tag, "getEngines: " + e.message)
        }
        result.success(engines)
    }

    private fun getLanguages(result: Result) {
        val locales = ArrayList<String>()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                for (locale in tts?.availableLanguages ?: emptySet()) {
                    locales.add(locale.toLanguageTag())
                }
            } else {
                for (locale in Locale.getAvailableLocales()) {
                    if (locale.variant.isEmpty() && isLanguageAvailable(locale)) {
                        locales.add(locale.toLanguageTag())
                    }
                }
            }
        } catch (e: Exception) {}
        result.success(locales)
    }

    fun readVoiceProperties(map: MutableMap<String, String>, voice: Voice) {
        map["name"] = voice.name
        map["locale"] = voice.locale.toLanguageTag()
        map["quality"] = when (voice.quality) {
            Voice.QUALITY_VERY_HIGH -> "very high"
            Voice.QUALITY_HIGH -> "high"
            Voice.QUALITY_NORMAL -> "normal"
            Voice.QUALITY_LOW -> "low"
            Voice.QUALITY_VERY_LOW -> "very low"
            else -> "unknown"
        }
        map["network_required"] = if (voice.isNetworkConnectionRequired) "1" else "0"
        val nameLower = voice.name.lowercase()
        val isNeural = nameLower.contains("neural") || nameLower.contains("-network-")
        map["is_neural"] = if (isNeural) "1" else "0"
        map["type"] = if (isNeural) "Neural" else "Standard"

        // Heuristic for gender since Android doesn't always expose it directly in Voice object
        map["gender"] = when {
            nameLower.contains("female") || nameLower.contains("f-") -> "female"
            nameLower.contains("male") || nameLower.contains("m-") -> "male"
            else -> "unknown"
        }
    }

    private fun getSpeechRateValidRange(result: Result) {
        val data = HashMap<String, String>()
        data["min"] = "0"
        data["normal"] = "0.5"
        data["max"] = "1.5"
        data["platform"] = "android"
        result.success(data)
    }

    private fun speak(text: String, focus: Boolean, isSsml: Boolean, enqueue: Boolean): Boolean {
        val uuid: String = UUID.randomUUID().toString()
        utterances[uuid] = text
        return if (ismServiceConnectionUsable(tts)) {
            if(focus) requestAudioFocus()
            val mode = if (enqueue) TextToSpeech.QUEUE_ADD else queueMode
            if (silencems > 0) {
                tts?.playSilentUtterance(silencems.toLong(), TextToSpeech.QUEUE_FLUSH, SILENCE_PREFIX + uuid)
                tts?.speak(text, TextToSpeech.QUEUE_ADD, bundle, uuid) == 0
            } else {
                tts?.speak(text, mode, bundle, uuid) == 0
            }
        } else {
            ttsStatus = null
            tts = TextToSpeech(context, onInitListenerWithoutCallback, selectedEngine)
            false
        }
    }

    private fun stop() {
        if (awaitSynthCompletion) synth = false
        if (awaitSpeakCompletion) speaking = false
        tts?.stop()
    }

    private fun closeParcelFileDescriptor(isError: Boolean)  {
        if (this.parcelFileDescriptor != null)  {
            if (isError) this.parcelFileDescriptor!!.closeWithError("Error synthesizing TTS to file")
            else this.parcelFileDescriptor!!.close()
        }
    }

    private fun synthesizeToFile(text: String, fileName: String, isFullPath: Boolean) {
        val uuid: String = UUID.randomUUID().toString()
        bundle?.putString(TextToSpeech.Engine.KEY_PARAM_UTTERANCE_ID, SYNTHESIZE_TO_FILE_PREFIX + uuid)
        if(isFullPath){
            tts?.synthesizeToFile(text, bundle!!, File(fileName), SYNTHESIZE_TO_FILE_PREFIX + uuid)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val resolver = this.context?.contentResolver
            val contentValues = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "audio/wav")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MUSIC)
            }
            val uri = resolver?.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, contentValues)
            this.parcelFileDescriptor = resolver?.openFileDescriptor(uri!!, "rw")
            tts?.synthesizeToFile(text, bundle!!, parcelFileDescriptor!!, SYNTHESIZE_TO_FILE_PREFIX + uuid)
        } else {
            val musicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
            tts?.synthesizeToFile(text, bundle!!, File(musicDir, fileName), SYNTHESIZE_TO_FILE_PREFIX + uuid)
        }
    }

    private fun invokeMethod(method: String, arguments: Any) {
        handler?.post { methodChannel?.invokeMethod(method, arguments) }
    }

    private fun ismServiceConnectionUsable(tts: TextToSpeech?): Boolean {
        if (tts == null) return false
        try {
            val fields: Array<Field> = tts.javaClass.declaredFields
            for (j in fields.indices) {
                fields[j].isAccessible = true
                if ("mServiceConnection" == fields[j].name && "android.speech.tts.TextToSpeech\$Connection" == fields[j].type.name) {
                    if (fields[j][tts] == null) return false
                }
            }
        } catch (e: Exception) {}
        return true
    }

    private fun setAudioAttributesForNavigation() {
        if (tts != null && Build.VERSION.SDK_INT >= 21) {
            val attr = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            tts?.setAudioAttributes(attr)
        }
    }

    private fun requestAudioFocus() {
        audioManager = context?.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).build()
            audioManager?.requestAudioFocus(audioFocusRequest!!)
        } else {
            @Suppress("DEPRECATION")
            audioManager?.requestAudioFocus(null, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
    }

    private fun releaseAudioFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { audioManager?.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audioManager?.abandonAudioFocus(null)
        }
    }
}
