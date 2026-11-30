#include "gemma_backend.h"

#include <llama.h>

#include <algorithm>
#include <cstring>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

namespace {

// ---- Singleton model/context state ----
struct GemmaState {
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    std::string model_path;
    int32_t ctx_size = 4096;
    std::mutex mu;
    std::string last_error;
    bool loaded = false;
};

GemmaState& g_state() {
    static GemmaState s;
    return s;
}

void set_error(const std::string& msg) {
    g_state().last_error = msg;
}

static const llama_vocab* vocab_of(llama_context* ctx) {
    return llama_model_get_vocab(llama_get_model(ctx));
}

// ---- Token helpers ----
std::vector<llama_token> tokenize(llama_context* ctx, const std::string& text, bool add_bos) {
    std::vector<llama_token> tmp(text.size() + (add_bos ? 1 : 0));
    int n = llama_tokenize(vocab_of(ctx), text.c_str(), (int)text.size(), tmp.data(), (int)tmp.size(), add_bos, false);
    if (n < 0) {
        tmp.resize((size_t)(-n));
        n = llama_tokenize(vocab_of(ctx), text.c_str(), (int)text.size(), tmp.data(), (int)tmp.size(), add_bos, false);
        if (n < 0) return {};
    }
    return std::vector<llama_token>(tmp.begin(), tmp.begin() + n);
}

std::string token_to_text(llama_context* ctx, llama_token t) {
    char buf[64];
    int n = llama_token_to_piece(vocab_of(ctx), t, buf, sizeof(buf), 0, false);
    if (n > 0) return std::string(buf, (size_t)n);
    if (n < 0) {
        std::vector<char> big((size_t)(-n) + 1);
        n = llama_token_to_piece(vocab_of(ctx), t, big.data(), (int)big.size(), 0, false);
        if (n > 0) return std::string(big.data(), (size_t)n);
    }
    return "";
}

// ---- Prompt builders ----
std::string classify_prompt(const std::string& title, const std::string& content, const std::string& summary) {
    std::ostringstream oss;
    oss << "You are a news classification AI. Classify the article into exactly one category.\n";
    oss << "Valid categories: POLITICS, ECONOMY, SPORT, TECH, HEALTH, SCIENCE, CULTURE, ENTERTAINMENT, WORLD, GENERAL.\n";
    oss << "Respond ONLY with valid JSON, no markdown, no extra text:\n";
    oss << "{\"category\": \"<CATEGORY>\", \"confidence\": <0.0-1.0>, \"reasoning\": \"<short reason>\"}\n\n";
    oss << "Title: " << title << "\n";
    oss << "Content: " << content.substr(0, 1200) << "\n";
    oss << "Summary: " << summary << "\n";
    oss << "JSON:";
    return oss.str();
}

std::string sentiment_prompt(const std::string& text) {
    std::ostringstream oss;
    oss << "You are a sentiment analysis AI. Analyze the sentiment of the following text.\n";
    oss << "Respond ONLY with valid JSON, no markdown, no extra text:\n";
    oss << "{\"sentiment\": <float between -1.0 and 1.0>, \"label\": \"positive|negative|neutral\", \"confidence\": <0.0-1.0>}\n\n";
    oss << "Text: " << text.substr(0, 1500) << "\n";
    oss << "JSON:";
    return oss.str();
}

std::string summarize_prompt(const std::string& text, int32_t max_length) {
    std::ostringstream oss;
    oss << "You are a news summarization AI. Summarize the following article.\n";
    oss << "Keep the summary under " << max_length << " characters.\n";
    oss << "Respond ONLY with valid JSON, no markdown, no extra text:\n";
    oss << "{\"summary\": \"<summary text>\", \"key_points\": [\"<point 1>\", \"<point 2>\"]}\n\n";
    oss << "Article: " << text.substr(0, 2000) << "\n";
    oss << "JSON:";
    return oss.str();
}

std::string is_real_news_prompt(const std::string& title, const std::string& content, const std::string& summary, const std::string& url) {
    std::ostringstream oss;
    oss << "You are a press-editor AI. Determine if this is a real news article (not a section page, nav link, boilerplate, ad, or digest).\n";
    oss << "Respond ONLY with valid JSON, no markdown, no extra text:\n";
    oss << "{\"is_real_news\": true|false, \"confidence\": <0.0-1.0>, \"reason\": \"<short reason>\"}\n\n";
    oss << "Title: " << title << "\n";
    oss << "URL: " << url << "\n";
    oss << "Content: " << content.substr(0, 1000) << "\n";
    oss << "Summary: " << summary << "\n";
    oss << "JSON:";
    return oss.str();
}

// ---- Generation helper ----
std::string generate(llama_context* ctx, const std::string& prompt, int32_t max_tokens, float temperature) {
    auto tokens = tokenize(ctx, prompt, true);
    if (tokens.empty()) return "";

    // Prime the context with the prompt
    {
        llama_batch batch = llama_batch_get_one(tokens.data(), (int32_t)tokens.size());
        for (int32_t i = 0; i < (int32_t)tokens.size(); ++i) {
            batch.logits[i] = (i == tokens.size() - 1) ? 1 : 0;
        }
        if (llama_decode(ctx, batch) != 0) {
            return "";
        }
        llama_batch_free(batch);
    }

    std::string generated;
    llama_token last_token = tokens.back();
    int32_t pos = (int32_t)tokens.size();

    const llama_vocab* vocab = vocab_of(ctx);
    llama_token tok_eos = llama_token_eos(vocab);
    llama_token tok_nl = llama_token_nl(vocab);

    for (int32_t i = 0; i < max_tokens; ++i) {
        auto logits = llama_get_logits(ctx);
        int n_vocab = (int)llama_vocab_n_tokens(vocab);

        float best_logit = -1e9f;
        llama_token best_token = 0;
        for (int v = 0; v < n_vocab; ++v) {
            float l = logits[v] / (temperature > 0.0f ? temperature : 1.0f);
            if (l > best_logit) {
                best_logit = l;
                best_token = (llama_token)v;
            }
        }

        if (best_token == tok_eos) break;

        generated += token_to_text(ctx, best_token);

        // Feed the sampled token back
        {
            llama_batch batch = llama_batch_get_one(&best_token, 1);
            batch.pos[0] = pos;
            batch.logits[0] = 1;
            if (llama_decode(ctx, batch) != 0) break;
            llama_batch_free(batch);
        }
        ++pos;

        if (best_token == tok_nl) {
            if (generated.find("\n}") != std::string::npos) break;
        }
    }

    return generated;
}

} // namespace

