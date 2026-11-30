import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_util');

/// Dart FFI service to communicate with the Gemma C++ backend (via newsBrain.dll).
/// Gemma runs fully offline through llama.cpp — no external API keys or network calls.
class GemmaService {
  GemmaService._internal();
  static final GemmaService instance = GemmaService._internal();

  DynamicLibrary? _lib;
  bool _initialized = false;
  bool _modelLoaded = false;

  // Function pointers
  _GemmaLoadDart? _gemmaLoad;
  _GemmaUnloadDart? _gemmaUnload;
  _GemmaIsLoadedDart? _gemmaIsLoaded;
  _GemmaClassifyDart? _gemmaClassify;
  _GemmaSentimentDart? _gemmaSentiment;
  _GemmaSummarizeDart? _gemmaSummarize;
  _GemmaIsRealNewsDart? _gemmaIsRealNews;
  _GemmaFreeStringDart? _gemmaFreeString;
  _GemmaVersionDart? _gemmaVersion;
  _GemmaLastErrorDart? _gemmaLastError;

  bool get isAvailable {
    _ensureInitialized();
    return _lib != null;
  }

  bool get modelLoaded => _modelLoaded;

  void _ensureInitialized() {
    if (_initialized) return;
    _initialized = true;

    if (_isWeb) return;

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
        _gemmaLoad = _lib!
            .lookupFunction<_GemmaLoadC, _GemmaLoadDart>('newsbrain_gemma_load');
        _gemmaUnload = _lib!
            .lookupFunction<_GemmaUnloadC, _GemmaUnloadDart>(
                'newsbrain_gemma_unload');
        _gemmaIsLoaded = _lib!
            .lookupFunction<_GemmaIsLoadedC, _GemmaIsLoadedDart>(
                'newsbrain_gemma_is_loaded');
        _gemmaClassify = _lib!
            .lookupFunction<_GemmaClassifyC, _GemmaClassifyDart>(
                'newsbrain_gemma_classify');
        _gemmaSentiment = _lib!
            .lookupFunction<_GemmaSentimentC, _GemmaSentimentDart>(
                'newsbrain_gemma_sentiment');
        _gemmaSummarize = _lib!
            .lookupFunction<_GemmaSummarizeC, _GemmaSummarizeDart>(
                'newsbrain_gemma_summarize');
        _gemmaIsRealNews = _lib!
            .lookupFunction<_GemmaIsRealNewsC, _GemmaIsRealNewsDart>(
                'newsbrain_gemma_is_real_news');
        _gemmaFreeString = _lib!
            .lookupFunction<_GemmaFreeStringC, _GemmaFreeStringDart>(
                'newsbrain_gemma_free_string');
        _gemmaVersion = _lib!
            .lookupFunction<_GemmaVersionC, _GemmaVersionDart>(
                'newsbrain_gemma_version');
        _gemmaLastError = _lib!
            .lookupFunction<_GemmaLastErrorC, _GemmaLastErrorDart>(
                'newsbrain_gemma_last_error');
      }
    } catch (e) {
      // Library not found or platform unsupported - handled gracefully
    }
  }

  /// Load a Gemma GGUF model into memory.
  /// [modelPath] path to the .gguf file (e.g. 'gemma-2b-it-q4_k_m.gguf')
  /// [ctxSize] context window size in tokens (default 4096)
  /// [nGpuLayers] number of layers to offload to GPU (0 = CPU only)
  /// [nThreads] number of CPU threads (default 4)
  Future<int> loadModel({
    required String modelPath,
    int ctxSize = 4096,
    int nGpuLayers = 0,
    int nThreads = 4,
  }) async {
    _ensureInitialized();
    if (_gemmaLoad == null) return -1;

    final ptr = modelPath.toNativeUtf8();
    try {
      final rc = _gemmaLoad!(ptr, ctxSize, nGpuLayers, nThreads);
      _modelLoaded = rc == 0;
      return rc;
    } finally {
      calloc.free(ptr);
    }
  }

  /// Unload the Gemma model and free memory.
  Future<void> unloadModel() async {
    _ensureInitialized();
    if (_gemmaUnload == null) return;
    _gemmaUnload!();
    _modelLoaded = false;
  }

  /// Returns 1 if a Gemma model is currently loaded, 0 otherwise.
  Future<int> isModelLoaded() async {
    _ensureInitialized();
    if (_gemmaIsLoaded == null) return 0;
    return _gemmaIsLoaded!();
  }

  /// Classify an article using Gemma.
  /// Returns a map with category, confidence, reasoning.
  Future<Map<String, dynamic>?> classifyArticle({
    required String title,
    required String content,
    required String summary,
  }) async {
    _ensureInitialized();
    if (_gemmaClassify == null || _gemmaFreeString == null) return null;

    final titlePtr = title.toNativeUtf8();
    final contentPtr = content.toNativeUtf8();
    final summaryPtr = summary.toNativeUtf8();
    try {
      final resPtr = _gemmaClassify!(titlePtr, contentPtr, summaryPtr);
      if (resPtr == nullptr) return null;
      final jsonStr = resPtr.toDartString();
      _gemmaFreeString!(resPtr);
      return jsonDecode(jsonStr) as Map<String, dynamic>?;
    } finally {
      calloc.free(titlePtr);
      calloc.free(contentPtr);
      calloc.free(summaryPtr);
    }
  }

  /// Analyze sentiment of text using Gemma.
  /// Returns a double between -1.0 (negative) and 1.0 (positive).
  Future<double> analyzeSentiment(String text) async {
    _ensureInitialized();
    if (_gemmaSentiment == null) return 0.0;

    final textPtr = text.toNativeUtf8();
    try {
      return _gemmaSentiment!(textPtr);
    } finally {
      calloc.free(textPtr);
    }
  }

  /// Summarize text using Gemma.
  /// [maxLength] maximum summary length in characters.
  /// Returns a map with summary and key_points.
  Future<Map<String, dynamic>?> summarize({
    required String text,
    int maxLength = 400,
  }) async {
    _ensureInitialized();
    if (_gemmaSummarize == null || _gemmaFreeString == null) return null;

    final textPtr = text.toNativeUtf8();
    try {
      final resPtr = _gemmaSummarize!(textPtr, maxLength);
      if (resPtr == nullptr) return null;
      final jsonStr = resPtr.toDartString();
      _gemmaFreeString!(resPtr);
      return jsonDecode(jsonStr) as Map<String, dynamic>?;
    } finally {
      calloc.free(textPtr);
    }
  }

  /// Determine whether the item looks like a real news article using Gemma.
  /// Returns true for real news, false for boilerplate/nav/non-article.
  Future<bool> isRealNews({
    required String title,
    required String content,
    required String summary,
    String url = '',
  }) async {
    _ensureInitialized();
    if (_gemmaIsRealNews == null) return false;

    final titlePtr = title.toNativeUtf8();
    final contentPtr = content.toNativeUtf8();
    final summaryPtr = summary.toNativeUtf8();
    final urlPtr = url.toNativeUtf8();
    try {
      final result = _gemmaIsRealNews!(
        titlePtr,
        contentPtr,
        summaryPtr,
        urlPtr,
      );
      return result == 1;
    } finally {
      calloc.free(titlePtr);
      calloc.free(contentPtr);
      calloc.free(summaryPtr);
      calloc.free(urlPtr);
    }
  }

  /// Get the Gemma backend version string.
  String getVersion() {
    _ensureInitialized();
    if (_gemmaVersion == null) return 'N/A';
    return _gemmaVersion!().toDartString();
  }

  /// Get the last Gemma error message.
  String getLastError() {
    _ensureInitialized();
    if (_gemmaLastError == null) return '';
    return _gemmaLastError!().toDartString();
  }
}

