import 'dart:js_interop';

@JS('window.speechSynthesis')
external SpeechSynthesis get synth;

@JS()
extension type SpeechSynthesis._(JSObject _) implements JSObject {
  external void cancel();
  external JSArray<SpeechSynthesisVoice> getVoices();
  external void pause();
  external void resume();
  external void speak(SpeechSynthesisUtterance utterance);
}

@JS()
extension type SpeechSynthesisUtterance._(JSObject _) implements JSObject {
  external SpeechSynthesisUtterance([String text]);

  external String lang;
  external double pitch;
  external double rate;
  external String text;
  external SpeechSynthesisVoice? voice;
  external double volume;

  @JS('onstart')
  external set onStart(JSFunction? value);
  @JS('onend')
  external set onEnd(JSFunction? value);
  @JS('onerror')
  external set onError(JSFunction? value);
  @JS('onpause')
  external set onPause(JSFunction? value);
  @JS('onresume')
  external set onResume(JSFunction? value);
  @JS('onboundary')
  external set onBoundary(JSFunction? value);
}

@JS()
extension type SpeechSynthesisVoice._(JSObject _) implements JSObject {
  @JS('default')
  external bool get isDefault;
  external String get lang;
  @JS('localService')
  external bool get isLocalService;
  external String get name;
}

@JS()
extension type SpeechSynthesisEvent._(JSObject _) implements JSObject {
  external int get charIndex;
  external String get name;
}
