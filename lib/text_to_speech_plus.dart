import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

typedef ErrorHandler = void Function(dynamic message);
typedef ProgressHandler = void Function(
    String text, int start, int end, String word, String type);
typedef AmplitudeHandler = void Function(double amplitude);

const String iosAudioCategoryOptionsKey = 'iosAudioCategoryOptionsKey';
const String iosAudioCategoryKey = 'iosAudioCategoryKey';
const String iosAudioModeKey = 'iosAudioModeKey';
const String iosAudioCategoryAmbientSolo = 'iosAudioCategoryAmbientSolo';
const String iosAudioCategoryAmbient = 'iosAudioCategoryAmbient';
const String iosAudioCategoryPlayback = 'iosAudioCategoryPlayback';
const String iosAudioCategoryPlaybackAndRecord =
    'iosAudioCategoryPlaybackAndRecord';

const String iosAudioCategoryOptionsMixWithOthers =
    'iosAudioCategoryOptionsMixWithOthers';
const String iosAudioCategoryOptionsDuckOthers =
    'iosAudioCategoryOptionsDuckOthers';
const String iosAudioCategoryOptionsInterruptSpokenAudioAndMixWithOthers =
    'iosAudioCategoryOptionsInterruptSpokenAudioAndMixWithOthers';
const String iosAudioCategoryOptionsAllowBluetooth =
    'iosAudioCategoryOptionsAllowBluetooth';
const String iosAudioCategoryOptionsAllowBluetoothA2DP =
    'iosAudioCategoryOptionsAllowBluetoothA2DP';
const String iosAudioCategoryOptionsAllowAirPlay =
    'iosAudioCategoryOptionsAllowAirPlay';
const String iosAudioCategoryOptionsDefaultToSpeaker =
    'iosAudioCategoryOptionsDefaultToSpeaker';

const String iosAudioModeDefault = 'iosAudioModeDefault';
const String iosAudioModeGameChat = 'iosAudioModeGameChat';
const String iosAudioModeMeasurement = 'iosAudioModeMeasurement';
const String iosAudioModeMoviePlayback = 'iosAudioModeMoviePlayback';
const String iosAudioModeSpokenAudio = 'iosAudioModeSpokenAudio';
const String iosAudioModeVideoChat = 'iosAudioModeVideoChat';
const String iosAudioModeVideoRecording = 'iosAudioModeVideoRecording';
const String iosAudioModeVoiceChat = 'iosAudioModeVoiceChat';
const String iosAudioModeVoicePrompt = 'iosAudioModeVoicePrompt';

enum TextToSpeechPlatform { android, ios }

/// Audio session category identifiers for iOS.
enum IosAudioCategory {
  ambientSolo,
  ambient,
  playback,
  playAndRecord,
}

/// Audio session mode identifiers for iOS.
enum IosAudioMode {
  defaultMode,
  gameChat,
  measurement,
  moviePlayback,
  spokenAudio,
  videoChat,
  videoRecording,
  voiceChat,
  voicePrompt,
}

/// Audio session category options for iOS.
enum IosAudioCategoryOptions {
  mixWithOthers,
  duckOthers,
  interruptSpokenAudioAndMixWithOthers,
  allowBluetooth,
  allowBluetoothA2DP,
  allowAirPlay,
  defaultToSpeaker,
}

class SpeechRateValidRange {
  final double min;
  final double normal;
  final double max;
  final TextToSpeechPlatform platform;

  SpeechRateValidRange(this.min, this.normal, this.max, this.platform);
}

class TextToSpeechPlus {
  static const MethodChannel _channel = MethodChannel('text_to_speech_plus');

  VoidCallback? _startHandler;
  VoidCallback? _completionHandler;
  VoidCallback? _pauseHandler;
  VoidCallback? _continueHandler;
  VoidCallback? _cancelHandler;
  ProgressHandler? _progressHandler;
  ErrorHandler? _errorHandler;
  AmplitudeHandler? _amplitudeHandler;
  VoidCallback? _queueFinishedHandler;
  VoidCallback? _voiceChangedHandler;
  ProgressHandler? _sentenceStartHandler;
  ProgressHandler? _sentenceEndHandler;

