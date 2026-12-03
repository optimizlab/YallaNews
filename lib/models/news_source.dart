class NewsSource {
  final int id;
  final String country;
  final String countryCode;
  final String name;
  final String url;
  final String category;
  final String type;
  final String language;
  final int rank;
  final int lastCrawled;

  NewsSource({
    required this.id,
    required this.country,
    required this.countryCode,
    required this.name,
    required this.url,
    required this.category,
    required this.type,
    required this.language,
    required this.rank,
    this.lastCrawled = 0,
  });

  factory NewsSource.fromMap(Map<String, dynamic> map) {
    return NewsSource(
      id: map['id'] is int ? map['id'] as int : int.tryParse('${map['id']}') ?? 0,
      country: '${map['country'] ?? ''}',
      countryCode: '${map['country_code'] ?? ''}',
      name: '${map['name'] ?? ''}',
      url: '${map['url'] ?? ''}',
      category: '${map['category'] ?? 'general_news'}',
      type: '${map['type'] ?? 'digital_news'}',
      language: '${map['language'] ?? 'ar'}',
      rank: map['rank'] is int ? map['rank'] as int : int.tryParse('${map['rank']}') ?? 0,
      lastCrawled: map['last_crawled'] is int
          ? map['last_crawled'] as int
          : int.tryParse('${map['last_crawled']}') ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'country': country,
      'country_code': countryCode,
      'name': name,
      'url': url,
      'category': category,
      'type': type,
      'language': language,
      'rank': rank,
      'last_crawled': lastCrawled,
    };
  }

  /// Normalizes a language tag/name (e.g. `'ar_EG'`, `'Arabic'`) to a 2-letter
  /// ISO code when recognized, or lowercase primary subtag otherwise.
  static String normalizeLanguageCode(String language) {
    final normalized = language.trim().toLowerCase().replaceAll('_', '-');
    if (normalized.isEmpty) return '';
    if (normalized.startsWith('ar') || normalized == 'arabic') return 'ar';
    if (normalized.startsWith('es') || normalized == 'spanish') return 'es';
    if (normalized.startsWith('fr') || normalized == 'french') return 'fr';
    if (normalized.startsWith('tr') || normalized == 'turkish') return 'tr';
    if (normalized.startsWith('en') || normalized == 'english') return 'en';
    return normalized.split('-').first;
  }

  /// Selects sources matching the user's preferred [language] and [countryCode]:
  /// 1. If both are provided, prefer sources matching both [language] and [countryCode].
  /// 2. If none match both (e.g. country has no sources), return all sources matching [language].
  /// 3. Vice versa: if none match [language], return all sources matching [countryCode].
  /// 4. If neither matches any source, return all [sources].
  ///
  /// Results are ordered with exact country matches first, then by [rank] descending.
  static List<NewsSource> selectForPreferences(
    List<NewsSource> sources, {
    String? language,
    String? countryCode,
  }) {
    if (sources.isEmpty) return [];

    final normLang = normalizeLanguageCode(language ?? '');
    final normCountry = (countryCode ?? '').trim().toUpperCase();

    bool matchesLanguage(NewsSource s) {
      if (normLang.isEmpty) return true;
      final langs = s.language
          .split(RegExp(r'[,;|]'))
          .map(normalizeLanguageCode)
          .where((l) => l.isNotEmpty);
      return langs.contains(normLang);
    }

    bool matchesCountry(NewsSource s) {
      if (normCountry.isEmpty) return true;
      return s.countryCode.trim().toUpperCase() == normCountry;
    }

    List<NewsSource> matched = [];
    if (normLang.isNotEmpty && normCountry.isNotEmpty) {
      matched = sources
          .where((s) => matchesLanguage(s) && matchesCountry(s))
          .toList();
    }
    if (matched.isEmpty && normLang.isNotEmpty) {
      matched = sources.where(matchesLanguage).toList();
    }
    if (matched.isEmpty && normCountry.isNotEmpty) {
      matched = sources.where(matchesCountry).toList();
    }
    if (matched.isEmpty) {
      matched = List<NewsSource>.from(sources);
    }

    matched.sort((a, b) {
      if (normCountry.isNotEmpty) {
        final aExact = a.countryCode.trim().toUpperCase() == normCountry;
        final bExact = b.countryCode.trim().toUpperCase() == normCountry;
        if (aExact != bExact) return aExact ? -1 : 1;
      }
      return b.rank.compareTo(a.rank);
    });

    return matched;
  }
}
