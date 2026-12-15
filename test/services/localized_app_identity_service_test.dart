import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:yallanews/services/app_settings.dart';
import 'package:yallanews/services/localized_app_identity_service.dart';

void main() {
  SharedPreferences.setMockInitialValues({});

  group('LocalizedAppIdentityService', () {
    setUp(() async {
      await AppSettings.instance.setLocale(const Locale('en'));
    });

    test('resolveAppName returns Arabic name for ar', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('ar'),
        'يلا نيوز',
      );
    });

    test('resolveAppName returns Latin name for English', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('en'),
        'YallaNews',
      );
    });

    test('resolveAppName returns Latin name for French', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('fr'),
        'YallaNews',
      );
    });

    test('resolveAppName returns Latin name for Spanish', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('es'),
        'YallaNews',
      );
    });

    test('resolveAppName returns Latin name for Turkish', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('tr'),
        'YallaNews',
      );
    });

    test('resolveAppName returns Latin name for unsupported languages', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('de'),
        'YallaNews',
      );
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('it'),
        'YallaNews',
      );
      expect(
        LocalizedAppIdentityService.instance.resolveAppName(''),
        'YallaNews',
      );
    });

    test('resolveAppName is case-insensitive', () {
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('AR'),
        'يلا نيوز',
      );
      expect(
        LocalizedAppIdentityService.instance.resolveAppName('Ar'),
        'يلا نيوز',
      );
    });

    test('isArabicLanguage returns true only for ar', () {
      expect(
        LocalizedAppIdentityService.instance.isArabicLanguage('ar'),
        true,
      );
      expect(
        LocalizedAppIdentityService.instance.isArabicLanguage('en'),
        false,
      );
      expect(
        LocalizedAppIdentityService.instance.isArabicLanguage('fr'),
        false,
      );
    });

    test('currentAppName reflects the selected language', () async {
      await AppSettings.instance.setLocale(const Locale('ar'));
      expect(
        LocalizedAppIdentityService.instance.currentAppName,
        'يلا نيوز',
      );
      expect(
        LocalizedAppIdentityService.instance.currentIsArabic,
        true,
      );

      await AppSettings.instance.setLocale(const Locale('en'));
      expect(
        LocalizedAppIdentityService.instance.currentAppName,
        'YallaNews',
      );
      expect(
        LocalizedAppIdentityService.instance.currentIsArabic,
        false,
      );
    });

    test('currentLanguageCode reads from AppSettings', () async {
      await AppSettings.instance.setLocale(const Locale('fr'));
      expect(
        LocalizedAppIdentityService.instance.currentLanguageCode,
        'fr',
      );
    });
  });
}
