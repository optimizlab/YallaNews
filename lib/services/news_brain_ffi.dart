import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;
import '../models/news_model.dart';
import 'news_title_cleaner.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_util');

/// Fetches raw HTML from a URL using the Dart http package.
/// Used on platforms where C++ cannot access the network directly (Android, iOS, Linux, macOS).
Future<String?> _fetchHtmlDart(String url) async {
  try {
    final response = await http.get(
      Uri.parse(url),
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36 NewsBrain/1.0',
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'ar,en-US,en;q=0.9',
      },
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.body;
    }
    return null;
  } catch (_) {
    return null;
  }
}

DynamicLibrary? _openNewsBrainLibrary() {
  if (_isWeb) return null;
  try {
    if (Platform.isWindows) {
      final possiblePaths = [
        'newsBrain.dll',
        'windows/runner/newsBrain.dll',
        'build/windows/x64/runner/Debug/newsBrain.dll',
        'build/windows/x64/runner/Release/newsBrain.dll',
      ];
      for (final p in possiblePaths) {
        try {
          return DynamicLibrary.open(p);
        } catch (_) {}
      }
    } else if (Platform.isAndroid || Platform.isLinux) {
      return DynamicLibrary.open('libnewsBrain.so');
    } else if (Platform.isMacOS) {
      return DynamicLibrary.open('libnewsBrain.dylib');
    } else if (Platform.isIOS) {
      return DynamicLibrary.process();
    }
  } catch (_) {}
  return null;
}

String? _extractArticleUrlInIsolate(String url) {
  final lib = _openNewsBrainLibrary();
  if (lib == null) return null;
  final extractFn = lib.lookupFunction<_ExtractArticleUrlC, _ExtractArticleUrlDart>(
    'newsbrain_extract_article_url',
  );
  final freeFn = lib.lookupFunction<_FreeStringC, _FreeStringDart>(
    'newsbrain_free_string',
  );
  final urlPtr = url.toNativeUtf8();
  try {
    final resPtr = extractFn(urlPtr);
    if (resPtr == nullptr) return null;
    final jsonStr = resPtr.toDartString();
    freeFn(resPtr);
    return jsonStr;
  } finally {
    calloc.free(urlPtr);
  }
}

String? _extractArticleHtmlInIsolate(String html, String url) {
  final lib = _openNewsBrainLibrary();
  if (lib == null) return null;
  final extractFn = lib.lookupFunction<_ExtractArticleHtmlC, _ExtractArticleHtmlDart>(
    'newsbrain_extract_article_html',
  );
  final freeFn = lib.lookupFunction<_FreeStringC, _FreeStringDart>(
    'newsbrain_free_string',
  );
  final htmlPtr = html.toNativeUtf8();
  final urlPtr = url.toNativeUtf8();
  try {
    final resPtr = extractFn(htmlPtr, urlPtr);
    if (resPtr == nullptr) return null;
    final jsonStr = resPtr.toDartString();
    freeFn(resPtr);
    return jsonStr;
  } finally {
    calloc.free(htmlPtr);
    calloc.free(urlPtr);
  }
}

/// Returns true if we should fetch HTML in Dart (non-Windows platforms)
bool get _useDartHttp => !Platform.isWindows;

/// Representation of a single PageNode within the compact PageSkeleton
class PageNode {
  final int id;
  final String type;
  final int depth;
  final int parent;
  final String tag;
  final String role;
  final String className;
  final String idAttr;
  final String text;
  final int textLength;
  final int linkCount;
  final int imageCount;
  final double linkDensity;
  final double textDensity;
  final double contentScore;
  final bool isGarbage;
  final List<int> children;

  const PageNode({
    required this.id,
    required this.type,
    required this.depth,
    required this.parent,
    required this.tag,
    required this.role,
    required this.className,
    required this.idAttr,
    required this.text,
    required this.textLength,
    required this.linkCount,
    required this.imageCount,
    required this.linkDensity,
    required this.textDensity,
    required this.contentScore,
    required this.isGarbage,
    required this.children,
  });

