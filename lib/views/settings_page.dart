import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../database/news_db.dart';
import '../services/app_settings.dart';
import '../services/tts_service.dart';
import '../l10n/app_localizations.dart';
import '../services/prayer/repository.dart';
import '../services/prayer/athan_service.dart';
import '../services/prayer/scheduler.dart';
import './prayer_times/adhan_settings_widget.dart';
import './prayer_times/prayer_settings_widget.dart';
import './prayer_times/location_selector_widget.dart';
import '../services/auth_service.dart';
import '../services/localized_app_identity_service.dart';

class SettingsPage extends StatefulWidget {
  /// When shown from the root navigation tabs, the parent [Scaffold] already
  /// provides the app bar and bottom navigation.
  final bool embedded;

  const SettingsPage({super.key, this.embedded = false});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _isDarkMode = false;
  bool _isNotificationsEnabled = true;
  bool _isBackgroundCrawlerEnabled = true;
  bool _newsMode = true;
  int _topSourcesCount = 10;
  int _maxUrlsPerSource = 100;
  String _selectedLanguage = 'ar';
  String? _lastSettingsLocale;
  List<dynamic> _ttsVoices = [];
  String? _selectedVoiceName;
  late final PrayerTimesRepository _repository;
  late final AthanScheduler _scheduler;

