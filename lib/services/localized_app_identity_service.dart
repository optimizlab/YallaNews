import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_settings.dart';

/// Centralized, configurable localized application identity for YallaNews.
///
/// Resolves the application name from the currently selected language
/// ([AppSettings]) and coordinates native launcher-name updates on Android
/// (via activity aliases) and iOS (via localized InfoPlist.strings, where
/// runtime renaming is not supported by the operating system).
///
/// The service deliberately reuses [AppSettings] as the single source of
/// truth for the selected language instead of maintaining independent state.
class LocalizedAppIdentityService extends ChangeNotifier {
  LocalizedAppIdentityService._internal();
  static final LocalizedAppIdentityService instance =
      LocalizedAppIdentityService._internal();

  static const MethodChannel _channel =
      MethodChannel('inoov.app.yallanews/app_identity');

  /// Application name used for Arabic.
  static const String _arabicName = 'يلا نيوز';

  /// Application name used for all Latin-based languages (default).
  static const String _latinName = 'YallaNews';

  /// Language codes that use the Arabic naming.
  static const Set<String> _arabicLanguages = {'ar'};

  String? _lastAppliedName;
  bool _initialized = false;

  /// Whether the service has been initialized.
  bool get initialized => _initialized;

  /// The currently selected language code, or null if not yet loaded.
  String? get currentLanguageCode => AppSettings.instance.locale?.languageCode;

  /// Whether the currently selected language uses Arabic naming.
  bool get currentIsArabic =>
      isArabicLanguage(currentLanguageCode ?? '');

  /// The resolved application name for the currently selected language.
  String get currentAppName =>
      currentLanguageCode != null
          ? resolveAppName(currentLanguageCode!)
          : _latinName;

  /// Resolve the application name for a given [languageCode].
  ///
  /// Arabic returns 'يلا نيوز'; every other language returns 'YallaNews'.
  String resolveAppName(String languageCode) {
    final code = languageCode.toLowerCase();
    return _arabicLanguages.contains(code) ? _arabicName : _latinName;
  }

  /// Whether [languageCode] uses the Arabic naming.
  bool isArabicLanguage(String languageCode) =>
      _arabicLanguages.contains(languageCode.toLowerCase());

  /// Initialize the service: bind to [AppSettings] and apply the persisted
  /// identity at application startup.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    AppSettings.instance.addListener(_onSettingsChanged);
    await applyLauncherIdentity(currentLanguageCode);
  }

  void _onSettingsChanged() {
    // Notify UI components so the title / identity areas rebuild.
    notifyListeners();
    // Synchronize launcher identity after language changes.
    unawaited(applyLauncherIdentity(currentLanguageCode));
  }

  /// Apply the launcher identity for [languageCode].
  ///
  /// Skips the native call entirely when the selected identity has not
  /// changed, and reports failures instead of silently swallowing them.
  Future<bool> applyLauncherIdentity(String? languageCode) async {
    if (languageCode == null) return false;
    final name = resolveAppName(languageCode);
    if (_lastAppliedName == name) return true;
    if (!Platform.isAndroid) {
      // iOS does not support runtime launcher renaming; the localized
      // InfoPlist.strings handles install-time localization only.
      _lastAppliedName = name;
      return true;
    }
    try {
      await _channel.invokeMethod<void>('setLauncherName', <String, dynamic>{
        'languageCode': languageCode,
        'appName': name,
      });
      _lastAppliedName = name;
      return true;
    } catch (e, stack) {
      debugPrint(
        '[LocalizedAppIdentityService] Failed to set launcher name: $e\n$stack',
      );
      return false;
    }
  }

  /// Force re-application of the current identity (e.g. after an upgrade or
  /// first install) even if it appears unchanged.
  Future<void> reapply() async {
    final code = currentLanguageCode;
    _lastAppliedName = null;
    await applyLauncherIdentity(code);
  }
}