// ── C typedefs ──

typedef _GemmaLoadC = Int32 Function(
    Pointer<Utf8> model_path, Int32 ctx_size, Int32 n_gpu_layers, Int32 n_threads);
typedef _GemmaLoadDart = int Function(
    Pointer<Utf8> model_path, int ctx_size, int n_gpu_layers, int n_threads);

typedef _GemmaUnloadC = Void Function();
typedef _GemmaUnloadDart = void Function();

typedef _GemmaIsLoadedC = Int32 Function();
typedef _GemmaIsLoadedDart = int Function();

typedef _GemmaClassifyC = Pointer<Utf8> Function(
    Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);
typedef _GemmaClassifyDart = Pointer<Utf8> Function(
    Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary);

typedef _GemmaSentimentC = Double Function(Pointer<Utf8> text);
typedef _GemmaSentimentDart = double Function(Pointer<Utf8> text);

typedef _GemmaSummarizeC = Pointer<Utf8> Function(
    Pointer<Utf8> text, Int32 max_length);
typedef _GemmaSummarizeDart = Pointer<Utf8> Function(
    Pointer<Utf8> text, int max_length);

typedef _GemmaIsRealNewsC = Int32 Function(
    Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary, Pointer<Utf8> url);
typedef _GemmaIsRealNewsDart = int Function(
    Pointer<Utf8> title, Pointer<Utf8> content, Pointer<Utf8> summary, Pointer<Utf8> url);

typedef _GemmaFreeStringC = Void Function(Pointer<Utf8> str);
typedef _GemmaFreeStringDart = void Function(Pointer<Utf8> str);

typedef _GemmaVersionC = Pointer<Utf8> Function();
typedef _GemmaVersionDart = Pointer<Utf8> Function();

typedef _GemmaLastErrorC = Pointer<Utf8> Function();
typedef _GemmaLastErrorDart = Pointer<Utf8> Function();
