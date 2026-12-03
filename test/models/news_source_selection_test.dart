import 'package:flutter_test/flutter_test.dart';
import 'package:yallanews/models/news_source.dart';

void main() {
  final sampleSources = <NewsSource>[
    NewsSource(
      id: 1,
      country: 'Morocco',
      countryCode: 'MA',
      name: 'Hespress',
      url: 'https://www.hespress.com',
      category: 'general_news',
      type: 'digital_news',
      language: 'ar',
      rank: 100,
    ),
    NewsSource(
      id: 2,
      country: 'Egypt',
      countryCode: 'EG',
      name: 'Al Masry Al Youm',
      url: 'https://www.almasryalyoum.com',
      category: 'general_news',
      type: 'digital_news',
      language: 'ar',
      rank: 90,
    ),
    NewsSource(
      id: 3,
      country: 'Tunisia',
      countryCode: 'TN',
      name: 'Mosaique FM',
      url: 'https://www.mosaiquefm.net',
      category: 'general_news',
      type: 'digital_news',
      language: 'ar',
      rank: 80,
    ),
    NewsSource(
      id: 4,
      country: 'France',
      countryCode: 'FR',
      name: 'Le Monde',
      url: 'https://www.lemonde.fr',
      category: 'general_news',
      type: 'digital_news',
      language: 'fr',
      rank: 95,
    ),
    NewsSource(
      id: 5,
      country: 'United States',
      countryCode: 'US',
      name: 'Reuters',
      url: 'https://www.reuters.com',
      category: 'general_news',
      type: 'digital_news',
      language: 'en',
      rank: 90,
    ),
  ];

  group('NewsSource.selectForPreferences', () {
    test('prefers country + language sources when available (Egypt + ar)', () {
      final result = NewsSource.selectForPreferences(
        sampleSources,
        language: 'ar',
        countryCode: 'EG',
      );
      expect(result.map((s) => s.name).toList(), ['Al Masry Al Youm']);
    });

    test('falls back to all sources for selected language when country has no sources', () {
      final result = NewsSource.selectForPreferences(
        sampleSources,
        language: 'ar',
        countryCode: 'SA',
      );
      expect(
        result.map((s) => s.name).toList(),
        ['Hespress', 'Al Masry Al Youm', 'Mosaique FM'],
      );
    });

    test('vice versa: falls back to country sources when language has no sources', () {
      final result = NewsSource.selectForPreferences(
        sampleSources,
        language: 'tr',
        countryCode: 'EG',
      );
      expect(result.map((s) => s.name).toList(), ['Al Masry Al Youm']);
    });

    test('falls back to all sources when neither language nor country matches', () {
      final result = NewsSource.selectForPreferences(
        sampleSources,
        language: 'de',
        countryCode: 'DE',
      );
      expect(result.length, sampleSources.length);
      expect(result.first.name, 'Hespress');
    });

    test('handles case-insensitive countryCode and regional language tags', () {
      final result = NewsSource.selectForPreferences(
        sampleSources,
        language: 'ar_EG',
        countryCode: 'eg',
      );
      expect(result.map((s) => s.name).toList(), ['Al Masry Al Youm']);
    });

    test('matches multi-language comma-separated source language', () {
      final bilingual = [
        ...sampleSources,
        NewsSource(
          id: 6,
          country: 'Egypt',
          countryCode: 'EG',
          name: 'Daily News Egypt',
          url: 'https://www.dailynewsegypt.com',
          category: 'general_news',
          type: 'digital_news',
          language: 'en,ar',
          rank: 75,
        ),
      ];
      final result = NewsSource.selectForPreferences(
        bilingual,
        language: 'en',
        countryCode: 'EG',
      );
      expect(result.map((s) => s.name).toList(), ['Daily News Egypt']);
    });
  });
}