  TextToSpeechPlus() {
    _channel.setMethodCallHandler(_platformCallHandler);
  }

  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) async =>
      await _channel.invokeMethod('awaitSpeakCompletion', awaitCompletion);

  Future<dynamic> awaitSynthCompletion(bool awaitCompletion) async =>
      await _channel.invokeMethod('awaitSynthCompletion', awaitCompletion);

  Future<dynamic> speak(String text,
      {bool focus = false,
      bool isSsml = false,
      bool enqueue = false,
      String? style,
      String? emotion,
      Map<String, String>? voice,
      List<String>? audioEffects,
      Map<String, dynamic>? readingOptions,
      bool autoDetectLanguage = false}) async {
    
    var finalText = text;
    var finalIsSsml = isSsml;
    Map<String, String>? finalVoice = voice;

    // 1. Automatic Language Detection
    if (autoDetectLanguage && voice == null) {
        final String? detectedLocale = await _channel.invokeMethod<String>('detectLanguage', text);
        if (detectedLocale != null) {
            // Try to find a matching voice for the detected locale
            final List<dynamic>? voices = await this.voices;
            final match = voices?.firstWhere(
                (v) => v['locale'].toString().startsWith(detectedLocale),
                orElse: () => null
            );
            if (match != null) {
                finalVoice = (match as Map<dynamic, dynamic>).map((key, value) => MapEntry(key.toString(), value.toString())).cast<String, String>();
            }
        }
    }

    // 2. Handle Playback Speed Curves and Reading Modes via SSML generation
    if (readingOptions != null && !isSsml) {
      finalIsSsml = true;
      finalText = _applyReadingOptions(text, readingOptions);
    }

    final Map<String, dynamic> params = <String, dynamic>{
      "text": finalText,
      "isSsml": finalIsSsml,
      "enqueue": enqueue,
      if (style != null) "style": style,
      if (emotion != null) "emotion": emotion,
      if (finalVoice != null) "voice": finalVoice,
      if (audioEffects != null) "audioEffects": audioEffects,
    };

    if (!kIsWeb && Platform.isAndroid) {
      params["focus"] = focus;
      return await _channel.invokeMethod('speak', params);
    } else {
      return await _channel.invokeMethod('speak', params);
    }
  }

  String _applyReadingOptions(String text, Map<String, dynamic> options) {
    var result = text;
    
    // 1. Punctuation Pauses (adds extra delay after punctuation)
    if (options.containsKey('punctuationDelay')) {
      final delay = options['punctuationDelay']; // e.g., "300ms"
      result = result.replaceAllMapped(RegExp(r'([,.!?])'), (match) {
        return '${match.group(0)}<break time="$delay"/>';
      });
    }

    // 2. Reading Modes (pre-configured prosody curves)
    if (options.containsKey('mode')) {
      switch (options['mode']) {
        case 'storytelling':
          result = '<prosody rate="slow" pitch="medium" contour="(0%,+20Hz) (10%,-2st) (40%,+10Hz)">$result</prosody>';
          break;
        case 'news':
          result = '<prosody rate="fast" pitch="low">$result</prosody>';
          break;
        case 'whisper':
          result = '<amazon:effect name="whispered">$result</amazon:effect>';
          break;
      }
    }

    // 3. Sentence-level Speed Control
    if (options.containsKey('sentenceRate')) {
        final rate = options['sentenceRate'];
        // Split by sentences but keep delimiters
        final sentences = result.split(RegExp(r'(?<=[.!?])\s+'));
        result = sentences.map((s) => '<prosody rate="$rate">$s</prosody>').join(' ');
    }

    return '<speak>$result</speak>';
  }

  /// Helper method to speak SSML content.
  /// SSML is supported natively on:
  /// - Windows
  /// - Android (when using Google TTS engine)
  /// - iOS 17.0+ / macOS 14.0+
  /// On other platforms/versions, tags will be stripped to provide plain text speech.
  Future<dynamic> speakSsml(String ssml, {bool focus = false}) =>
      speak(ssml, focus: focus, isSsml: true);

  Future<dynamic> pause() async => await _channel.invokeMethod('pause');

  Future<int?> get maxSpeechInputLength async {
    return await _channel.invokeMethod<int?>('getMaxSpeechInputLength');
  }

  Future<dynamic> synthesizeToFile(String text, String fileName,
          {bool isFullPath = false,
          bool isSsml = false,
          Map<String, dynamic>? readingOptions}) async {
    var finalText = text;
    var finalIsSsml = isSsml;

    if (readingOptions != null && !isSsml) {
      finalIsSsml = true;
      finalText = _applyReadingOptions(text, readingOptions);
    }

    return _channel.invokeMethod('synthesizeToFile', <String, dynamic>{
      "text": finalText,
      "fileName": fileName,
      "isFullPath": isFullPath,
      "isSsml": finalIsSsml,
    });
  }

  Future<dynamic> setLanguage(String language) async =>
      await _channel.invokeMethod('setLanguage', language);

  Future<dynamic> setRate(double rate) async =>
      await _channel.invokeMethod('setSpeechRate', rate);

  Future<dynamic> setVolume(double volume) async =>
      await _channel.invokeMethod('setVolume', volume);

  Future<dynamic> setSharedInstance(bool sharedSession) async =>
      await _channel.invokeMethod('setSharedInstance', sharedSession);

  Future<dynamic> setAutoStopSharedSession(bool autoStop) async =>
      await _channel.invokeMethod('autoStopSharedSession', autoStop);

  Future<dynamic> setIosAudioCategory(IosAudioCategory category,
      List<IosAudioCategoryOptions> options,
      [IosAudioMode mode = IosAudioMode.defaultMode]) async {
    const categoryToString = <IosAudioCategory, String>{
      IosAudioCategory.ambientSolo: iosAudioCategoryAmbientSolo,
      IosAudioCategory.ambient: iosAudioCategoryAmbient,
      IosAudioCategory.playback: iosAudioCategoryPlayback,
      IosAudioCategory.playAndRecord: iosAudioCategoryPlaybackAndRecord,
    };
    const optionsToString = {
      IosAudioCategoryOptions.mixWithOthers:
          'iosAudioCategoryOptionsMixWithOthers',
      IosAudioCategoryOptions.duckOthers: 'iosAudioCategoryOptionsDuckOthers',
      IosAudioCategoryOptions.interruptSpokenAudioAndMixWithOthers:
          'iosAudioCategoryOptionsInterruptSpokenAudioAndMixWithOthers',
      IosAudioCategoryOptions.allowBluetooth:
          'iosAudioCategoryOptionsAllowBluetooth',
      IosAudioCategoryOptions.allowBluetoothA2DP:
          'iosAudioCategoryOptionsAllowBluetoothA2DP',
      IosAudioCategoryOptions.allowAirPlay:
          'iosAudioCategoryOptionsAllowAirPlay',
      IosAudioCategoryOptions.defaultToSpeaker:
          'iosAudioCategoryOptionsDefaultToSpeaker',
    };
    const modeToString = <IosAudioMode, String>{
      IosAudioMode.defaultMode: iosAudioModeDefault,
      IosAudioMode.gameChat: iosAudioModeGameChat,
      IosAudioMode.measurement: iosAudioModeMeasurement,
      IosAudioMode.moviePlayback: iosAudioModeMoviePlayback,
      IosAudioMode.spokenAudio: iosAudioModeSpokenAudio,
      IosAudioMode.videoChat: iosAudioModeVideoChat,
      IosAudioMode.videoRecording: iosAudioModeVideoRecording,
      IosAudioMode.voiceChat: iosAudioModeVoiceChat,
      IosAudioMode.voicePrompt: iosAudioModeVoicePrompt,
    };
    if (!Platform.isIOS) return;
    try {
      return await _channel
          .invokeMethod<dynamic>('setIosAudioCategory', <String, dynamic>{
        iosAudioCategoryKey: categoryToString[category],
        iosAudioCategoryOptionsKey:
            options.map((o) => optionsToString[o]).toList(),
        iosAudioModeKey: modeToString[mode],
      });
    } on PlatformException catch (e) {
      print('setIosAudioCategory error: ${e.message}');
    }
  }

  Future<dynamic> setEngine(String engine) async {
    await _channel.invokeMethod('setEngine', engine);
  }

  Future<dynamic> setPitch(double pitch) async =>
      await _channel.invokeMethod('setPitch', pitch);

  Future<dynamic> setVoice(Map<String, String> voice) async =>
      await _channel.invokeMethod('setVoice', voice);

  Future<dynamic> clearVoice() async =>
      await _channel.invokeMethod('clearVoice');

  Future<dynamic> stop() async => await _channel.invokeMethod('stop');

  Future<List<dynamic>?> get languages async {
    return await _channel.invokeMethod('getLanguages');
  }

  Future<List<dynamic>?> get engines async {
    return await _channel.invokeMethod('getEngines');
  }

  Future<String?> get defaultEngine async {
    return await _channel.invokeMethod('getDefaultEngine');
  }

  Future<dynamic> get defaultVoice async {
    return await _channel.invokeMethod('getDefaultVoice');
  }

  Future<List<dynamic>?> get voices async {
    return await _channel.invokeMethod('getVoices');
  }

  Future<bool?> isLanguageAvailable(String language) async =>
      await _channel.invokeMethod('isLanguageAvailable', language);

  Future<bool?> isLanguageInstalled(String language) async =>
      await _channel.invokeMethod('isLanguageInstalled', language);

  Future<dynamic> areLanguagesInstalled(List<String> languages) async =>
      await _channel.invokeMethod('areLanguagesInstalled', languages);

  Future<SpeechRateValidRange> get speechRateValidRange async {
    final validRange = await _channel.invokeMethod('getSpeechRateValidRange')
        as Map<dynamic, dynamic>;
    final min = double.parse(validRange['min'].toString());
    final normal = double.parse(validRange['normal'].toString());
    final max = double.parse(validRange['max'].toString());
    final platformStr = validRange['platform'].toString();
    final platform =
        TextToSpeechPlatform.values.firstWhere((e) => e.name == platformStr);

    return SpeechRateValidRange(min, normal, max, platform);
  }

  Future<dynamic> setSilence(int durationMs) async =>
      await _channel.invokeMethod('setSilence', durationMs);

  Future<dynamic> setQueueMode(int queueMode) async =>
      await _channel.invokeMethod('setQueueMode', queueMode);

  void onStart(VoidCallback callback) => _startHandler = callback;
  void onComplete(VoidCallback callback) => _completionHandler = callback;
  void onContinue(VoidCallback callback) => _continueHandler = callback;
  void onPause(VoidCallback callback) => _pauseHandler = callback;
  void onCancel(VoidCallback callback) => _cancelHandler = callback;
  void onProgress(ProgressHandler callback) => _progressHandler = callback;
  void onError(ErrorHandler callback) => _errorHandler = callback;
  void onAmplitude(AmplitudeHandler callback) => _amplitudeHandler = callback;
  void onQueueFinished(VoidCallback callback) => _queueFinishedHandler = callback;
  void onVoiceChanged(VoidCallback callback) => _voiceChangedHandler = callback;
  void onSentenceStart(ProgressHandler callback) => _sentenceStartHandler = callback;
  void onSentenceEnd(ProgressHandler callback) => _sentenceEndHandler = callback;

  Future<dynamic> _platformCallHandler(MethodCall call) async {
    switch (call.method) {
      case "speak.onStart":
      case "synth.onStart":
        _startHandler?.call();
        break;
      case "speak.onComplete":
      case "synth.onComplete":
        _completionHandler?.call();
        break;
      case "speak.onPause":
        _pauseHandler?.call();
        break;
      case "speak.onContinue":
        _continueHandler?.call();
        break;
      case "speak.onCancel":
        _cancelHandler?.call();
        break;
      case "speak.onError":
      case "synth.onError":
        _errorHandler?.call(call.arguments);
        break;
      case "speak.onAmplitude":
        if (_amplitudeHandler != null) {
          _amplitudeHandler!(double.parse(call.arguments.toString()));
        }
        break;
      case "speak.onQueueFinished":
        _queueFinishedHandler?.call();
        break;
      case "voice.onChanged":
        _voiceChangedHandler?.call();
        break;
      case 'speak.onProgress':
        if (_progressHandler != null || _sentenceStartHandler != null || _sentenceEndHandler != null) {
          final args = call.arguments as Map<dynamic, dynamic>;
          final text = args['text'].toString();
          final start = int.parse(args['start'].toString());
          final end = int.parse(args['end'].toString());
          final word = args['word'].toString();
          final type = args['type']?.toString() ?? 'word';
          
          _progressHandler?.call(text, start, end, word, type);
          
          if (type == 'sentence') {
            _sentenceStartHandler?.call(text, start, end, word, type);
          }
        }
        break;
      default:
        print('Unknown method ${call.method}');
    }
  }

  Future<void> setAudioAttributesForNavigation() async {
    await _channel.invokeMethod('setAudioAttributesForNavigation');
  }
}
