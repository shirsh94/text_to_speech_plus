import 'dart:js_interop';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

@JS('window.navigator.language')
external JSString get _browserPrimaryLanguageJS;

@JS('window.navigator.languages')
external JSArray<JSString>? get _browserLanguagesJS;

/// Fetches the browser's most specific preferred language and region code.
String? getBrowserLanguage() {
  String? lang;

  // Try navigator.language first
  try {
    final primaryLang = _browserPrimaryLanguageJS.toDart;
    if (kDebugMode) {
      debugPrint('getBrowserLanguage-primaryLang: $primaryLang');
    }
    if (primaryLang.contains('-')) return primaryLang;
    lang = primaryLang;
  } catch (_) {/* ignore */}

  // Try navigator.languages next
  try {
    final languagesJS = _browserLanguagesJS;
    if (languagesJS != null) {
      final langs = languagesJS.toDart;
      if (langs.isNotEmpty) {
        final topLang = langs[0].toDart;
        if (kDebugMode) {
          debugPrint('getBrowserLanguage-topLang: $topLang');
        }
        if (lang != null && !lang.contains('-') && topLang.contains('-')) {
          return topLang;
        }
        lang ??= topLang;

        final browserLanguages = langs.map((e) => e.toDart).toList();
        if (kDebugMode) {
          debugPrint('getBrowserLanguage-browserLanguages: $browserLanguages');
        }
        for (final langEntry in browserLanguages) {
          if (langEntry.startsWith('$lang-')) {
            if (kDebugMode) {
              debugPrint('Found more specific in languages: $langEntry');
            }
            lang = langEntry;
            break;
          }
        }
      }
    }
  } catch (_) {/* ignore */}

  return lang;
}
