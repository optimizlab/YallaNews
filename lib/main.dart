import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'l10n/app_localizations.dart';
import 'services/analytics_service.dart';
import 'services/app_settings.dart';
import 'services/auth_service.dart';
import 'services/localized_app_identity_service.dart';
import 'services/prayer/athan_service.dart';
import 'services/prayer/adhan_audio_service.dart';
import 'services/prayer/adhan_service.dart';
import 'services/prayer/provider.dart';
import 'services/reward_ad_service.dart';
import 'services/platform_stubs.dart';
import 'services/server_api_service.dart';
import 'services/yalla_engine_service.dart';
import 'services/tts_service.dart';
import 'services/ai_service.dart';
import 'utils/logger.dart';
import 'views/home_page.dart';
import 'views/welcome_page.dart';
import 'views/splash_page.dart';
import 'widgets/mini_audio_player.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ensureTimezoneInitialized();
  final brightness =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;
  SystemChrome.setSystemUIOverlayStyle(
    _systemUiStyle(
      navigationBarColor: brightness == Brightness.dark
          ? const Color(0xFF1E293B)
          : Colors.white,
      statusBarColor: brightness == Brightness.dark
          ? const Color(0xFF1E293B)
          : Colors.white,
      navigationBarIconColor: brightness == Brightness.dark
          ? const Color(0xFFF8FAFC)
          : const Color(0xFF1A1A1A),
      statusBarIconColor: brightness == Brightness.dark
          ? const Color(0xFFF8FAFC)
          : const Color(0xFF1A1A1A),
    ),
  );
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    if (Platform.isWindows) {
      try {
        ffi.DynamicLibrary.open('sqlite3.dll');
      } catch (_) {
        ffi.DynamicLibrary.open(
          '${Directory.current.path}/sqlite3.dll',
        );
      }
    }
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  // Initialize Google Mobile Ads SDK on Android/iOS so banner, native, and
  // rewarded ads can load. PlatformAds.initialize() is a stub on non-mobile
  // platforms; the real SDK init must run here.
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      await MobileAds.instance.initialize();
      Logger.d('Google Mobile Ads SDK initialized', name: 'ADMOB');
    } catch (_) {}
  }
  // Restore the user's login session before the UI is built so a connected
  // user stays logged in across app restarts. Failures here must never block
  // runApp(), otherwise a transient network error on relaunch produces a
  // white screen instead of the UI.
  try {
    await AuthService.instance.init();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'AuthService');
  }
  try {
    await AdhanService.instance.init();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'AdhanService');
  }
  try {
    await AdhanAudioService.instance.init();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'AdhanAudioService');
  }
  // Restore saved preferences (theme mode, locale, ...) before the UI is built
  // so the selected theme is applied on all views from the first frame.
  try {
    await AppSettings.instance.loadSettings();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'AppSettings');
  }
  // Apply the localized application identity for the persisted language at
  // startup (launcher label on Android, in-app title everywhere).
  try {
    await LocalizedAppIdentityService.instance.initialize();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'LocalizedAppIdentityService');
  }
  // Initialize the offline-first Athan system: populate the local database on
  // first install, run monthly sync/recovery, and schedule native alarms from
  // the database. This runs independently of the UI and never triggers an API
  // call as a consequence of opening the Athan screen. Failures are swallowed
  // so a slow/unreachable API cannot white-screen the app on relaunch.
  try {
    await AthanService.instance.initialize();
  } catch (e, stack) {
    Logger.d('$e\n$stack', name: 'AthanService');
  }
  // Initialize the reward ad service so rewarded interstitials can preload and
  // show when users meet engagement thresholds (2+ articles read, 5+ seconds).
  unawaited(RewardAdService.instance.initialize());
  // Initialize the embedded AI engine (yalla_core) so Ask This News can use it
  // for grounded answers. Failures are swallowed — the chat falls back offline.
  unawaited(AIService.instance.initialize().catchError((_) => null));
  runApp(const MyApp());
}

/// Keeps Android's system navigation controls readable against the active
/// application theme. The contrast flag prevents Android 10+ from replacing
/// the requested navigation bar treatment with its own scrim.
SystemUiOverlayStyle _systemUiStyle({
  required Color navigationBarColor,
  required Color statusBarColor,
  required Color navigationBarIconColor,
  required Color statusBarIconColor,
}) {
  return SystemUiOverlayStyle(
    systemNavigationBarColor: navigationBarColor,
    systemNavigationBarDividerColor: navigationBarColor,
    systemNavigationBarIconBrightness: ThemeData.estimateBrightnessForColor(
      navigationBarIconColor,
    ),
    systemNavigationBarContrastEnforced: false,
    statusBarColor: statusBarColor,
    statusBarIconBrightness: ThemeData.estimateBrightnessForColor(
      statusBarIconColor,
    ),
  );
}

