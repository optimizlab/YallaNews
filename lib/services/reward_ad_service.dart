import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show BuildContext;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/tts_service.dart';

class RewardAdService {
  RewardAdService._internal();
  static final RewardAdService instance = RewardAdService._internal();

  static const String _adUnitId = 'ca-app-pub-2951683509728611/3533646704';

  static const String _prefsKeyLastAdTime = 'reward_ad_last_show_time';
  static const String _prefsKeyAdsShownToday = 'reward_ads_shown_today';
  static const String _prefsKeyAdsShownDate = 'reward_ads_shown_date';
  static const String _prefsKeyUserEngagementScore = 'reward_ad_engagement_score';
  static const String _prefsKeyTotalAdsShown = 'reward_ads_total_shown';
  static const String _prefsKeyTotalRewardsEarned = 'reward_ads_total_rewards';
  static const String _prefsKeyArticlesReadCount = 'reward_ad_articles_read_count';
  static const String _prefsKeyAppStartTime = 'reward_ad_app_start_time';

  static const int _maxAdsPerDay = 10;
  static const int _minEngagementScoreForAd = 0;
  static const int _engagementBoostPerArticleRead = 10;
  static const int _engagementBoostPerAction = 5;
  static const int _engagementDecayPerHour = 2;

  // ── Randomized reward ad trigger ranges ───────────────────────────────────
  static const int _minArticlesPerAd = 2;
  static const int _maxArticlesPerAd = 5;
  static const int _minSecondsPerAd = 45;
  static const int _maxSecondsPerAd = 120;

  final Random _random = Random();
  late int _targetArticlesForNextAd = _rollTargetArticles();
  late int _targetSecondsForNextAd = _rollTargetSeconds();

  RewardedInterstitialAd? _rewardedInterstitialAd;
  bool _isAdLoading = false;
  bool _isInitialized = false;
  int _engagementScore = 0;
  int _adsShownToday = 0;
  int _totalAdsShown = 0;
  int _totalRewardsEarned = 0;
  int _articlesReadCount = 0;
  int _articlesReadSinceLastAd = 0;
  int? _sessionStartTime;
  int? _windowStartTime;

  int _rollTargetArticles() =>
      _minArticlesPerAd +
      _random.nextInt(_maxArticlesPerAd - _minArticlesPerAd + 1);

  int _rollTargetSeconds() =>
      _minSecondsPerAd +
      _random.nextInt(_maxSecondsPerAd - _minSecondsPerAd + 1);

  final StreamController<RewardAdEvent> _eventController =
      StreamController<RewardAdEvent>.broadcast();

  Stream<RewardAdEvent> get events => _eventController.stream;

  bool get isAdReady => _rewardedInterstitialAd != null;
  bool get isLoading => _isAdLoading;
  int get engagementScore => _engagementScore;
  int get adsShownToday => _adsShownToday;
  int get totalAdsShown => _totalAdsShown;
  int get totalRewardsEarned => _totalRewardsEarned;
  int get articlesReadCount => _articlesReadCount;

  /// Returns true when a randomized number of articles have been read and a
  /// randomized amount of time has been spent in the app since session start
  /// (or the previous reward ad).
  bool get shouldShowRewardAdOnRead {
    if (_articlesReadSinceLastAd < _targetArticlesForNextAd) return false;
    final start = _windowStartTime ?? _sessionStartTime;
    if (start == null) return false;
    final elapsed = DateTime.now().millisecondsSinceEpoch - start;
    return elapsed >= _targetSecondsForNextAd * 1000;
  }

  Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;

