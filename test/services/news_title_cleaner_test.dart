import 'package:flutter_test/flutter_test.dart';
import 'package:yallanews/services/news_title_cleaner.dart';

void main() {
  group('NewsTitleCleaner — examples and dynamic attribution', () {
    test('cleans Arabic newspaper attribution with | separator', () {
      const inputs = [
        'مهنيو النسيج يضعون خارطة طريق لتحديث الصناعة المغربية في أفق 2035 | جريدة الصباح',
        'الرجاء لتصحيح المسار والجيش الملكي لتعزيز موقعه في الكنفدرالية | جريدة الصباح',
        'عبد الكبير طبيح نقيبا جديدا لهيأة المحامين بالبيضاء | جريدة الصباح',
      ];
      const expected = [
        'مهنيو النسيج يضعون خارطة طريق لتحديث الصناعة المغربية في أفق 2035',
        'الرجاء لتصحيح المسار والجيش الملكي لتعزيز موقعه في الكنفدرالية',
        'عبد الكبير طبيح نقيبا جديدا لهيأة المحامين بالبيضاء',
      ];

      for (int i = 0; i < inputs.length; i++) {
        final res = NewsTitleCleaner.clean(inputs[i]);
        expect(res.cleanedTitle, expected[i]);
        expect(res.attributionDetected, isTrue);
        expect(res.attributionText, 'جريدة الصباح');
        expect(res.confidence, TitleCleaningConfidence.high);
        expect(res.cleaningApplied, isTrue);
      }
    });

    test('cleans unseen/unknown short brand attribution like BBnews', () {
      final res = NewsTitleCleaner.clean('حملات مبكرة بمزاعم غدر | BBnews');
      expect(res.cleanedTitle, 'حملات مبكرة بمزاعم غدر');
      expect(res.attributionDetected, isTrue);
      expect(res.attributionText, 'BBnews');
      expect(res.confidence, TitleCleaningConfidence.high);
      expect(res.cleaningApplied, isTrue);
    });

    test('cleans completely unknown publisher using source metadata', () {
      final res = NewsTitleCleaner.clean(
        'Global energy summit opens new clean-tech corridor - HorizonWire',
        sourceName: 'HorizonWire',
        sourceUrl: 'https://horizonwire.org/energy-summit',
      );
      expect(res.cleanedTitle, 'Global energy summit opens new clean-tech corridor');
      expect(res.attributionDetected, isTrue);
      expect(res.attributionText, 'HorizonWire');
      expect(res.confidence, TitleCleaningConfidence.high);
      expect(res.cleaningApplied, isTrue);
    });

    test('cleans website domains and URLs across separators', () {
      final res1 = NewsTitleCleaner.clean(
        'Central bank holds benchmark interest rate steady | www.example.com',
      );
      expect(res1.cleanedTitle, 'Central bank holds benchmark interest rate steady');
      expect(res1.confidence, TitleCleaningConfidence.high);
      expect(res1.cleaningApplied, isTrue);

      final res2 = NewsTitleCleaner.clean(
        'New rail link connects northern port cities - portal-news.ma',
      );
      expect(res2.cleanedTitle, 'New rail link connects northern port cities');
      expect(res2.confidence, TitleCleaningConfidence.high);
      expect(res2.cleaningApplied, isTrue);
    });

    test('cleans French and English publisher names', () {
      final fr = NewsTitleCleaner.clean(
        'Le secteur automobile enregistre une hausse historique des exportations — Le Quotidien Éco',
      );
      expect(
        fr.cleanedTitle,
        'Le secteur automobile enregistre une hausse historique des exportations',
      );
      expect(fr.confidence, TitleCleaningConfidence.high);
      expect(fr.cleaningApplied, isTrue);

      final en = NewsTitleCleaner.clean(
        'Parliament approves digital infrastructure bill • Morning Herald',
      );
      expect(en.cleanedTitle, 'Parliament approves digital infrastructure bill');
      expect(en.confidence, TitleCleaningConfidence.high);
      expect(en.cleaningApplied, isTrue);
    });

    test('handles different separators (», •, —, (), leading Publisher:)', () {
      final guillemet = NewsTitleCleaner.clean(
        'ارتفاع قياسي في صادرات الفوسفاط المغربي » بوابة الاقتصاد',
      );
      expect(guillemet.cleanedTitle, 'ارتفاع قياسي في صادرات الفوسفاط المغربي');
      expect(guillemet.cleaningApplied, isTrue);

      final parens = NewsTitleCleaner.clean(
        'افتتاح معرض الكتاب الدولي بالرباط بمشاركة واسعة (وكالة الأنباء)',
      );
      expect(parens.cleanedTitle, 'افتتاح معرض الكتاب الدولي بالرباط بمشاركة واسعة');
      expect(parens.cleaningApplied, isTrue);

      final leading = NewsTitleCleaner.clean(
        'Daily Chronicle: Tech ministers agree on cross-border AI standards',
        sourceName: 'Daily Chronicle',
      );
      expect(
        leading.cleanedTitle,
        'Tech ministers agree on cross-border AI standards',
      );
      expect(leading.attributionText, 'Daily Chronicle');
      expect(leading.confidence, TitleCleaningConfidence.high);
      expect(leading.cleaningApplied, isTrue);
    });
  });

  group('NewsTitleCleaner — preservation & confidence safeguards', () {
    test('preserves legitimate colon, numbers, and years while removing attribution', () {
      final res = NewsTitleCleaner.clean(
        'المغرب 2035: خارطة طريق جديدة | جريدة الصباح',
      );
      expect(res.cleanedTitle, 'المغرب 2035: خارطة طريق جديدة');
      expect(res.attributionText, 'جريدة الصباح');
      expect(res.confidence, TitleCleaningConfidence.high);
      expect(res.cleaningApplied, isTrue);
    });

    test('does not mistake legitimate colon clause or year for attribution', () {
      final res = NewsTitleCleaner.clean('المغرب 2035: خارطة طريق جديدة');
      expect(res.cleanedTitle, 'المغرب 2035: خارطة طريق جديدة');
      expect(res.cleaningApplied, isFalse);
      expect(res.confidence, isNot(TitleCleaningConfidence.high));
    });

    test('preserves headlines with multiple clauses and quoted statements', () {
      final quoted = NewsTitleCleaner.clean(
        'وزير المالية: "النمو الاقتصادي سيتجاوز التوقعات في العام المقبل"',
      );
      expect(
        quoted.cleanedTitle,
        'وزير المالية: "النمو الاقتصادي سيتجاوز التوقعات في العام المقبل"',
      );
      expect(quoted.cleaningApplied, isFalse);

      final multiClause = NewsTitleCleaner.clean(
        'البرلمان يصادق على مشروع قانون المالية - تعديلات جديدة لدعم الاستثمار',
      );
      expect(
        multiClause.cleanedTitle,
        'البرلمان يصادق على مشروع قانون المالية - تعديلات جديدة لدعم الاستثمار',
      );
      expect(multiClause.cleaningApplied, isFalse);
    });

    test('returns LOW confidence and unchanged text when no attribution exists', () {
      const raw = '  توقيع اتفاقية شراكة لتطوير الطاقات المتجددة في  الجنوب &amp; الشرق  ';
      final res = NewsTitleCleaner.clean(raw);
      expect(
        res.cleanedTitle,
        'توقيع اتفاقية شراكة لتطوير الطاقات المتجددة في الجنوب & الشرق',
      );
      expect(res.attributionDetected, isFalse);
      expect(res.attributionText, isEmpty);
      expect(res.confidence, TitleCleaningConfidence.low);
      expect(res.cleaningApplied, isFalse);
    });

    test('exposes structured output contract via toMap()', () {
      final res = NewsTitleCleaner.clean(
        'حملات مبكرة بمزاعم غدر | BBnews',
      );
      final map = res.toMap();
      expect(map, <String, dynamic>{
        'original_title': 'حملات مبكرة بمزاعم غدر | BBnews',
        'cleaned_title': 'حملات مبكرة بمزاعم غدر',
        'attribution_detected': true,
        'attribution_text': 'BBnews',
        'confidence': 'HIGH',
        'cleaning_applied': true,
      });
    });
  });
}