// ============================================================================
// C API implementations
// ============================================================================

extern "C" {

int gemma_backend_load(
    const char* model_path,
    int32_t ctx_size,
    int32_t n_gpu_layers,
    int32_t n_threads
) {
    std::lock_guard<std::mutex> lock(g_state().mu);

    if (g_state().ctx) { llama_free(g_state().ctx); g_state().ctx = nullptr; }
    if (g_state().model) { llama_model_free(g_state().model); g_state().model = nullptr; }
    g_state().loaded = false;
    g_state().last_error.clear();

    if (!model_path || model_path[0] == '\0') {
        set_error("model_path is empty");
        return -1;
    }

    llama_backend_init();

    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = n_gpu_layers;

    g_state().model = llama_model_load_from_file(model_path, model_params);
    if (!g_state().model) {
        set_error(std::string("failed to load model: ") + model_path);
        return -2;
    }

    llama_context_params ctx_params = llama_context_default_params();
    ctx_params.n_ctx = ctx_size > 0 ? (uint32_t)ctx_size : 4096u;
    ctx_params.n_threads = n_threads > 0 ? n_threads : 4;
    ctx_params.n_threads_batch = n_threads > 0 ? n_threads : 4;

    g_state().ctx = llama_init_from_model(g_state().model, ctx_params);
    if (!g_state().ctx) {
        llama_model_free(g_state().model);
        g_state().model = nullptr;
        set_error("failed to initialize context");
        return -3;
    }

    g_state().ctx_size = (int32_t)ctx_params.n_ctx;
    g_state().model_path = model_path;
    g_state().loaded = true;
    return 0;
}

void gemma_backend_unload() {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (g_state().ctx) { llama_free(g_state().ctx); g_state().ctx = nullptr; }
    if (g_state().model) { llama_model_free(g_state().model); g_state().model = nullptr; }
    g_state().loaded = false;
    g_state().last_error.clear();
}

int gemma_backend_is_loaded() {
    std::lock_guard<std::mutex> lock(g_state().mu);
    return g_state().loaded ? 1 : 0;
}

const char* gemma_backend_classify(
    const char* title,
    const char* content,
    const char* summary
) {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (!g_state().loaded || !g_state().ctx) {
        set_error("model not loaded");
        return nullptr;
    }
    if (!title) title = "";
    if (!content) content = "";
    if (!summary) summary = "";

    std::string prompt = classify_prompt(title, content, summary);
    std::string out = generate(g_state().ctx, prompt, 200, 0.3f);

    std::string result;
    size_t brace = out.find('{');
    if (brace != std::string::npos) {
        size_t end = out.find('}', brace);
        if (end != std::string::npos) {
            result = out.substr(brace, end - brace + 1);
        } else {
            result = out;
        }
    } else {
        result = "{\"category\":\"GENERAL\",\"confidence\":0.5,\"reasoning\":\"model output not parseable\"}";
    }

    char* cstr = new (std::nothrow) char[result.size() + 1];
    if (!cstr) return nullptr;
    std::memcpy(cstr, result.c_str(), result.size() + 1);
    return cstr;
}

double gemma_backend_sentiment(const char* text) {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (!g_state().loaded || !g_state().ctx) {
        set_error("model not loaded");
        return 0.0;
    }
    if (!text) text = "";

    std::string prompt = sentiment_prompt(text);
    std::string out = generate(g_state().ctx, prompt, 150, 0.3f);

    double sentiment = 0.0;
    size_t key = out.find("\"sentiment\"");
    if (key != std::string::npos) {
        size_t colon = out.find(':', key);
        if (colon != std::string::npos) {
            size_t start = colon + 1;
            while (start < out.size() && (out[start] == ' ' || out[start] == '\t' || out[start] == '\n')) ++start;
            size_t end = start;
            while (end < out.size() && (out[end] == '-' || out[end] == '+' || (out[end] >= '0' && out[end] <= '9') || out[end] == '.')) ++end;
            std::string num_str = out.substr(start, end - start);
            try { sentiment = std::stod(num_str); } catch (...) {}
            if (sentiment > 1.0) sentiment = 1.0;
            if (sentiment < -1.0) sentiment = -1.0;
        }
    }
    return sentiment;
}

const char* gemma_backend_summarize(
    const char* text,
    int32_t max_length
) {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (!g_state().loaded || !g_state().ctx) {
        set_error("model not loaded");
        return nullptr;
    }
    if (!text) text = "";
    if (max_length <= 0) max_length = 400;

    std::string prompt = summarize_prompt(text, max_length);
    std::string out = generate(g_state().ctx, prompt, 300, 0.5f);

    std::string result;
    size_t brace = out.find('{');
    if (brace != std::string::npos) {
        size_t end = out.find('}', brace);
        if (end != std::string::npos) result = out.substr(brace, end - brace + 1);
        else result = out;
    } else {
        result = "{\"summary\":\"" + out + "\",\"key_points\":[]}";
    }

    char* cstr = new (std::nothrow) char[result.size() + 1];
    if (!cstr) return nullptr;
    std::memcpy(cstr, result.c_str(), result.size() + 1);
    return cstr;
}

int gemma_backend_is_real_news(
    const char* title,
    const char* content,
    const char* summary,
    const char* url
) {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (!g_state().loaded || !g_state().ctx) {
        set_error("model not loaded");
        return 0;
    }
    if (!title) title = "";
    if (!content) content = "";
    if (!summary) summary = "";
    if (!url) url = "";

    std::string prompt = is_real_news_prompt(title, content, summary, url);
    std::string out = generate(g_state().ctx, prompt, 150, 0.3f);

    return (out.find("\"is_real_news\": true") != std::string::npos) ? 1 : 0;
}

void gemma_backend_free_string(const char* str) {
    delete[] static_cast<const char*>(str);
}

const char* gemma_backend_version() {
    return "Gemma Backend v1.0.0 (llama.cpp)";
}

const char* gemma_backend_last_error() {
    std::lock_guard<std::mutex> lock(g_state().mu);
    if (g_state().last_error.empty()) return "";
    static thread_local std::string err;
    err = g_state().last_error;
    return err.c_str();
}

} // extern "C"