    await _loadPersistedData();
    await _resetDailyCountersIfNeeded();
    _startEngagementDecayTimer();
    final now = DateTime.now().millisecondsSinceEpoch;
    _sessionStartTime ??= now;
    _windowStartTime ??= now;
    _targetArticlesForNextAd = _rollTargetArticles();
    _targetSecondsForNextAd = _rollTargetSeconds();
    debugPrint(
      '[REWARD AD] Initialized next target: articles=$_targetArticlesForNextAd, seconds=$_targetSecondsForNextAd',
    );
  }

  /// Call when the user finishes reading an article. Increments the read count
  /// and shows a reward ad when randomized thresholds are met.
  ///
  /// [context] is unused — [RewardedInterstitialAd.show] does not require a
  /// BuildContext. It is accepted for API compatibility.
  Future<void> recordArticleRead(BuildContext? context, {
    required String placement,
    VoidCallback? onRewardEarned,
    VoidCallback? onAdDismissed,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _sessionStartTime ??= now;
    _windowStartTime ??= now;
    _articlesReadCount++;
    _articlesReadSinceLastAd++;
    trackUserEngagement(EngagementType.articleRead);
    await _persistData();
    debugPrint(
      '[REWARD AD] Articles read: $_articlesReadSinceLastAd/$_targetArticlesForNextAd (total=$_articlesReadCount), targetSec=$_targetSecondsForNextAd, shouldShow=$shouldShowRewardAdOnRead',
    );
    if (shouldShowRewardAdOnRead) {
      await showAdIfAppropriate(
        placement: placement,
        onRewardEarned: onRewardEarned,
        onAdDismissed: onAdDismissed,
      );
    }
  }

  Future<void> _loadPersistedData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _engagementScore = prefs.getInt(_prefsKeyUserEngagementScore) ?? 0;
      _adsShownToday = prefs.getInt(_prefsKeyAdsShownToday) ?? 0;
      _totalAdsShown = prefs.getInt(_prefsKeyTotalAdsShown) ?? 0;
      _totalRewardsEarned = prefs.getInt(_prefsKeyTotalRewardsEarned) ?? 0;
      _articlesReadCount = prefs.getInt(_prefsKeyArticlesReadCount) ?? 0;
    } catch (_) {}
  }

  Future<void> _persistData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefsKeyUserEngagementScore, _engagementScore);
      await prefs.setInt(_prefsKeyAdsShownToday, _adsShownToday);
      await prefs.setInt(_prefsKeyTotalAdsShown, _totalAdsShown);
      await prefs.setInt(_prefsKeyTotalRewardsEarned, _totalRewardsEarned);
      await prefs.setInt(_prefsKeyArticlesReadCount, _articlesReadCount);
    } catch (_) {}
  }

  Future<void> _resetDailyCountersIfNeeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastDateStr = prefs.getString(_prefsKeyAdsShownDate);
      final today = DateTime.now().toIso8601String().split('T').first;

      if (lastDateStr != today) {
        _adsShownToday = 0;
        await prefs.setString(_prefsKeyAdsShownDate, today);
        await prefs.setInt(_prefsKeyAdsShownToday, 0);
      }
    } catch (_) {}
  }

  void _startEngagementDecayTimer() {
    Timer.periodic(const Duration(hours: 1), (_) {
      _engagementScore = (_engagementScore - _engagementDecayPerHour).clamp(0, 100);
      _persistData();
    });
  }

  void trackUserEngagement(EngagementType type) {
    switch (type) {
      case EngagementType.articleRead:
        _engagementScore = (_engagementScore + _engagementBoostPerArticleRead).clamp(0, 100);
        break;
      case EngagementType.articleShare:
      case EngagementType.articleSave:
      case EngagementType.articleLike:
      case EngagementType.categoryBrowse:
      case EngagementType.searchPerformed:
        _engagementScore = (_engagementScore + _engagementBoostPerAction).clamp(0, 100);
        break;
      case EngagementType.appOpen:
        _engagementScore = (_engagementScore + 5).clamp(0, 100);
        break;
    }
    _persistData();
    _maybePreloadAd();
  }

  Future<bool> _shouldShowAdNow() async {
    debugPrint(
      '[REWARD AD] _shouldShowAdNow: adsShownToday=$_adsShownToday (max=$_maxAdsPerDay), engagement=$_engagementScore (min=$_minEngagementScoreForAd)',
    );
    if (_adsShownToday >= _maxAdsPerDay) {
      debugPrint('[REWARD AD] Blocked: daily limit reached');
      return false;
    }
    if (_engagementScore < _minEngagementScoreForAd) {
      debugPrint('[REWARD AD] Blocked: engagement too low');
      return false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final lastTime = prefs.getInt(_prefsKeyLastAdTime) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      final secondsSinceLastAd = (now - lastTime) / 1000.0;
      debugPrint(
        '[REWARD AD] Last ad time: $lastTime, seconds since: ${secondsSinceLastAd.toStringAsFixed(1)} (target=${_targetSecondsForNextAd}s)',
      );
      if (lastTime > 0 && secondsSinceLastAd < _targetSecondsForNextAd) {
        debugPrint('[REWARD AD] Blocked: randomized interval not elapsed');
        return false;
      }
    } catch (_) {}

    debugPrint('[REWARD AD] All criteria met');
    return true;
  }

  void _maybePreloadAd() {
    if (!_isInitialized) return;
    if (!_isAdLoading && _rewardedInterstitialAd == null) {
      _preloadAd();
    }
  }

  Future<void> _preloadAd() async {
    if (_isAdLoading || _rewardedInterstitialAd != null) return;
    _isAdLoading = true;

    debugPrint('[REWARD AD] Preloading reward interstitial ad: $_adUnitId');

    try {
      final adUnitId = _adUnitId;

      await RewardedInterstitialAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        rewardedInterstitialAdLoadCallback:
            RewardedInterstitialAdLoadCallback(
          onAdLoaded: (RewardedInterstitialAd ad) {
            _rewardedInterstitialAd = ad;
            _isAdLoading = false;
            debugPrint('[REWARD AD] Reward interstitial ad loaded successfully');
            _eventController.add(const RewardAdEvent.loaded());
          },
          onAdFailedToLoad: (LoadAdError error) {
            _isAdLoading = false;
            debugPrint('[REWARD AD] Reward interstitial ad failed to load: $error');
            _eventController.add(RewardAdEvent.failedToLoad(error.toString()));
            Future.delayed(const Duration(minutes: 2), _preloadAd);
          },
        ),
      );
    } catch (_) {
      _isAdLoading = false;
    }
  }

  Future<bool> showAdIfAppropriate({
    BuildContext? context,
    required String placement,
    VoidCallback? onRewardEarned,
    VoidCallback? onAdDismissed,
  }) async {
    debugPrint(
      '[REWARD AD] showAdIfAppropriate: placement=$placement, adsShownToday=$_adsShownToday, engagement=$_engagementScore, rewardedAd==null=${_rewardedInterstitialAd == null}',
    );
    if (!await _shouldShowAdNow()) {
      _eventController.add(RewardAdEvent.notShown('Criteria not met'));
      return false;
    }

    if (_rewardedInterstitialAd == null) {
      await _preloadAd();
      await Future.delayed(const Duration(seconds: 3));
      if (_rewardedInterstitialAd == null) {
        _eventController.add(RewardAdEvent.notShown('Ad not ready'));
        return false;
      }
    }

    final completer = Completer<bool>();

    _rewardedInterstitialAd!.fullScreenContentCallback =
        FullScreenContentCallback(
      onAdShowedFullScreenContent: (ad) {
        _pauseTts();
        _eventController.add(RewardAdEvent.shown(placement));
      },
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _rewardedInterstitialAd = null;
        _recordAdShown();
        _preloadAd();
        _resumeTts();
        onAdDismissed?.call();
        completer.complete(true);
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        ad.dispose();
        _rewardedInterstitialAd = null;
        _eventController.add(RewardAdEvent.failedToShow(error.toString()));
        _preloadAd();
        completer.complete(false);
      },
    );

    _rewardedInterstitialAd!.show(
      onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
        _totalRewardsEarned++;
        _persistData();
        _eventController.add(
          RewardAdEvent.rewardEarned(placement, reward.amount.toInt()),
        );
        debugPrint('[REWARD AD] Reward earned: ${reward.amount}');
        onRewardEarned?.call();
      },
    );

    debugPrint('[REWARD AD] Interstitial ad shown: $placement');
    return completer.future;
  }

  void _recordAdShown() async {
    _adsShownToday++;
    _totalAdsShown++;
    _articlesReadSinceLastAd = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    _windowStartTime = now;
    _targetArticlesForNextAd = _rollTargetArticles();
    _targetSecondsForNextAd = _rollTargetSeconds();
    debugPrint(
      '[REWARD AD] Next ad target rolled: articles=$_targetArticlesForNextAd, seconds=$_targetSecondsForNextAd',
    );

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefsKeyAdsShownToday, _adsShownToday);
      await prefs.setInt(_prefsKeyTotalAdsShown, _totalAdsShown);
      await prefs.setInt(_prefsKeyLastAdTime, now);
    } catch (_) {}

    _persistData();
    _engagementScore = (_engagementScore - 15).clamp(0, 100);
  }

  Future<void> forceShowAd({
    BuildContext? context,
    required String placement,
    VoidCallback? onRewardEarned,
    VoidCallback? onAdDismissed,
  }) async {
    if (_rewardedInterstitialAd == null) {
      await _preloadAd();
      await Future.delayed(const Duration(seconds: 5));
    }

    if (_rewardedInterstitialAd == null) {
      _eventController.add(RewardAdEvent.notShown('Ad not loaded'));
      return;
    }

    _rewardedInterstitialAd!.fullScreenContentCallback =
        FullScreenContentCallback(
      onAdShowedFullScreenContent: (ad) {
        _pauseTts();
        _eventController.add(RewardAdEvent.shown(placement));
      },
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _rewardedInterstitialAd = null;
        _recordAdShown();
        _preloadAd();
        _resumeTts();
        onAdDismissed?.call();
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        ad.dispose();
        _rewardedInterstitialAd = null;
        _eventController.add(RewardAdEvent.failedToShow(error.toString()));
        _preloadAd();
      },
    );

    _rewardedInterstitialAd!.show(
      onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
        _totalRewardsEarned++;
        _persistData();
        _eventController.add(
          RewardAdEvent.rewardEarned(placement, reward.amount.toInt()),
        );
        onRewardEarned?.call();
      },
    );
  }

  void dispose() {
    _rewardedInterstitialAd?.dispose();
    _eventController.close();
    _isInitialized = false;
  }

  /// Pauses TTS playback (keeping position) so a full-screen reward ad plays
  /// without audio competing with the article narration.
  void _pauseTts() {
    try {
      unawaited(TTSService.instance.pause());
    } catch (_) {}
  }

  /// Resumes TTS playback from the last position after the reward ad closes.
  void _resumeTts() {
    try {
      unawaited(TTSService.instance.resume());
    } catch (_) {}
  }
}

