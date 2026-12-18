import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:yallanews/l10n/app_localizations.dart';
import 'package:yallanews/services/localized_app_identity_service.dart';
import 'package:yallanews/services/yalla_engine_service.dart';
import 'package:yallanews/services/app_settings.dart';
import 'package:yallanews/services/category_service.dart';
import 'package:yallanews/services/ai_service.dart';
import 'package:yallanews/widgets/custom_logo.dart';
import 'home_page.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({Key? key}) : super(key: key);

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  final AIService _aiService = AIService.instance;
  
  int? _downloadProgress;
  bool _isDownloading = false;
  String _status = 'initializing';

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    
    // Start background initialization
    _backgroundInit();
    
    // Auto-download Gemma model if needed (no consent dialog required)
    // Defer heavy AI model download until the user explicitly requests AI features.
    
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => HomePage(engineService: YallaEngineService()),
        ),
      );
    }
  }
  
  Future<void> _backgroundInit() async {
    try {
      // AppSettings already loaded in main(); only warm up categories here.
      await CategoryService.instance.loadCategories();
      await _aiService.initialize();
    } catch (_) {}
  }

  /// Auto-download the Gemma model if not already present. Shows progress UI.
  Future<void> _autoDownloadModel() async {
    try {
      // Skip if AI is already ready
      if (_aiService.isModelLoaded) return;

      // Check if model file already exists
      final modelFileExists = await _aiService.isModelFilePublic(_aiService.currentModel);
      if (modelFileExists) {
        await _aiService.loadModel(_aiService.currentModel);
        return;
      }

      setState(() {
        _isDownloading = true;
        _downloadProgress = 0;
        _status = 'downloadingModel';
      });

      final subscription = _aiService.downloadProgressStream.listen((progress) {
        if (!mounted) return;
        setState(() {
          _downloadProgress = progress.round();
          _status = 'downloadingModel';
        });
      });

      await _aiService.downloadModel(_aiService.currentModel);

      await subscription.cancel();

      if (_aiService.isModelLoaded && mounted) {
        setState(() {
          _isDownloading = false;
          _status = 'ready';
          _downloadProgress = 100;
        });
      } else if (mounted) {
        setState(() {
          _isDownloading = false;
          _status = 'error';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _status = 'error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A2E),
      body: SafeArea(
        child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: 80),
            const YallaNewsLogo(size: 40, color: Colors.white70),
            const SizedBox(height: 32),
            Text(
              LocalizedAppIdentityService.instance.currentAppName,
              style: GoogleFonts.outfit(
                fontSize: 36,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.translate('appTagline'),
              style: GoogleFonts.outfit(
                fontSize: 14,
                color: const Color(0xFF90CAF9),
              ),
            ),
            const SizedBox(height: 48),
            if (_isDownloading) ...[
              SizedBox(
                width: 200,
                child: LinearProgressIndicator(
                  value: (_downloadProgress ?? 0) / 100.0,
                  backgroundColor: const Color(0xFF2A2A4A),
                  valueColor: const AlwaysStoppedAnimation(Color(0xFF64B5F6)),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${l10n.translate(_status)} (${_downloadProgress ?? 0}%)',
                style: GoogleFonts.robotoMono(
                  fontSize: 12,
                  color: const Color(0xFF78909C),
                ),
              ),
            ] else
              Text(
                l10n.translate(_status),
                style: GoogleFonts.robotoMono(
                  fontSize: 12,
                  color: const Color(0xFF78909C),
                ),
              ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(bottom: 32),
              child: Text(
                'v1.0.0',
                style: GoogleFonts.robotoMono(
                  fontSize: 10,
                  color: const Color(0xFF5A5A7A),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
