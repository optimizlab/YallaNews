/// msn_image_fetcher.dart
///
/// Fetches relevant images for news articles across multiple famous search engines:
/// Bing/MSN, Google Images, DuckDuckGo, Yahoo Images, and Qwant.
///
/// Implements randomized engine selection: never uses only one search engine,
/// but dynamically randomizes between the famous search engines.

library msn_image_fetcher;

import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;

enum FamousSearchEngine {
  bing,
  google,
  duckDuckGo,
  yahoo,
  qwant,
}

class MsnImageFetcher {
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/124.0.0.0 Safari/537.36';

  /// Minimum width/height we consider a "real" image (not icon/logo).
  static const int _minImageSize = 200;

  /// Cache: query → list of image URLs (in-process memory, cleared on restart)
  static final _cache = <String, List<String>>{};

  /// Fetch up to [maxImages] image URLs for [query].
  /// Never uses only one search engine: randomizes between famous engines
  /// (Bing, Google, DuckDuckGo, Yahoo, Qwant) to find the best news images.
  static Future<List<String>> fetchImages(
    String query, {
    int maxImages = 5,
  }) async {
    final cleanQuery = cleanNewsTitleForSearch(query);
    final cacheKey = cleanQuery.trim().toLowerCase();
    if (_cache.containsKey(cacheKey) && _cache[cacheKey]!.isNotEmpty) {
      return _cache[cacheKey]!;
    }

    final urls = <String>[];

    print('[IMG_SEARCH] query="$cleanQuery" maxImages=$maxImages');

    // Randomize between MSN/Bing, Google, and DuckDuckGo search engines
    final engines = [
      FamousSearchEngine.bing,
      FamousSearchEngine.google,
      FamousSearchEngine.duckDuckGo,
    ]..shuffle(Random());

    for (final engine in engines) {
      if (urls.length >= maxImages) break;
      try {
        List<String> engineUrls = [];
        final encoded = Uri.encodeQueryComponent(cleanQuery);
        String searchUrl = '';
        switch (engine) {
          case FamousSearchEngine.bing:
            searchUrl =
                'https://www.bing.com/images/search?q=$encoded+news&form=HDRSC2&safeSearch=Moderate&first=1';
            engineUrls = await _fetchFromBing(cleanQuery, maxImages - urls.length);
            break;
          case FamousSearchEngine.google:
            searchUrl =
                'https://www.google.com/search?tbm=isch&q=$encoded+news&hl=en&gl=us';
            engineUrls = await _fetchFromGoogle(cleanQuery, maxImages - urls.length);
            break;
          case FamousSearchEngine.duckDuckGo:
            searchUrl =
                'https://duckduckgo.com/?q=$encoded&iar=images&iax=images&ia=images';
            engineUrls = await _fetchFromDuckDuckGo(cleanQuery, maxImages - urls.length);
            break;
          case FamousSearchEngine.yahoo:
            searchUrl = 'https://images.search.yahoo.com/search/images?p=$encoded+news';
            engineUrls = await _fetchFromYahoo(cleanQuery, maxImages - urls.length);
            break;
          case FamousSearchEngine.qwant:
            searchUrl = 'https://www.qwant.com/?l=en&t=images&q=$encoded';
            engineUrls = await _fetchFromQwant(cleanQuery, maxImages - urls.length);
            break;
        }
        print(
            '[IMG_SEARCH] engine=$engine query="$cleanQuery" found=${engineUrls.length} url=$searchUrl');

        for (final u in engineUrls) {
          if (!urls.contains(u) && _isValidImageUrl(u) && !isPlaceholderOrEmpty(u)) {
            urls.add(u);
          }
        }
      } catch (_) {}
    }

    // ── Additional real-image fallback via Bing/MSN RSS ──
    if (urls.isEmpty) {
      try {
        final bingRss = await _fetchFromBingRss(cleanQuery, maxImages);
        print('[IMG_SEARCH] engine=bingRss found=${bingRss.length}');
        for (final u in bingRss) {
          if (!urls.contains(u) && _isValidImageUrl(u) && !isPlaceholderOrEmpty(u)) {
            urls.add(u);
          }
        }
      } catch (_) {}
    }

    final unique = urls.toSet().toList();
    print('[IMG_SEARCH] final urls=${unique.length}');
    if (unique.isNotEmpty) _cache[cacheKey] = unique;
    return unique;
  }