  factory PageNode.fromJson(Map<String, dynamic> json) {
    return PageNode(
      id: json['id'] as int? ?? -1,
      type: json['type'] as String? ?? 'UNKNOWN',
      depth: json['depth'] as int? ?? 0,
      parent: json['parent'] as int? ?? -1,
      tag: json['tag'] as String? ?? '',
      role: json['role'] as String? ?? '',
      className: json['className'] as String? ?? '',
      idAttr: json['idAttr'] as String? ?? '',
      text: json['text'] as String? ?? '',
      textLength: json['textLength'] as int? ?? 0,
      linkCount: json['linkCount'] as int? ?? 0,
      imageCount: json['imageCount'] as int? ?? 0,
      linkDensity: (json['linkDensity'] as num?)?.toDouble() ?? 0.0,
      textDensity: (json['textDensity'] as num?)?.toDouble() ?? 0.0,
      contentScore: (json['contentScore'] as num?)?.toDouble() ?? 0.0,
      isGarbage: json['isGarbage'] as bool? ?? false,
      children: (json['children'] as List<dynamic>?)?.map((e) => e as int).toList() ?? [],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'depth': depth,
    'parent': parent,
    'tag': tag,
    'role': role,
    'className': className,
    'idAttr': idAttr,
    'text': text,
    'textLength': textLength,
    'linkCount': linkCount,
    'imageCount': imageCount,
    'linkDensity': linkDensity,
    'textDensity': textDensity,
    'contentScore': contentScore,
    'isGarbage': isGarbage,
    'children': children,
  };
}

/// Metadata extracted from HTML (Title, OpenGraph, JSON-LD, etc.)
class PageMetadata {
  final String title;
  final String description;
  final String canonicalUrl;
  final String author;
  final String publishDate;
  final String language;
  final String siteName;
  final String ogTitle;
  final String ogDescription;
  final String ogImage;
  final String ogType;
  final String schemaType;
  final String jsonLd;
  final Map<String, dynamic> openGraph;

  const PageMetadata({
    this.title = '',
    this.description = '',
    this.canonicalUrl = '',
    this.author = '',
    this.publishDate = '',
    this.language = '',
    this.siteName = '',
    this.ogTitle = '',
    this.ogDescription = '',
    this.ogImage = '',
    this.ogType = '',
    this.schemaType = '',
    this.jsonLd = '',
    this.openGraph = const {},
  });

  factory PageMetadata.fromJson(Map<String, dynamic> json) {
    return PageMetadata(
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      canonicalUrl: json['canonicalUrl'] as String? ?? '',
      author: json['author'] as String? ?? '',
      publishDate: json['publishDate'] as String? ?? '',
      language: json['language'] as String? ?? '',
      siteName: json['siteName'] as String? ?? '',
      ogTitle: json['ogTitle'] as String? ?? '',
      ogDescription: json['ogDescription'] as String? ?? '',
      ogImage: json['ogImage'] as String? ?? '',
      ogType: json['ogType'] as String? ?? '',
      schemaType: json['schemaType'] as String? ?? '',
      jsonLd: json['jsonLd'] as String? ?? '',
      openGraph: json['openGraph'] as Map<String, dynamic>? ?? {},
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'canonicalUrl': canonicalUrl,
    'author': author,
    'publishDate': publishDate,
    'language': language,
    'siteName': siteName,
    'ogTitle': ogTitle,
    'ogDescription': ogDescription,
    'ogImage': ogImage,
    'ogType': ogType,
    'schemaType': schemaType,
    'jsonLd': jsonLd,
    'openGraph': openGraph,
  };
}

/// Image detected inside webpage
class ImageCandidate {
  final String src;
  final String alt;
  final String caption;
  final int width;
  final int height;
  final int nodeId;
  final double relevanceScore;
  final bool isLead;

  const ImageCandidate({
    required this.src,
    this.alt = '',
    this.caption = '',
    this.width = 0,
    this.height = 0,
    this.nodeId = -1,
    this.relevanceScore = 0.0,
    this.isLead = false,
  });

  factory ImageCandidate.fromJson(Map<String, dynamic> json) {
    return ImageCandidate(
      src: json['src'] as String? ?? '',
      alt: json['alt'] as String? ?? '',
      caption: json['caption'] as String? ?? '',
      width: json['width'] as int? ?? 0,
      height: json['height'] as int? ?? 0,
      nodeId: json['nodeId'] as int? ?? -1,
      relevanceScore: (json['relevanceScore'] as num?)?.toDouble() ?? 0.0,
      isLead: json['isLead'] as bool? ?? false,
    );
  }
}

/// An identified candidate region that looks like a news article
class ArticleCandidate {
  final int candidateId;
  final int rootNodeId;
  final double score;
  final int nodeCount;
  final int textLength;
  final int paragraphCount;
  final int imageCount;
  final int linkCount;
  final double linkDensity;
  final String previewText;
  final List<int> memberNodeIds;

