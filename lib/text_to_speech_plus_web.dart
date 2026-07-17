import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:text_to_speech_plus/interop_types.dart';

enum TtsState { playing, stopped, paused }

class TextToSpeechPlusPlugin {
  static const String channelName = "text_to_speech_plus";
  static late MethodChannel _channel;
  
  TtsState _ttsState = TtsState.stopped;
  Completer<void>? _speechCompleter;
  bool _awaitSpeakCompletion = false;
  int _activeUtterances = 0;
  Timer? _timer;

  // Global settings
  double _volume = 1.0;
  double _rate = 1.0;
  double _pitch = 1.0;
  String? _language;
  SpeechSynthesisVoice? _selectedVoice;

  static void registerWith(Registrar registrar) {
    _channel = MethodChannel(channelName, const StandardMethodCodec(), registrar);
    final instance = TextToSpeechPlusPlugin();
    _channel.setMethodCallHandler(instance.handleMethodCall);
  }

  Future<dynamic> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'speak':
        return _handleSpeak(call);
      case 'stop':
        _stop();
        return 1;
      case 'pause':
        _pause();
        return 1;
      case 'setVolume':
        _volume = (call.arguments as num).toDouble();
        return 1;
      case 'setSpeechRate':
        _rate = (call.arguments as num).toDouble();
        return 1;
      case 'setPitch':
        _pitch = (call.arguments as num).toDouble();
        return 1;
      case 'setLanguage':
        _language = call.arguments as String;
        _updateSelectedVoiceFromLang();
        return 1;
      case 'setVoice':
        _setVoice(call.arguments as Map<dynamic, dynamic>);
        return 1;
      case 'getVoices':
        return _getVoices();
      case 'getLanguages':
        return _getLanguages();
      case 'awaitSpeakCompletion':
        _awaitSpeakCompletion = call.arguments as bool;
        return 1;
      case 'isLanguageAvailable':
        return _isLanguageAvailable(call.arguments as String);
      case 'detectLanguage':
        return _detectLanguage(call.arguments as String);
      default:
        throw PlatformException(
          code: 'Unimplemented',
          details: "text_to_speech_plus web: method '${call.method}' not implemented",
        );
    }
  }

  Future<void>? _handleSpeak(MethodCall call) {
    String? text;
    bool isSsml = false;
    bool enqueue = false;
    Map<String, String>? utteranceVoice;

    if (call.arguments is Map<dynamic, dynamic>) {
      final args = call.arguments as Map<dynamic, dynamic>;
      text = args['text'] as String?;
      isSsml = args['isSsml'] as bool? ?? false;
      enqueue = args['enqueue'] as bool? ?? false;
      if (args['voice'] != null) {
        utteranceVoice = Map<String, String>.from(args['voice'] as Map<dynamic, dynamic>);
      }
    } else {
      text = call.arguments as String?;
    }

    if (text == null || text.isEmpty) return null;

    if (!enqueue) {
      _stop();
    }

    if (_awaitSpeakCompletion) {
      _speechCompleter = Completer<void>();
    }

    _speak(text, isSsml, utteranceVoice);

    return _awaitSpeakCompletion ? _speechCompleter?.future : null;
  }

  void _speak(String text, bool isSsml, Map<String, String>? voiceOverride) {
    String finalText = text;
    if (isSsml) {
      finalText = text.replaceAll(RegExp(r'<[^>]*>'), '');
    }

    final utterance = SpeechSynthesisUtterance(finalText);
    
    // Apply defaults
    utterance.volume = _volume;
    utterance.rate = _rate;
    utterance.pitch = _pitch;
    if (_language != null) utterance.lang = _language!;
    if (_selectedVoice != null) utterance.voice = _selectedVoice;

    // Handle per-utterance voice override
    if (voiceOverride != null) {
      final voices = synth.getVoices().toDart;
      for (var i = 0; i < voices.length; i++) {
        final v = voices[i];
        if (v.name == voiceOverride['name'] && v.lang == voiceOverride['locale']) {
          utterance.voice = v;
          utterance.lang = v.lang;
          break;
        }
      }
    }

    _attachListeners(utterance);
    synth.speak(utterance);
  }

  void _attachListeners(SpeechSynthesisUtterance utterance) {
    utterance.onStart = (JSAny? _) {
      _activeUtterances++;
      _ttsState = TtsState.playing;
      _channel.invokeMethod("speak.onStart", null);
      
      // Timer hack for longer utterances (browser limitation)
      if (!(utterance.voice?.isLocalService ?? false)) {
        _timer?.cancel();
        _timer = Timer.periodic(const Duration(seconds: 14), (t) {
          if (_ttsState == TtsState.playing) {
            synth.pause();
            synth.resume();
          } else {
            t.cancel();
          }
        });
      }
    }.toJS;

    utterance.onEnd = (JSAny? _) {
      _activeUtterances--;
      _cleanupUtterance();
      _channel.invokeMethod("speak.onComplete", null);
      if (_activeUtterances <= 0) {
        _activeUtterances = 0;
        _channel.invokeMethod("speak.onQueueFinished", null);
      }
    }.toJS;

    utterance.onError = (JSAny? _) {
      _activeUtterances--;
      _cleanupUtterance();
      _channel.invokeMethod("speak.onError", "Speech synthesis error");
      if (_activeUtterances <= 0) {
        _activeUtterances = 0;
        _channel.invokeMethod("speak.onQueueFinished", null);
      }
    }.toJS;

    utterance.onPause = (JSAny? _) {
      _ttsState = TtsState.paused;
      _channel.invokeMethod("speak.onPause", null);
    }.toJS;

    utterance.onResume = (JSAny? _) {
      _ttsState = TtsState.playing;
      _channel.invokeMethod("speak.onContinue", null);
    }.toJS;

    utterance.onBoundary = (JSAny? event) {
      if (event == null) return;
      final e = event as SpeechSynthesisEvent;
      final text = utterance.text;
      final charIndex = e.charIndex;
      final type = e.name; // 'word' or 'sentence'

      int endIndex = charIndex;
      if (type == 'word') {
        while (endIndex < text.length && !RegExp(r'[\s,.!?]').hasMatch(text[endIndex])) {
          endIndex++;
        }
      } else {
        while (endIndex < text.length) {
          if (RegExp(r'[.!?]').hasMatch(text[endIndex])) {
            if (endIndex + 1 == text.length || RegExp(r'\s').hasMatch(text[endIndex + 1])) {
              endIndex++;
              break;
            }
          }
          endIndex++;
        }
      }

      final word = text.substring(charIndex, endIndex);
      _channel.invokeMethod("speak.onProgress", {
        'text': text,
        'start': charIndex,
        'end': endIndex,
        'word': word,
        'type': type,
      });
    }.toJS;
  }

  void _cleanupUtterance() {
    if (_speechCompleter != null && !_speechCompleter!.isCompleted) {
      _speechCompleter?.complete();
    }
    _speechCompleter = null;
    _timer?.cancel();
    _ttsState = TtsState.stopped;
  }

  void _stop() {
    synth.cancel();
    _activeUtterances = 0;
    _cleanupUtterance();
  }

  void _pause() {
    synth.pause();
  }

  void _updateSelectedVoiceFromLang() {
    if (_language == null) return;
    final voices = synth.getVoices().toDart;
    for (var i = 0; i < voices.length; i++) {
      if (voices[i].lang.toLowerCase().startsWith(_language!.toLowerCase())) {
        _selectedVoice = voices[i];
        break;
      }
    }
  }

  void _setVoice(Map<dynamic, dynamic> voiceMap) {
    final voices = synth.getVoices().toDart;
    for (var i = 0; i < voices.length; i++) {
      final v = voices[i];
      if (v.name == voiceMap['name'] && v.lang == voiceMap['locale']) {
        _selectedVoice = v;
        _channel.invokeMethod("voice.onChanged", null);
        break;
      }
    }
  }

  List<Map<String, String>> _getVoices() {
    return synth.getVoices().toDart.map((v) {
      final name = v.name;
      bool isNeural = name.toLowerCase().contains("neural") || 
                      name.toLowerCase().contains("online") || 
                      name.toLowerCase().contains("natural");
      return {
        "name": name,
        "locale": v.lang,
        "type": isNeural ? "Neural" : (v.isLocalService ? "Standard" : "Network"),
        "is_neural": isNeural ? "1" : "0",
      };
    }).toList();
  }

  List<String> _getLanguages() {
    return synth.getVoices().toDart.map((v) => v.lang).toSet().toList();
  }

  bool _isLanguageAvailable(String lang) {
    return synth.getVoices().toDart.any((v) => v.lang.toLowerCase().startsWith(lang.toLowerCase()));
  }

  String? _detectLanguage(String text) {
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return "hi";
    if (RegExp(r'[\u0600-\u06FF]').hasMatch(text)) return "ar";
    if (RegExp(r'[\u4E00-\u9FFF]').hasMatch(text)) return "zh";
    if (RegExp(r'[\u0400-\u04FF]').hasMatch(text)) return "ru";
    if (RegExp(r'^[\u0000-\u007F]*$').hasMatch(text)) return "en";
    return null;
  }
}