  /// Cleans the news title by removing source attributions and trailing tags
  /// (e.g., "| BBC News", "- CNN", " | الجزيرة نت") so the search engine query
  /// targets the actual topic and gets relevant images.
  static String cleanNewsTitleForSearch(String title) {
    var cleaned = title.trim();
    // Strip common site branding at the end: | BBC News, - Reuters, etc.
    cleaned = cleaned.replaceAll(
      RegExp(
        r'\s*([|–—\-:]\s*(BBC News|BBC|CNN|Reuters|Associated Press|AP|Al Jazeera|الجزيرة|العربية|سكاي نيوز|Sky News|France 24|The Guardian|The New York Times|Fox News|Yahoo News|Google News|News|اخبار|أخبار).*)$',
        caseSensitive: false,
      ),
      '',
    );
    // Remove extra punctuation
    cleaned = cleaned.replaceAll(RegExp(r'["“”«»]'), ' ').trim();
    return cleaned.isNotEmpty ? cleaned : title.trim();
  }

  /// Fetch up to [maxImages] news images from randomized famous engines then pick ONE.
  static Future<String?> fetchRandomImage(String query) async {
    final pool = await fetchImages(query, maxImages: 5);
    if (pool.isEmpty) return null;
    final idx = Random().nextInt(pool.length.clamp(1, 5));
    return pool[idx];
  }

  /// Synchronous wrapper — returns cached results only. Use when inside an isolate.
  static List<String> getCached(String query) =>
      _cache[query.trim().toLowerCase()] ?? [];