  const ArticleCandidate({
    required this.candidateId,
    required this.rootNodeId,
    required this.score,
    required this.nodeCount,
    required this.textLength,
    required this.paragraphCount,
    required this.imageCount,
    required this.linkCount,
    required this.linkDensity,
    required this.previewText,
    required this.memberNodeIds,
  });

  factory ArticleCandidate.fromJson(Map<String, dynamic> json) {
    return ArticleCandidate(
      candidateId: json['candidateId'] as int? ?? 0,
      rootNodeId: json['rootNodeId'] as int? ?? -1,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      nodeCount: json['nodeCount'] as int? ?? 0,
      textLength: json['textLength'] as int? ?? 0,
      paragraphCount: json['paragraphCount'] as int? ?? 0,
      imageCount: json['imageCount'] as int? ?? 0,
      linkCount: json['linkCount'] as int? ?? 0,
      linkDensity: (json['linkDensity'] as num?)?.toDouble() ?? 0.0,
      previewText: json['previewText'] as String? ?? '',
      memberNodeIds: (json['memberNodeIds'] as List<dynamic>?)?.map((e) => e as int).toList() ?? [],
    );
  }
}

/// Milestone 1: PageSkeleton output structure
class PageSkeleton {
  final String url;
  final String canonicalUrl;
  final PageMetadata metadata;
  final List<PageNode> nodes;
  final List<ImageCandidate> images;
  final List<ArticleCandidate> candidates;

  const PageSkeleton({
    required this.url,
    required this.canonicalUrl,
    required this.metadata,
    required this.nodes,
    required this.images,
    required this.candidates,
  });

  factory PageSkeleton.fromJson(Map<String, dynamic> json) {
    return PageSkeleton(
      url: json['url'] as String? ?? '',
      canonicalUrl: json['canonicalUrl'] as String? ?? '',
      metadata: PageMetadata.fromJson(json['metadata'] as Map<String, dynamic>? ?? {}),
      nodes: (json['nodes'] as List<dynamic>?)?.map((e) => PageNode.fromJson(e as Map<String, dynamic>)).toList() ?? [],
      images: (json['images'] as List<dynamic>?)?.map((e) => ImageCandidate.fromJson(e as Map<String, dynamic>)).toList() ?? [],
      candidates: (json['candidates'] as List<dynamic>?)?.map((e) => ArticleCandidate.fromJson(e as Map<String, dynamic>)).toList() ?? [],
    );
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'canonicalUrl': canonicalUrl,
    'metadata': metadata.toJson(),
    'nodes': nodes.map((e) => e.toJson()).toList(),
    'images': images.map((e) => {
      'src': e.src, 'alt': e.alt, 'caption': e.caption,
      'width': e.width, 'height': e.height, 'nodeId': e.nodeId,
      'relevanceScore': e.relevanceScore, 'isLead': e.isLead,
    }).toList(),
    'candidates': candidates.map((e) => {
      'candidateId': e.candidateId, 'rootNodeId': e.rootNodeId,
      'score': e.score, 'nodeCount': e.nodeCount, 'textLength': e.textLength,
      'paragraphCount': e.paragraphCount, 'imageCount': e.imageCount,
      'linkCount': e.linkCount, 'linkDensity': e.linkDensity,
      'previewText': e.previewText, 'memberNodeIds': e.memberNodeIds,
    }).toList(),
  };
}

/// Content block in reconstructed NewsArticle
class ArticleBlock {
  final String type; // PARAGRAPH, HEADING, SUBTITLE, IMAGE, QUOTE, LIST
  final String text;
  final int headingLevel;
  final String? imageUrl;
  final String? caption;
  final String? alt;
  final List<String> listItems;

  const ArticleBlock({
    required this.type,
    this.text = '',
    this.headingLevel = 2,
    this.imageUrl,
    this.caption,
    this.alt,
    this.listItems = const [],
  });

