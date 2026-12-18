import '../models/news_model.dart';

/// Confidence level for publisher attribution detection in a news title.
enum TitleCleaningConfidence {
  high,
  medium,
  low,
}

extension TitleCleaningConfidenceLabel on TitleCleaningConfidence {
  String get label => switch (this) {
        TitleCleaningConfidence.high => 'HIGH',
        TitleCleaningConfidence.medium => 'MEDIUM',
        TitleCleaningConfidence.low => 'LOW',
      };
}

/// Structured output contract for [NewsTitleCleaner.clean].
class TitleCleaningResult {
  final String originalTitle;
  final String cleanedTitle;
  final bool attributionDetected;
  final String attributionText;
  final TitleCleaningConfidence confidence;
  final bool cleaningApplied;

  const TitleCleaningResult({
    required this.originalTitle,
    required this.cleanedTitle,
    required this.attributionDetected,
    required this.attributionText,
    required this.confidence,
    required this.cleaningApplied,
  });

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'original_title': originalTitle,
      'cleaned_title': cleanedTitle,
      'attribution_detected': attributionDetected,
      'attribution_text': attributionText,
      'confidence': confidence.label,
      'cleaning_applied': cleaningApplied,
    };
  }
}

class _CandidateSplit {
  final String headline;
  final String attribution;
  final String separator;
  final bool isTrailing;

  const _CandidateSplit({
    required this.headline,
    required this.attribution,
    required this.separator,
    required this.isTrailing,
  });
}

class _ScoredCandidate {
  final _CandidateSplit split;
  final int score;
  final bool strongEvidence;

  const _ScoredCandidate({
    required this.split,
    required this.score,
    required this.strongEvidence,
  });
}

/// Context-aware, multilingual news headline cleaner that separates editorial
/// headlines from publisher attribution without relying on hardcoded publisher
/// dictionaries.
class NewsTitleCleaner {
  NewsTitleCleaner._();