  @override
  void initState() {
    super.initState();
    _repository = PrayerTimesRepository();
    _scheduler = AthanScheduler();
    _loadSettings();
    _loadTtsSettings();
    _initializeNotifications();
    _lastSettingsLocale = AppSettings.instance.locale?.languageCode;
    AppSettings.instance.addListener(_onAppSettingsChanged);
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_onAppSettingsChanged);
    super.dispose();
  }

  Future<void> _initializeNotifications() async {
    await _scheduler.initialize();
  }

  Future<void> _loadSettings() async {
    final settings = AppSettings.instance;
    final topSourcesCount = await settings.getTopSourcesCount();
    final maxUrlsPerSource = await settings.getMaxUrlsPerSource();
    final backgroundEnabled = await settings.isBackgroundCrawlerEnabled();
    
    if (mounted) {
      setState(() {
        _topSourcesCount = topSourcesCount;
        _maxUrlsPerSource = maxUrlsPerSource;
        _isDarkMode = _isEffectiveDarkMode(context);
        _selectedLanguage = settings.locale?.languageCode ?? 'ar';
        _isNotificationsEnabled = backgroundEnabled;
      });
    }
  }

  Future<void> _loadTtsSettings() async {
    try {
      final voices = await TTSService.instance.getVoices();
      if (mounted) {
        setState(() {
          _ttsVoices = voices
              .map((voice) => Map<String, String>.from(voice))
              .where((voice) {
                final locale = (voice['locale'] ?? '').split(RegExp(r'[-_]')).first.toLowerCase();
                return locale == _selectedLanguage.toLowerCase() && _isSupportedVoice(voice);
              })
              .toList();
          final selectedName = TTSService.instance.selectedVoiceName;
          _selectedVoiceName = selectedName;
          if (_selectedVoiceName == null || !_ttsVoices.any((v) => (v as Map<String, String>)['name'] == _selectedVoiceName)) {
            _selectedVoiceName = _ttsVoices.isNotEmpty ? (_ttsVoices.first as Map<String, String>)['name'] : null;
            if (_selectedVoiceName != null) {
              final voiceMap = _ttsVoices.firstWhere((v) => (v as Map<String, String>)['name'] == _selectedVoiceName) as Map<String, String>;
              unawaited(TTSService.instance.setVoice(voiceMap));
            }
          }
          _newsMode = TTSService.instance.newsMode;
        });
      }
    } catch (e) {
      debugPrint('[SETTINGS] Failed to load TTS voices: $e');
    }
  }

  bool _isSupportedVoice(Map<String, String> voice) {
    final locale = (voice['locale'] ?? '').toLowerCase().replaceAll('_', '-');
    final language = locale.split('-').first;
    return const {'ar', 'fr', 'en', 'tr', 'es'}.contains(language);
  }

  void _onAppSettingsChanged() {
    final currentLocale = AppSettings.instance.locale?.languageCode;
    if (_lastSettingsLocale == currentLocale) return;
    _lastSettingsLocale = currentLocale;
    _loadTtsSettings();
  }

  bool _isEffectiveDarkMode(BuildContext context) {
    final settings = AppSettings.instance;
    if (settings.themeMode == ThemeMode.system) {
      return MediaQuery.of(context).platformBrightness == Brightness.dark;
    }
    return settings.themeMode == ThemeMode.dark;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final content = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  child: Text(
                    l10n.translate('settings'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(
                    l10n.translate('language'),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(fontSize: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 12),
                _buildLanguageOption('ar'),
                const SizedBox(height: 8),
                _buildLanguageOption('en'),
                const SizedBox(height: 8),
                _buildLanguageOption('fr'),
                const SizedBox(height: 8),
                _buildLanguageOption('tr'),
                const SizedBox(height: 8),
                _buildLanguageOption('es'),
                const SizedBox(height: 24),
                _buildToggleOption(
                  l10n.translate('darkMode'),
                  Icons.dark_mode_rounded,
                  _isEffectiveDarkMode(context),
                  (value) async {
                    setState(() => _isDarkMode = value);
                    await AppSettings.instance.setThemeMode(
                      value ? ThemeMode.dark : ThemeMode.light,
                    );
                  },
                ),
                const SizedBox(height: 12),
                _buildToggleOption(
                  l10n.translate('notifications'),
                  Icons.notifications_active_rounded,
                  _isNotificationsEnabled,
                  (value) => setState(() => _isNotificationsEnabled = value),
                ),
                const SizedBox(height: 12),
                _buildToggleOption(
                  l10n.translate('backgroundCrawler'),
                  Icons.download_rounded,
                  _isBackgroundCrawlerEnabled,
                  (value) async {
                    setState(() => _isBackgroundCrawlerEnabled = value);
                    await AppSettings.instance.setBackgroundCrawlerEnabled(value);
                  },
                ),
                const SizedBox(height: 12),
                _buildToggleOption(
                  l10n.translate('newsReaderMode'),
                  Icons.record_voice_over_rounded,
                  _newsMode,
                  (value) async {
                    setState(() => _newsMode = value);
                    await TTSService.instance.setNewsMode(value);
                  },
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(
                    l10n.translate('voiceSelection'),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(fontSize: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 12),
                _buildTtsVoiceOption(),
                const SizedBox(height: 24),
                const AdhanSettingsWidget(),
                const SizedBox(height: 24),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(
                      l10n.translate('cityAndTime'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 12),
                LocationSelectorWidget(
                  repository: _repository,
                  onCitySelected: (city) async {
                    await _repository.setManualLocation(city);
                    await AthanService.instance.syncAndReschedule(city);
                  },
                ),
                const SizedBox(height: 24),
                PrayerSettingsWidget(
                  repository: _repository,
                  scheduler: _scheduler,
                  times: null,
                ),
                const SizedBox(height: 24),
                _buildClearSavedNewsOption(),
                const SizedBox(height: 96),
              ],
            ),
          ),
        ),
      );

    if (widget.embedded) return content;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.translate('settings')),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: content,
    );
  }

  Widget _buildLanguageOption(String languageCode) {
    final l10n = AppLocalizations.of(context);
    final isSelected = _selectedLanguage == languageCode;
    String title;
    String subtitle;

    switch (languageCode) {
      case 'ar':
        title = l10n.translate('languageArabic');
        subtitle = l10n.translate('arabicLanguage');
        break;
      case 'en':
        title = l10n.translate('languageEnglish');
        subtitle = l10n.translate('secondaryLtr');
        break;
      case 'fr':
        title = l10n.translate('languageFrench');
        subtitle = l10n.translate('french');
        break;
      case 'tr':
        title = l10n.translate('languageTurkish');
        subtitle = l10n.translate('turkish');
        break;
      case 'es':
        title = l10n.translate('languageSpanish');
        subtitle = l10n.translate('spanish');
        break;
      default:
        title = languageCode;
        subtitle = '';
    }

    return GestureDetector(
      onTap: () async {
        setState(() => _selectedLanguage = languageCode);
        await AppSettings.instance.setLocale(Locale(languageCode));
        // Synchronize the launcher identity immediately so the home screen
        // reflects the new application name without requiring a restart.
        await LocalizedAppIdentityService.instance.reapply();
        // Persist the language preference on the server so onboarding emails
        // and future communications use the selected language.
        try {
          await AuthService.instance.updateUserLanguage(languageCode);
        } catch (_) {
          // Silently ignore — local preference is already saved.
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.15) : Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.outfit(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(
              isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: isSelected ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToggleOption(String title, IconData icon, bool value, ValueChanged<bool> onChanged) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, size: 22, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface),
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildTtsVoiceOption() {
    final l10n = AppLocalizations.of(context);
    final sorted = _ttsVoices
        .map((voice) => voice as Map<String, String>)
        .where((voice) {
          final locale = (voice['locale'] ?? '').split(RegExp(r'[-_]')).first.toLowerCase();
          return locale == _selectedLanguage.toLowerCase();
        })
        .toList()
      ..sort((a, b) {
        final la = (a['locale'] ?? '').split(RegExp(r'[-_]')).first.toLowerCase();
        final lb = (b['locale'] ?? '').split(RegExp(r'[-_]')).first.toLowerCase();
        final c = la.compareTo(lb);
        if (c != 0) return c;
        return (a['name'] ?? '').compareTo(b['name'] ?? '');
      });

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.record_voice_over_rounded, size: 22, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  l10n.translate('voiceSelection'),
                  style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            dropdownColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14),
            iconEnabledColor: Theme.of(context).colorScheme.onSurface,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              hintText: TTSService.instance.selectedVoiceName ?? AppLocalizations.of(context).translate('voiceSelection'),
              hintStyle: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 14),
            ),
            value: _selectedVoiceName,
            selectedItemBuilder: (context) => sorted.map((voice) {
              final name = voice['name'] ?? l10n.translate('unknownVoice');
              final locale = voice['locale'] ?? '';
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  '$name ($locale)',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14),
                ),
              );
            }).toList(),
            items: sorted.map((voice) {
              final name = voice['name'] ?? l10n.translate('unknownVoice');
              final locale = voice['locale'] ?? '';
              return DropdownMenuItem<String>(
                value: name,
                child: Text('$name ($locale)', style: TextStyle(color: Theme.of(context).colorScheme.onSurface)),
              );
            }).toList(),
            onChanged: (name) async {
              if (name == null) return;
              final voiceMap = _ttsVoices.firstWhere(
                (v) => (v as Map<String, String>)['name'] == name,
                orElse: () => <String, String>{},
              ) as Map<String, String>;
              if (voiceMap.isEmpty) return;
              setState(() => _selectedVoiceName = name);
              await TTSService.instance.setVoice(voiceMap);
              await TTSService.instance.speakPreview();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _clearAllSavedNews() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('clearSavedNews')),
        content: Text(l10n.translate('clearSavedNewsConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.translate('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.translate('confirm')),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await NewsDatabase.instance.clearAllSavedNews();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.translate('savedNewsCleared'))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to clear saved news: $e')),
        );
      }
    }
  }

  Widget _buildClearSavedNewsOption() {
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _clearAllSavedNews,
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          label: Text(
            l10n.translate('clearSavedNews'),
            style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
        ),
      ),
    );
  }
}