class _TTSRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (TTSService.instance.activeDetailPageUrl != null) {
      TTSService.instance.hideDetailPageTemporarily();
    }
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  Widget? _initialPage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppSettings.instance.addListener(_onSettingsChanged);
    AuthService.instance.addListener(_onAuthChanged);
    ServerApiService.startHeartbeat();
    // Real user-behavior analytics (local queue + batched delivery)
    AnalyticsService.instance.init();
    _resolveInitialPage();
  }

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ServerApiService.stopHeartbeat();
    AnalyticsService.instance.dispose();
    AppSettings.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Ship queued behavior events before the app is killed in background
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      AnalyticsService.instance.flush();
    }
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _resolveInitialPage() async {
    final isLoggedIn = AuthService.instance.isLoggedIn;
    final countryConfigured = AppSettings.instance.countryCode.isNotEmpty;
    if (!mounted) return;
    setState(() {
      _initialPage = !countryConfigured
          ? const WelcomePage()
          : isLoggedIn
              ? HomePage(engineService: YallaEngineService())
              : const SplashPage();
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    final locale = settings.locale;
    final textDirection = (locale?.languageCode == 'ar')
        ? TextDirection.rtl
        : TextDirection.ltr;

    return MaterialApp(
      title: LocalizedAppIdentityService.instance.currentAppName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF4F5F7),
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF1A1A1A),
          systemOverlayStyle: _systemUiStyle(
            navigationBarColor: Colors.white,
            statusBarColor: Colors.white,
            navigationBarIconColor: const Color(0xFF1A1A1A),
            statusBarIconColor: const Color(0xFF1A1A1A),
          ),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        iconTheme: const IconThemeData(color: Color(0xFF1A1A1A)),
        textTheme: GoogleFonts.outfitTextTheme().apply(
          bodyColor: const Color(0xFF1A1A1A),
          displayColor: const Color(0xFF1A1A1A),
        ),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFC62828),
          primary: const Color(0xFFC62828),
          secondary: const Color(0xFF8E8E8E),
          surface: Colors.white,
          surfaceContainer: const Color(0xFFF4F5F7),
          surfaceContainerHighest: const Color(0xFFE8E8E8),
          onSurface: const Color(0xFF1A1A1A),
          onSurfaceVariant: const Color(0xFF555555),
        ),
        cardTheme: const CardThemeData(
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        dialogTheme: const DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        popupMenuTheme: const PopupMenuThemeData(
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: Colors.white,
          selectedItemColor: Color(0xFFC62828),
          unselectedItemColor: Color(0xFF555555),
          elevation: 0,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        appBarTheme: AppBarTheme(
          backgroundColor: Color(0xFF1E293B),
          foregroundColor: Color(0xFFF8FAFC),
          systemOverlayStyle: _systemUiStyle(
            navigationBarColor: const Color(0xFF1E293B),
            statusBarColor: const Color(0xFF1E293B),
            navigationBarIconColor: const Color(0xFFF8FAFC),
            statusBarIconColor: const Color(0xFFF8FAFC),
          ),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        iconTheme: const IconThemeData(color: Color(0xFFF8FAFC)),
        textTheme: GoogleFonts.outfitTextTheme().apply(
          bodyColor: const Color(0xFFF1F5F9),
          displayColor: const Color(0xFFF8FAFC),
        ),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF90CAF9),
          primary: const Color(0xFF90CAF9),
          secondary: const Color(0xFF64B5F6),
          surface: const Color(0xFF1E293B),
          surfaceContainer: const Color(0xFF16213E),
          onSurface: const Color(0xFFF1F5F9),
          onSurfaceVariant: const Color(0xFFCBD5E1),
          surfaceContainerHighest: const Color(0xFF334155),
        ),
        cardTheme: const CardThemeData(
          color: Color(0xFF1E293B),
          surfaceTintColor: Colors.transparent,
        ),
        dialogTheme: const DialogThemeData(
          backgroundColor: Color(0xFF1E293B),
          surfaceTintColor: Colors.transparent,
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Color(0xFF1E293B),
          surfaceTintColor: Colors.transparent,
        ),
        popupMenuTheme: const PopupMenuThemeData(
          color: Color(0xFF1E293B),
          surfaceTintColor: Colors.transparent,
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: Color(0xFF1E293B),
          selectedItemColor: Color(0xFF90CAF9),
          unselectedItemColor: Color(0xFFCBD5E1),
          elevation: 0,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFF1E293B),
        ),
      ),
      themeMode: settings.themeMode,
      locale: locale,
      builder: (context, child) {
        final theme = Theme.of(context);
        final appBarColor =
            theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;
        final iconColor =
            theme.appBarTheme.foregroundColor ?? theme.colorScheme.onSurface;
        final navigationBarColor =
            theme.bottomNavigationBarTheme.backgroundColor ??
            theme.appBarTheme.backgroundColor ??
            theme.colorScheme.surface;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _systemUiStyle(
            navigationBarColor: navigationBarColor,
            statusBarColor: appBarColor,
            navigationBarIconColor: iconColor,
            statusBarIconColor: iconColor,
          ),
          child: Directionality(
            textDirection: textDirection,
            child: Stack(
              children: [
                child ?? const SizedBox.shrink(),
                const Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: MiniAudioPlayer(),
                ),
              ],
            ),
          ),
        );
      },
      localizationsDelegates: const [
        AppLocalizationsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('ar'),
        Locale('en'),
        Locale('fr'),
        Locale('tr'),
        Locale('es'),
      ],
      navigatorObservers: <NavigatorObserver>[_TTSRouteObserver()],
      home: _initialPage ?? const SplashPage(),
    );
  }
}