  /// Strict validator for placeholder, blank, broken, or empty image URLs.
  static bool isPlaceholderOrEmpty(String? url) {
    if (url == null) return true;
    final trimmed = url.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed.length < 15) return true;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) return true;

    final badPatterns = [
      'placehold.co',
      'placeholder',
      'default-image',
      'default_image',
      'no-image',
      'image_not_found',
      '1x1',
      'pixel',
      'blank.png',
      'blank.gif',
      'transparent.png',
      'spinner',
      'loading',
      'broken_image',
      'image.png',
      'favicon',
      'profile-pic',
      'profile_pic',
    ];

    for (final pattern in badPatterns) {
      if (trimmed.contains(pattern)) return true;
    }

    return false;
  }

  /// Builds a concise search query from a paragraph's text.
  static String buildParagraphQuery(String paragraph, {String? fallbackTitle}) {
    final cleaned = paragraph
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    const stopWords = {
      'the', 'and', 'for', 'with', 'that', 'this', 'from', 'was', 'were',
      'are', 'have', 'has', 'had', 'not', 'but', 'into', 'about', 'after',
      'dans', 'avec', 'pour', 'que', 'qui', 'une', 'des', 'les', 'est', 'sont',
      'sur', 'par', 'plus', 'cette', 'son', 'ses', 'aux', 'mais',
      'من', 'في', 'على', 'إلى', 'عن', 'مع', 'هذا', 'هذه', 'ذلك', 'أن', 'إن',
      'كان', 'كانت', 'التي', 'الذي', 'الذين', 'بين', 'بعد', 'قبل', 'خلال', 'كما',
    };
    final words = cleaned
        .split(' ')
        .where((w) => w.length >= 3 && !stopWords.contains(w.toLowerCase()))
        .take(7)
        .toList();
    if (words.length >= 2) {
      return words.join(' ');
    }
    return (fallbackTitle ?? cleaned).trim();
  }

  /// Searches web images for a paragraph's text and picks one randomly.
  static Future<String?> fetchRandomImageForParagraph(
    String paragraph, {
    String? fallbackTitle,
    Set<String> excludeUrls = const {},
  }) async {
    final query = buildParagraphQuery(paragraph, fallbackTitle: fallbackTitle);
    print('[IMG_PARA] paragraph="$paragraph" query="$query"');
    if (query.isEmpty) {
      print('[IMG_PARA] query empty, returning null');
      return null;
    }
    final pool = (await fetchImages(query, maxImages: 5))
        .where((u) => !excludeUrls.contains(u) && !isPlaceholderOrEmpty(u))
        .toList();
    print('[IMG_PARA] pool size=${pool.length} urls=$pool');
    if (pool.isEmpty) return null;
    final idx = Random().nextInt(pool.length.clamp(1, 5));
    return pool[idx];
  }

  // ── Engine 1: Bing / MSN Images ────────────────────────────────────────────

  static Future<List<String>> _fetchFromBing(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final searchUrl =
        'https://www.bing.com/images/search?q=${encoded}+news'
        '&form=HDRSC2&safeSearch=Moderate&first=1';

    final response = await http
        .get(Uri.parse(searchUrl), headers: {
          'User-Agent': _ua,
          'Accept-Language': 'ar,en;q=0.9',
        })
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) return [];
    return _extractBingImageUrls(response.body, max);
  }

  static List<String> _extractBingImageUrls(String html, int max) {
    final urls = <String>[];

    final murlRe = RegExp(r'"murl"\s*:\s*"(https?://[^"]+)"');
    for (final m in murlRe.allMatches(html)) {
      final url = m.group(1);
      if (url == null) continue;
      if (_isValidImageUrl(url)) {
        urls.add(url);
        if (urls.length >= max) break;
      }
    }

    if (urls.isEmpty) {
      final ogRe = RegExp(
          r'<meta[^>]+(?:property="og:image"|name="twitter:image")[^>]+content="([^"]+)"',
          caseSensitive: false);
      for (final m in ogRe.allMatches(html)) {
        final url = m.group(1);
        if (url != null && _isValidImageUrl(url)) {
          urls.add(url);
          if (urls.length >= max) break;
        }
      }
    }

    return urls;
  }

  // ── Engine 2: Google Images ────────────────────────────────────────────────

  static Future<List<String>> _fetchFromGoogle(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final searchUrl =
        'https://www.google.com/search?tbm=isch&q=${encoded}+news&hl=en&gl=us';

    final response = await http
        .get(Uri.parse(searchUrl), headers: {
          'User-Agent': _ua,
          'Accept-Language': 'en-US,en;q=0.9,ar;q=0.8',
          'Referer': 'https://www.google.com/',
        })
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) return [];

    final urls = <String>[];
    // Google embedded JSON format for images
    final pattern = RegExp(
      r'\["(https?://[^"]+\.(?:jpe?g|png|webp)(?:\?[^"]*)?)",\s*\d+,\s*\d+\]',
      caseSensitive: false,
    );
    for (final m in pattern.allMatches(response.body)) {
      final u = m.group(1);
      if (u != null && _isValidImageUrl(u) && !urls.contains(u)) {
        urls.add(u);
        if (urls.length >= max) break;
      }
    }

    // Secondary fallback: encrypted gstatic thumbnails
    if (urls.isEmpty) {
      final tbnPattern = RegExp(
        r'src="(https://encrypted-tbn0\.gstatic\.com/images\?q=[^"]+)"',
      );
      for (final m in tbnPattern.allMatches(response.body)) {
        final u = m.group(1);
        if (u != null && !urls.contains(u)) {
          urls.add(u);
          if (urls.length >= max) break;
        }
      }
    }

    return urls;
  }

  // ── Engine 3: DuckDuckGo Images ────────────────────────────────────────────

  static Future<List<String>> _fetchFromDuckDuckGo(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    // Step 1: get vqd token
    final tokenUrl = 'https://duckduckgo.com/?q=${encoded}&iar=images&iax=images&ia=images';
    final tokenResp = await http
        .get(Uri.parse(tokenUrl), headers: {
          'User-Agent': _ua,
          'Accept-Language': 'en-US,en;q=0.9',
        })
        .timeout(const Duration(seconds: 6));

    if (tokenResp.statusCode != 200) return [];

    final vqdMatch = RegExp(r'vqd=([0-9-_]+)').firstMatch(tokenResp.body) ??
        RegExp(r'vqd="([^"]+)"').firstMatch(tokenResp.body);
    if (vqdMatch == null) return [];
    final vqd = vqdMatch.group(1);

    // Step 2: request image json
    final iUrl = 'https://duckduckgo.com/i.js?l=us-en&o=json&q=$encoded&vqd=$vqd&f=,,,&p=1';
    final iResp = await http
        .get(Uri.parse(iUrl), headers: {
          'User-Agent': _ua,
          'Accept': 'application/json',
          'Referer': 'https://duckduckgo.com/',
        })
        .timeout(const Duration(seconds: 8));

    if (iResp.statusCode != 200) return [];

    final data = jsonDecode(iResp.body) as Map<String, dynamic>;
    final results = data['results'] as List<dynamic>? ?? [];
    final urls = <String>[];

    for (final item in results) {
      if (item is Map<String, dynamic>) {
        final img = item['image'] as String?;
        if (img != null && _isValidImageUrl(img)) {
          urls.add(img);
          if (urls.length >= max) break;
        }
      }
    }

    return urls;
  }

  // ── Engine 4: Yahoo Images ─────────────────────────────────────────────────

  static Future<List<String>> _fetchFromYahoo(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final searchUrl = 'https://images.search.yahoo.com/search/images?p=${encoded}+news';

    final response = await http
        .get(Uri.parse(searchUrl), headers: {
          'User-Agent': _ua,
          'Accept-Language': 'en-US,en;q=0.9',
        })
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) return [];

    final urls = <String>[];
    final yahooRe = RegExp(r'data-src="(https?://[^"]+)"');
    for (final m in yahooRe.allMatches(response.body)) {
      final u = m.group(1);
      if (u != null && _isValidImageUrl(u) && !urls.contains(u)) {
        urls.add(u);
        if (urls.length >= max) break;
      }
    }

    if (urls.isEmpty) {
      final iurlRe = RegExp(r'"iurl"\s*:\s*"(https?://[^"]+)"');
      for (final m in iurlRe.allMatches(response.body)) {
        final u = m.group(1);
        if (u != null && _isValidImageUrl(u) && !urls.contains(u)) {
          urls.add(u);
          if (urls.length >= max) break;
        }
      }
    }

    return urls;
  }

  // ── Engine 5: Qwant Images ─────────────────────────────────────────────────

  static Future<List<String>> _fetchFromQwant(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final searchUrl = 'https://www.qwant.com/?l=en&t=images&q=$encoded';

    final response = await http
        .get(Uri.parse(searchUrl), headers: {
          'User-Agent': _ua,
          'Accept-Language': 'ar,en;q=0.9',
        })
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) return [];
    return _extractQwantImageUrls(response.body, max);
  }

  static List<String> _extractQwantImageUrls(String html, int max) {
    final urls = <String>[];

    final qwantRe = RegExp(r'"media"\s*:\s*"(https?://[^"]+)"');
    for (final m in qwantRe.allMatches(html)) {
      final url = m.group(1);
      if (url == null) continue;
      if (_isValidImageUrl(url)) {
        urls.add(url);
        if (urls.length >= max) break;
      }
    }

    return urls;
  }

  // ── Bing Image RSS Feed (works when HTML scraping is blocked) ──

  static Future<List<String>> _fetchFromBingRss(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final rssUrl =
        'https://www.bing.com/images/search?q=${encoded}&format=rss&first=1&count=$max';

    final response = await http
        .get(Uri.parse(rssUrl), headers: {
          'User-Agent': _ua,
          'Accept': 'application/rss+xml, application/xml, text/xml',
        })
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) return [];

    final urls = <String>[];
    // RSS <media:content url="..."/> or <enclosure url="..."/>
    final contentRe = RegExp(
        r'(?:media:content|enclosure)[^>]*url\s*=\s*"([^"]+)"',
        caseSensitive: false);
    for (final m in contentRe.allMatches(response.body)) {
      final u = m.group(1);
      if (u != null && _isValidImageUrl(u) && !urls.contains(u)) {
        urls.add(u);
        if (urls.length >= max) break;
      }
    }

    // Fallback: raw URL text in RSS item
    if (urls.isEmpty) {
      final rawRe = RegExp(r'<link>(https?://[^<]+\.(?:jpe?g|png|webp)[^<]*)</link>',
          caseSensitive: false);
      for (final m in rawRe.allMatches(response.body)) {
        final u = m.group(1);
        if (u != null && _isValidImageUrl(u) && !urls.contains(u)) {
          urls.add(u);
          if (urls.length >= max) break;
        }
      }
    }

    return urls;
  }

  // ── Wikimedia Commons API (free, no key, real encyclopedic photos) ──
  static const String _wikiUA = 'YallaNews/1.0 (https://yallanews.app; contact@yallanews.app)';

  static Future<List<String>> _fetchFromWikimediaCommons(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final apiUrl =
        'https://commons.wikimedia.org/w/api.php?'
        'action=query&list=search&srsearch=$encoded&srnamespace=6&'
        'srlimit=$max&format=json';

    print('[IMG_WIKI] query="$query"');
    final response = await http
        .get(Uri.parse(apiUrl), headers: {
          'User-Agent': _wikiUA,
          'Accept': 'application/json',
        })
        .timeout(const Duration(seconds: 8));

    print('[IMG_WIKI] status=${response.statusCode} bodyLen=${response.body.length}');
    if (response.statusCode != 200) {
      print('[IMG_WIKI] non-200 status');
      return [];
    }

    final urls = <String>[];
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final search = data['query']?['search'] as List<dynamic>? ?? [];
      print('[IMG_WIKI] searchResults=${search.length}');
      for (final item in search) {
        if (item is Map<String, dynamic>) {
          final title = item['title'] as String?;
          if (title == null || !title.isNotEmpty) continue;
          final imgUrl = await _wikimediaImageUrl(title);
          print('[IMG_WIKI] title=$title imgUrl=$imgUrl');
          if (imgUrl != null && _isValidImageUrl(imgUrl) && !urls.contains(imgUrl)) {
            urls.add(imgUrl);
            if (urls.length >= max) break;
          }
        }
      }
    } catch (e) {
      print('[IMG_WIKI] parseError=$e');
    }
    print('[IMG_WIKI] final urls=${urls.length}');
    return urls;
  }

  static Future<String?> _wikimediaImageUrl(String fileTitle) async {
    final encoded = Uri.encodeQueryComponent(fileTitle);
    final apiUrl =
        'https://commons.wikimedia.org/w/api.php?'
        'action=query&titles=$encoded&prop=imageinfo&iiprop=url&'
        'iiurlwidth=800&format=json';

    try {
      final response = await http
          .get(Uri.parse(apiUrl), headers: {
            'User-Agent': _wikiUA,
            'Accept': 'application/json',
          })
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final pages = data['query']?['pages'] as Map<String, dynamic>? ?? {};
      for (final entry in pages.entries) {
        if (entry.value is Map<String, dynamic>) {
          final infos = entry.value['imageinfo'] as List<dynamic>? ?? [];
          if (infos.isNotEmpty && infos.first is Map<String, dynamic>) {
            final thumb = infos.first['thumburl'] as String?;
            if (thumb != null && thumb.isNotEmpty) return thumb;
            final url = infos.first['url'] as String?;
            if (url != null && url.isNotEmpty) return url;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  // ── Wikipedia API (free, no key, article lead images) ──
  static Future<List<String>> _fetchFromWikipedia(String query, int max) async {
    final encoded = Uri.encodeQueryComponent(query);
    final apiUrl =
        'https://en.wikipedia.org/w/api.php?'
        'action=query&list=search&srsearch=$encoded&'
        'srlimit=$max&format=json';

    print('[IMG_WIKIPEDIA] query="$query"');
    final response = await http
        .get(Uri.parse(apiUrl), headers: {
          'User-Agent': _wikiUA,
          'Accept': 'application/json',
        })
        .timeout(const Duration(seconds: 8));

    print('[IMG_WIKIPEDIA] status=${response.statusCode} bodyLen=${response.body.length}');
    if (response.statusCode != 200) return [];

    final urls = <String>[];
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final search = data['query']?['search'] as List<dynamic>? ?? [];
      print('[IMG_WIKIPEDIA] searchResults=${search.length}');
      for (final item in search) {
        if (item is Map<String, dynamic>) {
          final title = item['title'] as String?;
          if (title == null || !title.isNotEmpty) continue;
          final imgUrl = await _wikipediaPageImage(title);
          print('[IMG_WIKIPEDIA] title=$title imgUrl=$imgUrl');
          if (imgUrl != null && _isValidImageUrl(imgUrl) && !urls.contains(imgUrl)) {
            urls.add(imgUrl);
            if (urls.length >= max) break;
          }
        }
      }
    } catch (e) {
      print('[IMG_WIKIPEDIA] parseError=$e');
    }
    print('[IMG_WIKIPEDIA] final urls=${urls.length}');
    return urls;
  }

  static Future<String?> _wikipediaPageImage(String pageTitle) async {
    final encoded = Uri.encodeQueryComponent(pageTitle);
    final apiUrl =
        'https://en.wikipedia.org/w/api.php?'
        'action=query&titles=$encoded&prop=pageimages&pithumbsize=800&'
        'format=json';

    try {
      final response = await http
          .get(Uri.parse(apiUrl), headers: {
            'User-Agent': _wikiUA,
            'Accept': 'application/json',
          })
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final pages = data['query']?['pages'] as Map<String, dynamic>? ?? {};
      for (final entry in pages.entries) {
        if (entry.value is Map<String, dynamic>) {
          final thumb = entry.value['thumbnail'] as Map<String, dynamic>?;
          if (thumb != null) {
            final src = thumb['source'] as String?;
            if (src != null && src.isNotEmpty) return src;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static bool _isValidImageUrl(String url) {
    if (url.isEmpty) return false;
    // Strip query parameters before checking extension (e.g. ?utm_source=...)
    final cleanUrl = url.split('?').first;
    final lower = cleanUrl.toLowerCase();
    final validExt = lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.contains('images') ||
        lower.contains('th.bing.com') ||
        lower.contains('encrypted-tbn0.gstatic.com') ||
        lower.contains('img') ||
        lower.contains('photo') ||
        lower.contains('picture') ||
        lower.contains('media');
    if (!validExt) return false;
    if (lower.contains('logo') ||
        lower.contains('icon') ||
        lower.contains('favicon') ||
        lower.contains('pixel') ||
        lower.contains('tracking') ||
        lower.contains('ad.') ||
        lower.contains('facebook') ||
        lower.contains('twitter') ||
        lower.contains('whatsapp') ||
        lower.contains('telegram') ||
        lower.contains('sharing') ||
        lower.contains('sharer') ||
        lower.contains('bing.com/sa/simg') ||
        lower.contains('social-icon') ||
        lower.contains('share-button') ||
        lower.contains('default-og')) return false;
    return true;
  }
}

/// Injects image HTML tags between content paragraphs.
String injectImagesIntoParagraphs(
  List<String> paragraphs,
  List<String> imageUrls, {
  int injectEveryN = 3,
}) {
  if (paragraphs.isEmpty) return '';

  final rng = Random();
  final shuffled = List<String>.from(imageUrls)..shuffle(rng);
  int imgIdx = 0;

  const imgStyle =
      'width:100%;max-height:420px;object-fit:cover;'
      'border-radius:14px;margin:18px 0 10px 0;display:block;'
      'box-shadow:0 4px 18px rgba(0,0,0,0.13);';

  const paraStyle =
      'font-size:16px;line-height:1.9;margin:0 0 14px 0;'
      'color:inherit;text-align:justify;';

  final buf = StringBuffer();
  for (int i = 0; i < paragraphs.length; i++) {
    final para = paragraphs[i].trim();
    if (para.isEmpty) continue;

    buf.write('<p style="$paraStyle">$para</p>\n');

    // Inject image after every Nth paragraph
    if ((i + 1) % injectEveryN == 0 && imgIdx < shuffled.length) {
      final imgUrl = shuffled[imgIdx++];
      buf.write('<img src="$imgUrl" style="$imgStyle" loading="lazy" />\n');
    }
  }

  return buf.toString();
}

/// Selects a random subset of [paragraphs] to illustrate and fetches a
/// contextual image for each from famous search engines (Bing/MSN, Google,
/// DuckDuckGo, Yahoo, Qwant). A search briefing is built from each paragraph's
/// text via [buildParagraphQuery]. The number and placement of images is random
/// and scales with the total content length. Returns paragraph index → image URL.
/// Falls back to contextual Unsplash images when search engines return nothing.
Future<Map<int, String>> enrichParagraphsWithContextualImages(
  List<String> paragraphs, {
  String? fallbackTitle,
  String? category,
  int maxImages = 3,
}) async {
  final result = <int, String>{};
  if (paragraphs.isEmpty) {
    print('[IMG_ENRICH] No paragraphs provided');
    return result;
  }

  final rng = Random();
  final contentLength = paragraphs.join(' ').length;

  // Target image count scales randomly with content length.
  int targetCount;
  if (contentLength < 500) {
    targetCount = 0;
  } else if (contentLength < 1500) {
    targetCount = rng.nextInt(2); // 0 or 1
  } else if (contentLength < 3000) {
    targetCount = 1 + rng.nextInt(2); // 1 or 2
  } else {
    targetCount = 2 + rng.nextInt(2); // 2 or 3
  }
  targetCount = targetCount.clamp(0, maxImages);
  print(
      '[IMG_ENRICH] contentLength=$contentLength targetCount=$targetCount paragraphs=${paragraphs.length}');
  if (targetCount == 0) {
    print('[IMG_ENRICH] targetCount is 0, skipping');
    return result;
  }

  // Eligible paragraphs: long enough to form a meaningful briefing.
  final eligibleIndices = <int>[];
  for (int i = 0; i < paragraphs.length; i++) {
    if (paragraphs[i].trim().length >= 30) eligibleIndices.add(i);
  }
  print('[IMG_ENRICH] eligibleIndices=$eligibleIndices');
  if (eligibleIndices.isEmpty) {
    print('[IMG_ENRICH] No eligible paragraphs (all < 30 chars)');
    return result;
  }
  eligibleIndices.shuffle(rng);

  final selectedCount = targetCount.clamp(0, eligibleIndices.length);
  final selected = eligibleIndices.take(selectedCount).toList();
  print('[IMG_ENRICH] selectedIndices=$selected');

  final excludeUrls = <String>{};
  for (final idx in selected) {
    final p = paragraphs[idx].trim();
    if (p.isEmpty) continue;
    try {
      final imgUrl = await MsnImageFetcher.fetchRandomImageForParagraph(
        p,
        fallbackTitle: fallbackTitle,
        excludeUrls: excludeUrls,
      ).timeout(const Duration(seconds: 8));
      print('[IMG_ENRICH] idx=$idx fetched=$imgUrl');
      if (imgUrl != null && imgUrl.isNotEmpty && !excludeUrls.contains(imgUrl)) {
        result[idx] = imgUrl;
        excludeUrls.add(imgUrl);
      } else {
        // Search engines returned nothing — use contextual Unsplash fallback.
        final fallback = _fallbackImageForParagraph(p, category: category);
        if (fallback.isNotEmpty && !excludeUrls.contains(fallback)) {
          print('[IMG_ENRICH] idx=$idx fallback=$fallback');
          result[idx] = fallback;
          excludeUrls.add(fallback);
        }
      }
    } catch (e) {
      print('[IMG_ENRICH] idx=$idx error=$e');
      final fallback = _fallbackImageForParagraph(p, category: category);
      if (fallback.isNotEmpty && !excludeUrls.contains(fallback)) {
        print('[IMG_ENRICH] idx=$idx fallback(err)=$fallback');
        result[idx] = fallback;
        excludeUrls.add(fallback);
      }
    }
  }

  print('[IMG_ENRICH] final result=$result');
  return result;
}

/// Returns a contextual Unsplash image URL based on [paragraph] keywords and
/// optional [category]. Used when search engines return no results.
String _fallbackImageForParagraph(String paragraph, {String? category}) {
  final lower = (paragraph + ' ' + (category ?? '')).toLowerCase();

  if (lower.contains('guerre') ||
      lower.contains('war') ||
      lower.contains('ukraine') ||
      lower.contains('russia') ||
      lower.contains('russie') ||
      lower.contains('poutine') ||
      lower.contains('zelensky') ||
      lower.contains('putin')) {
    return 'https://images.unsplash.com/photo-1529107386315-e1a2f48d54d6?w=800';
  }
  if (lower.contains('économie') ||
      lower.contains('economy') ||
      lower.contains('business') ||
      lower.contains('inflation') ||
      lower.contains('marché') ||
      lower.contains('market') ||
      lower.contains('finance')) {
    return 'https://images.unsplash.com/photo-1611974789855-9c2a0a7236a3?w=800';
  }
  if (lower.contains('tech') ||
      lower.contains('technologie') ||
      lower.contains('technology') ||
      lower.contains('intelligence artificielle') ||
      lower.contains('ia') ||
      lower.contains('ai')) {
    return 'https://images.unsplash.com/photo-1518770660439-4636190af475?w=800';
  }
  if (lower.contains('sport') ||
      lower.contains('football') ||
      lower.contains('match')) {
    return 'https://images.unsplash.com/photo-1461896836934-ffe607ba8211?w=800';
  }
  if (lower.contains('santé') ||
      lower.contains('health') ||
      lower.contains('médecin') ||
      lower.contains('doctor') ||
      lower.contains('hôpital') ||
      lower.contains('hospital')) {
    return 'https://images.unsplash.com/photo-1505751172876-fa1923c5c528?w=800';
  }
  if (lower.contains('science') ||
      lower.contains('science') ||
      lower.contains('recherche') ||
      lower.contains('research')) {
    return 'https://images.unsplash.com/photo-1507679799987-c73779587ccf?w=800';
  }
  if (lower.contains('politique') ||
      lower.contains('politics') ||
      lower.contains('gouvernement') ||
      lower.contains('government') ||
      lower.contains('élection') ||
      lower.contains('election')) {
    return 'https://images.unsplash.com/photo-1529107386315-e1a2f48d54d6?w=800';
  }
  if (lower.contains('monde') ||
      lower.contains('world') ||
      lower.contains('international') ||
      lower.contains('europe') ||
      lower.contains('européen')) {
    return 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=800';
  }
  if (lower.contains('culture') ||
      lower.contains('art') ||
      lower.contains('musique') ||
      lower.contains('film') ||
      lower.contains('cinema')) {
    return 'https://images.unsplash.com/photo-1513364776144-60967b0f800f?w=800';
  }
  // Generic fallback
  return 'https://images.unsplash.com/photo-1504711434969-e33886168f5c?w=800';
}

/// Combines [paragraphs] and [injectedImages] (paragraph index → image URL)
/// into a single HTML content string with images placed inline after their
/// paragraphs.
String buildEnrichedContentHtml(
  List<String> paragraphs,
  Map<int, String> injectedImages,
) {
  if (paragraphs.isEmpty) return '';

  const imgStyle =
      'width:100%;max-height:420px;object-fit:cover;'
      'border-radius:14px;margin:18px 0 10px 0;display:block;'
      'box-shadow:0 4px 18px rgba(0,0,0,0.13);';

  const paraStyle =
      'font-size:16px;line-height:1.9;margin:0 0 14px 0;'
      'color:inherit;text-align:justify;';

  final buf = StringBuffer();
  for (int i = 0; i < paragraphs.length; i++) {
    final para = paragraphs[i].trim();
    if (para.isEmpty) continue;

    buf.write('<p style="$paraStyle">$para</p>\n');

    final imgUrl = injectedImages[i];
    if (imgUrl != null && imgUrl.isNotEmpty) {
      buf.write('<img src="$imgUrl" style="$imgStyle" loading="lazy" />\n');
    }
  }

  return buf.toString().trim();
}

/// Injects a single image exactly once after paragraph 2.
String injectSingleImage(List<String> paragraphs, String? imageUrl) {
  if (paragraphs.isEmpty) return '';

  const imgStyle =
      'width:100%;max-height:420px;object-fit:cover;'
      'border-radius:14px;margin:18px 0 10px 0;display:block;'
      'box-shadow:0 4px 18px rgba(0,0,0,0.13);';

  const paraStyle =
      'font-size:16px;line-height:1.9;margin:0 0 14px 0;'
      'color:inherit;text-align:justify;';

  final buf = StringBuffer();
  for (int i = 0; i < paragraphs.length; i++) {
    final para = paragraphs[i].trim();
    if (para.isEmpty) continue;

    buf.write('<p style="$paraStyle">$para</p>\n');

    if (imageUrl != null && (i == 1 || (i == paragraphs.length - 1 && i < 1))) {
      buf.write('<img src="$imageUrl" style="$imgStyle" loading="lazy" />\n');
      imageUrl = null;
    }
  }

  return buf.toString();
}