  static final RegExp _invisibleCharsRe = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  );
  static final RegExp _multiSpaceRe = RegExp(r'\s+');
  static final RegExp _domainRe = RegExp(
    r'^(?:https?://)?(?:www\.)?[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9-]+)*\.[a-z]{2,10}(?:/[^\s]*)?$',
    caseSensitive: false,
  );
  static final RegExp _trailingParenRe = RegExp(r'^(.+?)\s*\(([^()]{2,45})\)\s*$');
  static final RegExp _arabicCharRe = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _latinCharRe = RegExp(r'[A-Za-zÀ-ÖØ-öø-ÿ]');
  static final RegExp _yearOrNumberOnlyRe = RegExp(r'^[\d\s.,:%+-]+$');
  static final RegExp _timeOrYearRe = RegExp(r'(?:^|\s)(?:19|20)\d{2}(?:\s|$)|\b\d{1,2}:\d{2}\b');
  static final RegExp _quoteMarkRe = RegExp(r'''["'«»“”„‟]''');

  /// Generic publication/media type words across Arabic, French, English,
  /// Spanish, and Turkish (not specific publisher names).
  static const Set<String> _genericMediaNouns = <String>{
    // Arabic (stored in normalized form where أ/إ/آ->ا, ة->ه, ى->ي)
    'جريده', 'صحيفه', 'موقع', 'بوابه', 'اذاعه', 'قناه', 'شبكه',
    'وكاله', 'مجله', 'تلفزيون', 'اونلاين', 'نيوز', 'برس',
    'ميديا', 'الاخباريه', 'الاخباري',
    // English
    'news', 'times', 'post', 'daily', 'herald', 'gazette', 'chronicle',
    'tribune', 'journal', 'press', 'media', 'network', 'portal', 'online',
    'tv', 'radio', 'live', 'magazine', 'observer', 'telegraph', 'express',
    // French
    'quotidien', 'chaîne', 'chaine', 'portail', 'agence', 'média', 'hebdo',
    'presse', 'édition', 'edition', 'info', 'infos', 'actu',
    // Spanish
    'diario', 'periódico', 'periodico', 'noticias', 'prensa', 'revista',
    'cadena', 'edición', 'edicion', 'informativo',
    // Turkish
    'gazete', 'gazetesi', 'haber', 'haberleri', 'ajansı', 'ajansi',
    'dergisi', 'televizyon', 'medya',
  };

  /// Clean a raw [rawTitle] using optional article/source metadata
  /// ([sourceName], [sourceUrl], [siteName]).
  static TitleCleaningResult clean(
    String rawTitle, {
    String? sourceName,
    String? sourceUrl,
    String? siteName,
  }) {
    final normalized = _normalizeText(rawTitle);
    if (normalized.isEmpty) {
      return TitleCleaningResult(
        originalTitle: rawTitle,
        cleanedTitle: '',
        attributionDetected: false,
        attributionText: '',
        confidence: TitleCleaningConfidence.low,
        cleaningApplied: false,
      );
    }

    final metadataTokens = _buildMetadataTokens(
      sourceName: sourceName,
      sourceUrl: sourceUrl,
      siteName: siteName,
    );

    final candidates = _extractCandidates(normalized);
    if (candidates.isEmpty) {
      return TitleCleaningResult(
        originalTitle: rawTitle,
        cleanedTitle: normalized,
        attributionDetected: false,
        attributionText: '',
        confidence: TitleCleaningConfidence.low,
        cleaningApplied: false,
      );
    }

    _ScoredCandidate? best;
    for (final c in candidates) {
      final scored = _evaluateCandidate(c, metadataTokens);
      if (scored == null) continue;
      if (best == null || scored.score > best.score) {
        best = scored;
      }
    }

    if (best == null || best.score < 35) {
      return TitleCleaningResult(
        originalTitle: rawTitle,
        cleanedTitle: normalized,
        attributionDetected: false,
        attributionText: '',
        confidence: TitleCleaningConfidence.low,
        cleaningApplied: false,
      );
    }

    final cleanedHeadline = _normalizePunctuation(best.split.headline);
    if (!_isValidCleanedHeadline(cleanedHeadline, normalized)) {
      return TitleCleaningResult(
        originalTitle: rawTitle,
        cleanedTitle: normalized,
        attributionDetected: true,
        attributionText: best.split.attribution,
        confidence: TitleCleaningConfidence.medium,
        cleaningApplied: false,
      );
    }

    final isHigh = best.score >= 65 && best.strongEvidence;
    if (isHigh) {
      return TitleCleaningResult(
        originalTitle: rawTitle,
        cleanedTitle: cleanedHeadline,
        attributionDetected: true,
        attributionText: best.split.attribution,
        confidence: TitleCleaningConfidence.high,
        cleaningApplied: cleanedHeadline != normalized,
      );
    }

    // MEDIUM: suspected but ambiguous -> preserve original title safely.
    return TitleCleaningResult(
      originalTitle: rawTitle,
      cleanedTitle: normalized,
      attributionDetected: true,
      attributionText: best.split.attribution,
      confidence: TitleCleaningConfidence.medium,
      cleaningApplied: false,
    );
  }

  /// Step 1 & 2: Normalize Unicode/whitespace and decode HTML entities.
  static String _normalizeText(String raw) {
    var text = NewsModel.decodeHtmlEntities(raw);
    text = text.replaceAll(_invisibleCharsRe, '');
    text = text.replaceAll('\u00A0', ' ');
    text = text.replaceAll(_multiSpaceRe, ' ').trim();
    return text;
  }

  static String _normalizePunctuation(String text) {
    var out = text.replaceAll(_multiSpaceRe, ' ').trim();
    out = out.replaceAll(RegExp(r'[\s|–—\-•·»]+$'), '').trim();
    out = out.replaceAll(RegExp(r'^[\s|–—\-•·»]+'), '').trim();
    return out;
  }

  static bool _isValidCleanedHeadline(String cleaned, String original) {
    if (cleaned.isEmpty) return false;
    if (cleaned.length < 8) return false;
    final words = cleaned.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length < 2) return false;
    // Never remove the majority of the title if it leaves a tiny stub.
    if (cleaned.length < (original.length * 0.25) && words.length < 3) {
      return false;
    }
    return true;
  }

  static Set<String> _buildMetadataTokens({
    String? sourceName,
    String? sourceUrl,
    String? siteName,
  }) {
    final tokens = <String>{};

    void addPhrase(String? raw) {
      if (raw == null) return;
      final clean = _normalizeCompare(raw);
      if (clean.length >= 2) {
        tokens.add(clean);
      }
      for (final part in clean.split(RegExp(r'[\s\-_./|]+'))) {
        if (part.length >= 3 && !_genericMediaNouns.contains(part)) {
          tokens.add(part);
        }
      }
    }

    addPhrase(sourceName);
    addPhrase(siteName);

    if (sourceUrl != null && sourceUrl.trim().isNotEmpty) {
      final uri = Uri.tryParse(sourceUrl.trim());
      if (uri != null && uri.host.isNotEmpty) {
        var host = uri.host.toLowerCase();
        if (host.startsWith('www.')) host = host.substring(4);
        tokens.add(host);
        final parts = host.split('.');
        if (parts.isNotEmpty && parts.first.length >= 2) {
          tokens.add(parts.first);
        }
      }
    }

    return tokens;
  }

  static String _normalizeCompare(String s) {
    var out = _normalizeText(s).toLowerCase();
    // Strip Arabic diacritics & tatweel, normalize alef/teh marbuta for matching.
    out = out
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي');
    return out.trim();
  }

  static List<_CandidateSplit> _extractCandidates(String text) {
    final list = <_CandidateSplit>[];

    // Trailing parenthetical: "Headline (Publisher)"
    final parenMatch = _trailingParenRe.firstMatch(text);
    if (parenMatch != null) {
      final head = parenMatch.group(1)!.trim();
      final attr = parenMatch.group(2)!.trim();
      if (head.isNotEmpty && attr.isNotEmpty) {
        list.add(_CandidateSplit(
          headline: head,
          attribution: attr,
          separator: '()',
          isTrailing: true,
        ));
      }
    }

    // Spaced separators: |, —, –, -, », •, ·, /
    const spacedSeparators = <String>[
      ' | ',
      ' — ',
      ' – ',
      ' - ',
      ' » ',
      ' • ',
      ' · ',
      ' / ',
    ];

    for (final sep in spacedSeparators) {
      final lastIdx = text.lastIndexOf(sep);
      if (lastIdx > 0) {
        final head = text.substring(0, lastIdx).trim();
        final attr = text.substring(lastIdx + sep.length).trim();
        if (head.isNotEmpty && attr.isNotEmpty) {
          list.add(_CandidateSplit(
            headline: head,
            attribution: attr,
            separator: sep.trim(),
            isTrailing: true,
          ));
        }
      }

      final firstIdx = text.indexOf(sep);
      if (firstIdx > 0) {
        final attr = text.substring(0, firstIdx).trim();
        final head = text.substring(firstIdx + sep.length).trim();
        if (head.isNotEmpty && attr.isNotEmpty) {
          list.add(_CandidateSplit(
            headline: head,
            attribution: attr,
            separator: sep.trim(),
            isTrailing: false,
          ));
        }
      }
    }

    // Colon separator: trailing ("Headline : Publisher") or leading ("Publisher: Headline").
    final lastColon = text.lastIndexOf(':');
    if (lastColon > 0 && lastColon < text.length - 1) {
      final beforeChar = text[lastColon - 1];
      final afterChar = text[lastColon + 1];
      // Avoid splitting times like 10:30 or URLs like https://
      if (!RegExp(r'\d').hasMatch(beforeChar) &&
          !RegExp(r'[\d/]').hasMatch(afterChar)) {
        final head = text.substring(0, lastColon).trim();
        final attr = text.substring(lastColon + 1).trim();
        if (head.isNotEmpty && attr.isNotEmpty) {
          list.add(_CandidateSplit(
            headline: head,
            attribution: attr,
            separator: ':',
            isTrailing: true,
          ));
        }
      }
    }

    final firstColon = text.indexOf(':');
    if (firstColon > 0 && firstColon < text.length - 1) {
      final beforeChar = text[firstColon - 1];
      final afterChar = text[firstColon + 1];
      if (!RegExp(r'\d').hasMatch(beforeChar) &&
          !RegExp(r'[\d/]').hasMatch(afterChar)) {
        final attr = text.substring(0, firstColon).trim();
        final head = text.substring(firstColon + 1).trim();
        if (head.isNotEmpty && attr.isNotEmpty) {
          list.add(_CandidateSplit(
            headline: head,
            attribution: attr,
            separator: ':',
            isTrailing: false,
          ));
        }
      }
    }

    return list;
  }

  static _ScoredCandidate? _evaluateCandidate(
    _CandidateSplit split,
    Set<String> metadataTokens,
  ) {
    final attr = split.attribution.trim();
    final head = split.headline.trim();

    if (attr.isEmpty || head.isEmpty) return null;
    if (_yearOrNumberOnlyRe.hasMatch(attr)) return null;

    // Never strip quoted statements or clauses containing numbers/years/dates.
    if (_quoteMarkRe.hasMatch(attr) && !_isDomain(attr)) return null;
    if (_timeOrYearRe.hasMatch(attr) && !_matchesMetadata(attr, metadataTokens)) {
      return null;
    }

    final attrWords = attr.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final headWords = head.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

    // Attribution must be concise compared to a full editorial headline.
    if (attrWords.length > 6 || attr.length > 48) return null;
    if (headWords.length < 2 || head.length < 8) return null;
    if (headWords.length <= attrWords.length &&
        !_matchesMetadata(attr, metadataTokens) &&
        !_isDomain(attr)) {
      return null;
    }

    int score = 0;
    bool strongEvidence = false;

    // Signal 1: Matches article/source metadata (highest confidence).
    if (_matchesMetadata(attr, metadataTokens)) {
      score += 75;
      strongEvidence = true;
    }

    // Signal 2: Looks like a website domain or URL.
    if (_isDomain(attr)) {
      score += 75;
      strongEvidence = true;
    }

    // Signal 3: Contains generic publication/media identity word (e.g. "جريدة", "news", "times", "journal").
    final hasMediaNoun = _containsMediaNoun(attrWords);
    if (hasMediaNoun) {
      score += 45;
      strongEvidence = true;
    }

    // Signal 4: Separator & position conventions.
    if (split.isTrailing) {
      if (split.separator == '|' ||
          split.separator == '•' ||
          split.separator == '·' ||
          split.separator == '»') {
        score += 35;
        if (attrWords.length <= 4 && headWords.length >= 4) {
          strongEvidence = true;
        }
      } else if (split.separator == '—' ||
          split.separator == '–' ||
          split.separator == '-' ||
          split.separator == '()') {
        score += 22;
      } else if (split.separator == ':') {
        // Colons are frequently part of headlines ("المغرب 2035: خارطة طريق...").
        // Only treat as attribution when backed by metadata/domain/media/brand.
        score += 8;
      }
    } else {
      // Leading attribution ("Publisher: Headline" or "Publisher | Headline")
      if (split.separator == '|' || split.separator == '»') {
        score += 20;
      } else if (split.separator == ':') {
        score += 12;
      }
    }

    // Signal 5: Stylistic contrast between headline and attribution.
    if (headWords.length >= attrWords.length * 2 && attrWords.length <= 3) {
      score += 15;
    }

    // Script mismatch: e.g. Arabic headline + short Latin brand ("BBnews", "DW", "RFI").
    final headHasArabic = _arabicCharRe.hasMatch(head);
    final attrHasArabic = _arabicCharRe.hasMatch(attr);
    final attrHasLatin = _latinCharRe.hasMatch(attr);
    if (headHasArabic && !attrHasArabic && attrHasLatin && attrWords.length <= 3) {
      score += 35;
      strongEvidence = true;
    }

    // Brand-like casing in Latin (ALLCAPS, CamelCase/PascalCase like "BBnews", "Hespress").
    if (_looksLikeBrandToken(attrWords) && split.separator != ':') {
      score += 25;
      if (split.isTrailing && headWords.length >= 4) {
        strongEvidence = true;
      }
    }

    // Parenthetical brand at end of a long headline without dates/numbers.
    if (split.separator == '()' &&
        attrWords.length <= 3 &&
        headWords.length >= 4 &&
        !RegExp(r'\d').hasMatch(attr)) {
      score += 25;
      if (_looksLikeBrandToken(attrWords) || hasMediaNoun || (headHasArabic && attrHasLatin)) {
        strongEvidence = true;
      }
    }

    // Penalize if leading candidate looks like a generic news tag/rubric rather than a publisher
    // unless it has strong metadata/domain/media proof.
    if (!split.isTrailing && !strongEvidence) {
      score -= 20;
    }

    return _ScoredCandidate(
      split: split,
      score: score,
      strongEvidence: strongEvidence,
    );
  }

  static bool _isDomain(String attr) {
    final trimmed = attr.trim();
    if (trimmed.contains(' ')) return false;
    return _domainRe.hasMatch(trimmed);
  }

  static bool _matchesMetadata(String attr, Set<String> metadataTokens) {
    if (metadataTokens.isEmpty) return false;
    final normAttr = _normalizeCompare(attr);
    if (normAttr.isEmpty) return false;
    if (metadataTokens.contains(normAttr)) return true;

    final attrParts = normAttr
        .split(RegExp(r'[\s\-_./|]+'))
        .where((p) => p.length >= 3 && !_genericMediaNouns.contains(p))
        .toList();
    for (final part in attrParts) {
      if (metadataTokens.contains(part)) return true;
    }

    for (final tok in metadataTokens) {
      if (tok.length >= 4 && (normAttr.contains(tok) || tok.contains(normAttr))) {
        if (normAttr.length >= 4) return true;
      }
    }
    return false;
  }

  static bool _containsMediaNoun(List<String> words) {
    for (final w in words) {
      final norm = _normalizeCompare(w.replaceAll(RegExp(r'[^\p{L}]', unicode: true), ''));
      if (_genericMediaNouns.contains(norm)) return true;
    }
    return false;
  }

  static bool _looksLikeBrandToken(List<String> words) {
    if (words.isEmpty || words.length > 3) return false;
    for (final w in words) {
      final clean = w.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      if (clean.length < 2) continue;
      final isAllUpper = clean == clean.toUpperCase() && RegExp(r'[A-Z]').hasMatch(clean);
      final isCamelOrMixed = RegExp(r'^[A-Z]+[a-z0-9]+$').hasMatch(clean) ||
          RegExp(r'[a-z][A-Z]').hasMatch(clean);
      if (isAllUpper || isCamelOrMixed) {
        return true;
      }
    }
    return false;
  }
}