enum EngagementType {
  appOpen,
  articleRead,
  articleShare,
  articleSave,
  articleLike,
  categoryBrowse,
  searchPerformed,
}

enum RewardAdEventType {
  loaded,
  shown,
  rewardEarned,
  failedToLoad,
  failedToShow,
  notShown,
}

class RewardAdEvent {
  final RewardAdEventType type;
  final String? placement;
  final String? error;
  final int? rewardAmount;

  const RewardAdEvent.loaded() : this._(type: RewardAdEventType.loaded);

  const RewardAdEvent.shown(String placement)
      : this._(type: RewardAdEventType.shown, placement: placement);

  const RewardAdEvent.rewardEarned(String placement, int rewardAmount)
      : this._(
          type: RewardAdEventType.rewardEarned,
          placement: placement,
          rewardAmount: rewardAmount,
        );

  const RewardAdEvent.failedToLoad(String error)
      : this._(type: RewardAdEventType.failedToLoad, error: error);

  const RewardAdEvent.failedToShow(String error)
      : this._(type: RewardAdEventType.failedToShow, error: error);

  const RewardAdEvent.notShown(String reason)
      : this._(type: RewardAdEventType.notShown, error: reason);

  const RewardAdEvent._({
    required this.type,
    this.placement,
    this.error,
    this.rewardAmount,
  });
}