  factory ArticleBlock.fromJson(Map<String, dynamic> json) {
    return ArticleBlock(
      type: json['type'] as String? ?? 'PARAGRAPH',
      text: json['text'] as String? ?? '',
      headingLevel: json['headingLevel'] as int? ?? 2,
      imageUrl: json['imageUrl'] as String?,
      caption: json['caption'] as String?,
      alt: json['alt'] as String?,
      listItems: (json['listItems'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
    );
  }
}

/// Reconstructed Human-Reading NewsArticle
class NewsArticle {
  final String url;
  final String canonicalUrl;
  final String title;
  final String subtitle;
  final String author;
  final String publishDate;
  final String language;
  final String siteName;
  final String leadImageUrl;
  final String leadImageCaption;
  final List<ArticleBlock> blocks;
  final String plainText;
  final int wordCount;
  final int readingTimeMinutes;
  final double confidenceScore;

  const NewsArticle({
    required this.url,
    required this.canonicalUrl,
    required this.title,
    required this.subtitle,
    required this.author,
    required this.publishDate,
    required this.language,
    required this.siteName,
    required this.leadImageUrl,
    required this.leadImageCaption,
    required this.blocks,
    required this.plainText,
    required this.wordCount,
    required this.readingTimeMinutes,
    required this.confidenceScore,
  });

  factory NewsArticle.fromJson(Map<String, dynamic> json) {
    return NewsArticle(
      url: json['url'] as String? ?? '',
      canonicalUrl: json['canonicalUrl'] as String? ?? '',
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
      author: json['author'] as String? ?? '',
      publishDate: json['publishDate'] as String? ?? '',
      language: json['language'] as String? ?? '',
      siteName: json['siteName'] as String? ?? '',
      leadImageUrl: json['leadImageUrl'] as String? ?? '',
      leadImageCaption: json['leadImageCaption'] as String? ?? '',
      blocks: (json['blocks'] as List<dynamic>?)?.map((e) => ArticleBlock.fromJson(e as Map<String, dynamic>)).toList() ?? [],
      plainText: json['plainText'] as String? ?? '',
      wordCount: json['wordCount'] as int? ?? 0,
      readingTimeMinutes: json['readingTimeMinutes'] as int? ?? 1,
      confidenceScore: (json['confidenceScore'] as num?)?.toDouble() ?? 0.0,
    );
  }

  /// Converts this NewsArticle directly to the app's NewsModel
NewsModel toNewsModel({String? category}) {
    final effectiveContent = plainText.isNotEmpty ? plainText : (subtitle.isNotEmpty ? subtitle : '');
    final effectiveSummary = subtitle.isNotEmpty ? subtitle : (plainText.isNotEmpty && plainText.length <= 200 ? plainText : (plainText.length > 200 ? plainText.substring(0, 200) : ''));
    final cleanSiteName = NewsModel.decodeHtmlEntities(siteName);
    final titleResult = NewsTitleCleaner.clean(
      title,
      sourceName: cleanSiteName,
      sourceUrl: url,
      siteName: cleanSiteName,
    );
    final cleanTitle = titleResult.cleanedTitle;
    final cleanSummary = NewsModel.decodeHtmlEntities(effectiveSummary);
    final cleanContent = NewsModel.decodeHtmlEntities(effectiveContent);
    final cleanAuthor = NewsModel.decodeHtmlEntities(author);
    final sourceDomain = cleanSiteName.isNotEmpty
        ? cleanSiteName
        : (Uri.tryParse(url)?.host ?? '');
    final sourceAttribution = <Map<String, dynamic>>[
      {
        'name': cleanAuthor.isNotEmpty ? cleanAuthor : cleanSiteName,
        'domain': sourceDomain,
        'url': url,
        'title': cleanTitle,
        'publishDate': publishDate,
      }
    ];
    return NewsModel(
      url: url.isNotEmpty ? url : canonicalUrl,
      title: cleanTitle,
      summary: cleanSummary,
      content: cleanContent,
      imageUrl: leadImageUrl,
      category: category ?? 'General',
      sentiment: 0.0,
      keywords: const [],
      logs: '[newsBrain] Rebuilt from PageSkeleton',
      author: cleanAuthor,
      publishDate: publishDate.isNotEmpty ? publishDate : DateTime.now().toIso8601String(),
      sourceCount: 1,
      sources: cleanSiteName.isNotEmpty
          ? [cleanSiteName]
          : (Uri.tryParse(url)?.host != null ? [Uri.parse(url).host] : const []),
      structuredData: {'source_attributions': sourceAttribution},
      isFresh: NewsModel.computeFreshness(publishDate.isNotEmpty ? publishDate : DateTime.now().toIso8601String()),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// C API Typedefs
// ─────────────────────────────────────────────────────────────

typedef _GetVersionC = Pointer<Utf8> Function();
typedef _GetVersionDart = Pointer<Utf8> Function();

typedef _FreeStringC = Void Function(Pointer<Utf8> str);
typedef _FreeStringDart = void Function(Pointer<Utf8> str);

typedef _ScanUrlC = Pointer<Utf8> Function(Pointer<Utf8> url);
typedef _ScanUrlDart = Pointer<Utf8> Function(Pointer<Utf8> url);

typedef _ScanHtmlC = Pointer<Utf8> Function(Pointer<Utf8> html, Pointer<Utf8> url);
typedef _ScanHtmlDart = Pointer<Utf8> Function(Pointer<Utf8> html, Pointer<Utf8> url);

typedef _ExtractArticleUrlC = Pointer<Utf8> Function(Pointer<Utf8> url);
typedef _ExtractArticleUrlDart = Pointer<Utf8> Function(Pointer<Utf8> url);

typedef _ExtractArticleHtmlC = Pointer<Utf8> Function(Pointer<Utf8> html, Pointer<Utf8> url);
typedef _ExtractArticleHtmlDart = Pointer<Utf8> Function(Pointer<Utf8> html, Pointer<Utf8> url);

typedef _ClassifyArticleC = Pointer<Utf8> Function(Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);
typedef _ClassifyArticleDart = Pointer<Utf8> Function(Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);

typedef _ClassifyCategoryC = Pointer<Utf8> Function(Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);
typedef _ClassifyCategoryDart = Pointer<Utf8> Function(Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);

typedef _AnalyzeSentimentC = Double Function(Pointer<Utf8> text);
typedef _AnalyzeSentimentDart = double Function(Pointer<Utf8> text);

/// Press-editor AI validation: returns 1 when the item looks like a real news
/// article, 0 when it is a section header, category page, nav link, digest, or
/// any non-article boilerplate.
typedef _IsRealNewsC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _IsRealNewsDart = int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);

/// Dart FFI Service to communicate with newsBrain C++ DLL
class NewsBrainService {
  NewsBrainService._internal();
  static final NewsBrainService instance = NewsBrainService._internal();

  DynamicLibrary? _lib;
  bool _initialized = false;

  _GetVersionDart? _getVersion;
  _FreeStringDart? _freeString;
  _ScanUrlDart? _scanUrl;
  _ScanHtmlDart? _scanHtml;
  _ExtractArticleUrlDart? _extractArticleUrl;
  _ExtractArticleHtmlDart? _extractArticleHtml;
  _ClassifyArticleDart? _classifyArticle;
  _ClassifyCategoryDart? _classifyCategory;
  _AnalyzeSentimentDart? _analyzeSentiment;
  _IsRealNewsDart? _isRealNews;

  bool get isAvailable {
    _ensureInitialized();
    return _lib != null;
  }

  void _ensureInitialized() {
    if (_initialized) return;
    _initialized = true;

    if (_isWeb) return;

    try {
      if (Platform.isWindows) {
        // Try multiple paths: local directory, runner folder, build outputs
        final possiblePaths = [
          'newsBrain.dll',
          'windows/runner/newsBrain.dll',
          'build/windows/x64/runner/Debug/newsBrain.dll',
          'build/windows/x64/runner/Release/newsBrain.dll',
        ];

        for (final p in possiblePaths) {
          try {
            _lib = DynamicLibrary.open(p);
            break;
          } catch (_) {}
        }
      } else if (Platform.isAndroid || Platform.isLinux) {
        _lib = DynamicLibrary.open('libnewsBrain.so');
      } else if (Platform.isMacOS) {
        _lib = DynamicLibrary.open('libnewsBrain.dylib');
      } else if (Platform.isIOS) {
        _lib = DynamicLibrary.process();
      }

      if (_lib != null) {
        _getVersion = _lib!.lookupFunction<_GetVersionC, _GetVersionDart>('newsbrain_get_version');
        _freeString = _lib!.lookupFunction<_FreeStringC, _FreeStringDart>('newsbrain_free_string');
        _scanUrl = _lib!.lookupFunction<_ScanUrlC, _ScanUrlDart>('newsbrain_scan_url');
        _scanHtml = _lib!.lookupFunction<_ScanHtmlC, _ScanHtmlDart>('newsbrain_scan_html');
        _extractArticleUrl = _lib!.lookupFunction<_ExtractArticleUrlC, _ExtractArticleUrlDart>('newsbrain_extract_article_url');
        _extractArticleHtml = _lib!.lookupFunction<_ExtractArticleHtmlC, _ExtractArticleHtmlDart>('newsbrain_extract_article_html');
        _classifyArticle = _lib!.lookupFunction<_ClassifyArticleC, _ClassifyArticleDart>('newsbrain_classify_article');
        _classifyCategory = _lib!.lookupFunction<_ClassifyCategoryC, _ClassifyCategoryDart>('newsbrain_classify_category');
        _analyzeSentiment = _lib!.lookupFunction<_AnalyzeSentimentC, _AnalyzeSentimentDart>('newsbrain_analyze_sentiment');
        _isRealNews = _lib!.lookupFunction<_IsRealNewsC, _IsRealNewsDart>('newsbrain_is_real_news');
      }
    } catch (e) {
      // Library not found or platform unsupported - handled gracefully via isAvailable check
    }
  }

  String getVersion() {
    _ensureInitialized();
    if (_getVersion == null) return 'N/A';
    final ptr = _getVersion!();
    return ptr.toDartString();
  }

  /// Scan a URL to produce PageSkeleton (Milestone 1)
  /// On Android/iOS: fetches HTML via Dart http, then passes to C++ scanner.
  /// On Windows: C++ handles HTTP directly via WinHTTP.
  Future<PageSkeleton?> scanUrl(String url) async {
    _ensureInitialized();
    if (_lib == null) return null;

    if (_useDartHttp) {
      final html = await _fetchHtmlDart(url);
      if (html == null || html.isEmpty) return null;
      return scanHtml(html, url: url);
    }

    if (_scanUrl == null || _freeString == null) return null;
    final urlPtr = url.toNativeUtf8();
    try {
      final resPtr = _scanUrl!(urlPtr);
      if (resPtr == nullptr) return null;
      final jsonStr = resPtr.toDartString();
      _freeString!(resPtr);
      return PageSkeleton.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
    } finally {
      calloc.free(urlPtr);
    }
  }

  /// Scan raw HTML to produce PageSkeleton (Milestone 1)
  Future<PageSkeleton?> scanHtml(String html, {String url = ''}) async {
    _ensureInitialized();
    if (_scanHtml == null || _freeString == null) return null;

    final htmlPtr = html.toNativeUtf8();
    final urlPtr = url.toNativeUtf8();
    try {
      final resPtr = _scanHtml!(htmlPtr, urlPtr);
      if (resPtr == nullptr) return null;

      final jsonStr = resPtr.toDartString();
      _freeString!(resPtr);

      final Map<String, dynamic> data = jsonDecode(jsonStr);
      return PageSkeleton.fromJson(data);
    } finally {
      calloc.free(htmlPtr);
      calloc.free(urlPtr);
    }
  }

  /// Full extraction pipeline from URL -> NewsArticle
  /// On Android/iOS: fetches HTML via Dart http, then passes to C++ pipeline.
  /// On Windows: C++ handles HTTP directly via WinHTTP inside a worker isolate.
  /// When [expectedLanguage] is provided (e.g. `'ar'`, `'es'`, `'fr'`, `'en'`, `'tr'`),
  /// rejects and returns `null` if the extracted article is not in that language.
  Future<NewsArticle?> extractArticleUrl(
    String url, {
    String? expectedLanguage,
  }) async {
    _ensureInitialized();
    if (_lib == null) return null;

    NewsArticle? article;
    if (_useDartHttp) {
      final html = await _fetchHtmlDart(url);
      if (html == null || html.isEmpty) return null;
      article = await extractArticleHtml(
        html,
        url: url,
        expectedLanguage: expectedLanguage,
      );
      return article;
    }

    if (_extractArticleUrl == null || _freeString == null) return null;
    final jsonStr = await Isolate.run(() => _extractArticleUrlInIsolate(url));
    if (jsonStr == null || jsonStr.isEmpty) return null;
    article = NewsArticle.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
    if (expectedLanguage != null &&
        expectedLanguage.isNotEmpty &&
        !isArticleInLanguage(
          title: article.title,
          content: article.plainText,
          summary: article.subtitle,
          expectedLanguage: expectedLanguage,
        )) {
      return null;
    }
    return article;
  }

  /// Full extraction pipeline from raw HTML -> NewsArticle (runs in worker isolate).
  Future<NewsArticle?> extractArticleHtml(
    String html, {
    String url = '',
    String? expectedLanguage,
  }) async {
    _ensureInitialized();
    if (_extractArticleHtml == null || _freeString == null) return null;

    final jsonStr = await Isolate.run(
      () => _extractArticleHtmlInIsolate(html, url),
    );
    if (jsonStr == null || jsonStr.isEmpty) return null;
    final Map<String, dynamic> data = jsonDecode(jsonStr);
    final article = NewsArticle.fromJson(data);
    if (expectedLanguage != null &&
        expectedLanguage.isNotEmpty &&
        !isArticleInLanguage(
          title: article.title,
          content: article.plainText,
          summary: article.subtitle,
          expectedLanguage: expectedLanguage,
        )) {
      return null;
    }
    return article;
  }

  /// Normalizes and cleans a news headline by removing contextual publisher
  /// attribution while preserving editorial content.
  TitleCleaningResult cleanTitle(
    String rawTitle, {
    String? sourceName,
    String? sourceUrl,
    String? siteName,
  }) {
    return NewsTitleCleaner.clean(
      rawTitle,
      sourceName: sourceName,
      sourceUrl: sourceUrl,
      siteName: siteName,
    );
  }

  /// Normalizes a language tag (e.g. `'ar_MA'`, `'es-ES'`, `'Arabic'`) to a
  /// 2-letter code (`'ar'`, `'en'`, `'fr'`, `'es'`, `'tr'`).
  static String normalizeLanguageCode(String language) {
    final norm = language.trim().toLowerCase().replaceAll('_', '-');
    if (norm.isEmpty) return '';
    if (norm.startsWith('ar') || norm == 'arabic') return 'ar';
    if (norm.startsWith('es') || norm == 'spanish') return 'es';
    if (norm.startsWith('fr') || norm == 'french') return 'fr';
    if (norm.startsWith('tr') || norm == 'turkish') return 'tr';
    if (norm.startsWith('en') || norm == 'english') return 'en';
    return norm.split('-').first;
  }

  /// Detects the primary language (`'ar'`, `'en'`, `'fr'`, `'es'`, `'tr'`, or
  /// `'unknown'`) of [text] using script counts and stopword/diacritic scoring.
  static String detectTextLanguage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 'unknown';

    int arabicChars = 0;
    int latinChars = 0;
    for (final rune in trimmed.runes) {
      if ((rune >= 0x0600 && rune <= 0x06FF) ||
          (rune >= 0x0750 && rune <= 0x077F) ||
          (rune >= 0x08A0 && rune <= 0x08FF) ||
          (rune >= 0xFB50 && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF)) {
        arabicChars++;
      } else if ((rune >= 0x0041 && rune <= 0x005A) ||
          (rune >= 0x0061 && rune <= 0x007A) ||
          (rune >= 0x00C0 && rune <= 0x024F)) {
        latinChars++;
      }
    }

    final totalLetters = arabicChars + latinChars;
    if (totalLetters == 0) return 'unknown';
    if (arabicChars > 0 && arabicChars >= latinChars) {
      return 'ar';
    }
    if (arabicChars >= 12 && (arabicChars / totalLetters) >= 0.35) {
      return 'ar';
    }

    final lower = trimmed.toLowerCase();
    final tokens = lower
        .split(RegExp(r'[^\p{L}]+', unicode: true))
        .where((w) => w.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return 'unknown';

    const enStop = <String>{
      'the', 'and', 'for', 'with', 'that', 'this', 'from', 'was', 'were',
      'are', 'have', 'has', 'had', 'said', 'will', 'would', 'about', 'after',
      'which', 'their', 'been', 'into', 'they', 'more', 'than', 'over',
    };
    const frStop = <String>{
      'le', 'la', 'les', 'des', 'du', 'un', 'une', 'dans', 'pour', 'avec',
      'sur', 'par', 'est', 'sont', 'qui', 'que', 'pas', 'plus', 'selon',
      'après', 'cette', 'aux', 'mais', 'entre', 'ont', 'été', 'comme',
    };
    const esStop = <String>{
      'el', 'la', 'los', 'las', 'del', 'que', 'para', 'con', 'por', 'una',
      'uno', 'como', 'pero', 'más', 'según', 'sobre', 'entre', 'también',
      'después', 'esta', 'este', 'son', 'fue', 'han', 'desde', 'hasta',
    };
    const trStop = <String>{
      've', 'bir', 'bu', 'için', 'ile', 'olan', 'olarak', 'daha', 'çok',
      'dedi', 'sonra', 'göre', 'kadar', 'ancak', 'ama', 'gibi', 'değil',
      'üzerinde', 'tarafından', 'yeni', 'büyük', 'oldu', 'etti',
    };

    int enScore = 0;
    int frScore = 0;
    int esScore = 0;
    int trScore = 0;

    for (final w in tokens) {
      if (enStop.contains(w)) enScore += 2;
      if (frStop.contains(w)) frScore += 2;
      if (esStop.contains(w)) esScore += 2;
      if (trStop.contains(w)) trScore += 2;
    }

    // Distinct script diacritic/punctuation signals
    if (RegExp(r'[ğĞşŞıİ]').hasMatch(trimmed)) trScore += 8;
    if (RegExp(r'[ñÑ¿¡]').hasMatch(trimmed)) esScore += 8;
    if (RegExp(r'[àâèêëîïôùûœæ«»]').hasMatch(lower)) frScore += 4;
    if (RegExp(r'[áíóú]').hasMatch(lower)) esScore += 2;
    if (RegExp(r'[çöü]').hasMatch(lower)) {
      trScore += 1;
      frScore += 1;
    }

    final scores = <String, int>{
      'en': enScore,
      'fr': frScore,
      'es': esScore,
      'tr': trScore,
    };

    String bestLang = 'unknown';
    int bestScore = 0;
    for (final entry in scores.entries) {
      if (entry.value > bestScore) {
        bestScore = entry.value;
        bestLang = entry.key;
      }
    }
    return bestScore >= 2 ? bestLang : 'unknown';
  }

  /// Returns `true` when the article's title/summary/content matches
  /// [expectedLanguage] (the user's active app language).
  bool isArticleInLanguage({
    required String title,
    required String content,
    required String summary,
    required String expectedLanguage,
  }) {
    final target = normalizeLanguageCode(expectedLanguage);
    if (target.isEmpty) return true;

    final combined = '${title.trim()} ${summary.trim()} ${content.trim()}'.trim();
    if (combined.length < 15) return false;

    final detected = detectTextLanguage(combined);
    if (detected == target) return true;

    // For Arabic app sessions, strictly require Arabic script in the title/body.
    if (target == 'ar') {
      return false;
    }

    // Reject if clearly identified as another language (e.g. Arabic/English/French/etc.).
    if (detected != 'unknown' && detected != target) {
      return false;
    }

    // When unknown (short/ambiguous Latin snippet), reject if it contains Arabic.
    if (RegExp(r'[\u0600-\u06FF]').hasMatch(combined)) {
      return false;
    }
    return true;
  }

  /// Classify article via C++ NLP and return raw JSON with category/sentiment/keywords/entities.
  Future<Map<String, dynamic>?> classifyArticle(String title, String content, String summary) async {
    _ensureInitialized();
    if (_classifyArticle == null || _freeString == null) return null;

    final titlePtr = title.toNativeUtf8();
    final contentPtr = content.toNativeUtf8();
    final summaryPtr = summary.toNativeUtf8();
    try {
      final resPtr = _classifyArticle!(titlePtr, contentPtr, summaryPtr);
      if (resPtr == nullptr) return null;
      final jsonStr = resPtr.toDartString();
      _freeString!(resPtr);
      return jsonDecode(jsonStr) as Map<String, dynamic>?;
    } finally {
      calloc.free(titlePtr);
      calloc.free(contentPtr);
      calloc.free(summaryPtr);
    }
  }

  /// Classify article category via C++ NLP.
  Future<String?> classifyCategory(String title, String content, String summary) async {
    _ensureInitialized();
    if (_classifyCategory == null || _freeString == null) return null;

    final titlePtr = title.toNativeUtf8();
    final contentPtr = content.toNativeUtf8();
    final summaryPtr = summary.toNativeUtf8();
    try {
      final resPtr = _classifyCategory!(titlePtr, contentPtr, summaryPtr);
      if (resPtr == nullptr) return null;
      final category = resPtr.toDartString();
      _freeString!(resPtr);
      return category;
    } finally {
      calloc.free(titlePtr);
      calloc.free(contentPtr);
      calloc.free(summaryPtr);
    }
  }

  /// Analyze sentiment via C++ NLP.
  Future<double> analyzeSentiment(String text) async {
    _ensureInitialized();
    if (_analyzeSentiment == null) return 0.0;

    final textPtr = text.toNativeUtf8();
    try {
      return _analyzeSentiment!(textPtr);
    } finally {
      calloc.free(textPtr);
    }
  }

  /// Press-editor AI validation: returns true when the item looks like a real
  /// news article, false when it is a section header, category page, nav link,
  /// digest, or any non-article boilerplate.
  Future<bool> isRealNews({
    required String title,
    required String content,
    required String summary,
    String url = '',
  }) async {
    _ensureInitialized();
    if (_isRealNews == null) return false;

    final titlePtr = title.toNativeUtf8();
    final contentPtr = content.toNativeUtf8();
    final summaryPtr = summary.toNativeUtf8();
    final urlPtr = url.toNativeUtf8();
    try {
      final result = _isRealNews!(titlePtr, contentPtr, summaryPtr, urlPtr);
      return result == 1;
    } finally {
      calloc.free(titlePtr);
      calloc.free(contentPtr);
      calloc.free(summaryPtr);
      calloc.free(urlPtr);
    }
  }
}

