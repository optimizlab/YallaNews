#ifndef NEWSBRAIN_GEMMA_BACKEND_H
#define NEWSBRAIN_GEMMA_BACKEND_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <mutex>
#include <memory>

#ifdef _WIN32
  #ifdef NEWSBRAIN_EXPORTS
    #define GEMMA_BACKEND_EXPORT __declspec(dllexport)
  #else
    #define GEMMA_BACKEND_EXPORT __declspec(dllimport)
  #endif
#else
  #define GEMMA_BACKEND_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Load a Gemma GGUF model into memory. Returns 0 on success, nonzero on failure.
// model_path: path to the .gguf file (e.g. gemma-2b-it-q4_k_m.gguf)
// ctx_size: context window size in tokens (default 4096)
// n_gpu_layers: number of layers to offload to GPU (0 = CPU only)
// n_threads: number of CPU threads for inference
GEMMA_BACKEND_EXPORT int gemma_backend_load(
    const char* model_path,
    int32_t ctx_size,
    int32_t n_gpu_layers,
    int32_t n_threads
);

// Unload the model and free all memory.
GEMMA_BACKEND_EXPORT void gemma_backend_unload();

// Returns 1 if a model is currently loaded, 0 otherwise.
GEMMA_BACKEND_EXPORT int gemma_backend_is_loaded();

// Classify a news article into a category using Gemma.
// Returns a JSON string (caller must free with gemma_backend_free_string):
//   {"category":"POLITICS","confidence":0.92,"reasoning":"..."}
// title/content/summary: article text (UTF-8)
GEMMA_BACKEND_EXPORT const char* gemma_backend_classify(
    const char* title,
    const char* content,
    const char* summary
);

// Analyze sentiment of text using Gemma.
// Returns a double between -1.0 (negative) and 1.0 (positive).
GEMMA_BACKEND_EXPORT double gemma_backend_sentiment(const char* text);

// Summarize text using Gemma.
// Returns a JSON string (caller must free with gemma_backend_free_string):
//   {"summary":"...","key_points":["...","..."]}
// max_length: maximum summary length in characters
GEMMA_BACKEND_EXPORT const char* gemma_backend_summarize(
    const char* text,
    int32_t max_length
);

// Determine whether the item looks like a real news article.
// Returns 1 for real news, 0 for boilerplate/nav/non-article.
GEMMA_BACKEND_EXPORT int gemma_backend_is_real_news(
    const char* title,
    const char* content,
    const char* summary,
    const char* url
);

// Free a string allocated by any gemma_backend_* function that returns const char*.
GEMMA_BACKEND_EXPORT void gemma_backend_free_string(const char* str);

// Get backend version string.
GEMMA_BACKEND_EXPORT const char* gemma_backend_version();

// Get last error message (if any).
GEMMA_BACKEND_EXPORT const char* gemma_backend_last_error();

#ifdef __cplusplus
}
#endif

#endif // NEWSBRAIN_GEMMA_BACKEND_H
