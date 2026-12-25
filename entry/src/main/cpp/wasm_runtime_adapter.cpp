#include "wasm_runtime_adapter.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <condition_variable>
#include <chrono>
#include <memory>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>
#include <time.h>
#include <unistd.h>

#include "html_host.h"
#include "http_host.h"
#include "image_processor_host.h"

#if defined(KOMA_SOURCE_RUNTIME_SMOKE_FIXTURE)
#include "source_runtime_fixture_wasm.h"
#endif

#if defined(KOMA_ENABLE_WAMR)
#include "wasm_runtime_memory.h"
#endif

#if __has_include(<hilog/log.h>)
#include <hilog/log.h>
#define KOMA_HAS_HILOG 1
#endif

namespace koma {
namespace {

constexpr uint32_t kKomaMagic = 0x4B4F4D41u;
// Independent calls share one runtime and allocator. Set its budget to
// the old 8 MiB single-call budget times the limit; it is not partitioned.
constexpr uint32_t kMaxConcurrentSourceCalls = 12;
// Background per-source concurrency remains capped at 10 in SourceRuntimeWorkerClient;
// foreground non-network calls (e.g. get_settings) may use up to kMaxConcurrentSourceCalls.
constexpr size_t kSourceModuleCacheCapacity = 8;
// Keep the source limit aligned with SourceRuntimeWorkerClient. Image workers
// have their own admission and module budgets.
constexpr uint32_t kMaxConcurrentImageCalls = 2;
constexpr uint32_t kMaxConcurrentLocalCoverCalls = 2;
constexpr uint32_t kRuntimeLaneBudgetBytes = 8u * 1024u * 1024u;
constexpr uint32_t kRuntimeHeapBytes =
    (kMaxConcurrentSourceCalls + kMaxConcurrentImageCalls + kMaxConcurrentLocalCoverCalls) * kRuntimeLaneBudgetBytes;
constexpr uint32_t kWasmStackBytes = 64u * 1024u;
constexpr uint32_t kWasmHeapBytes = 256u * 1024u;
constexpr uint32_t kMaxHostLogBytes = 1024u;
constexpr uint32_t kMaxFixtureWasmBytes = 1024u * 1024u;
constexpr const char *kTestCancelGuard = "\"testGuard\":\"cancel\"";
constexpr const char *kTestTimeoutGuard = "\"testGuard\":\"timeout\"";
constexpr const char *kManifestJson =
    "{\"schemaVersion\":1,\"id\":\"local.example.private\","
    "\"runtime\":\"wasm-v1\",\"entry\":\"source_runtime_fixture.wasm\","
    "\"host\":{\"abi\":\"koma-host-v0.1\",\"imports\":[\"log\",\"check_cancel\","
    "\"http_request\",\"html_parse\",\"html_select\",\"html_select_all\",\"html_attr\",\"html_text\",\"html_close\"],"
    "\"limits\":{\"maxMemoryPages\":2,\"maxPayloadBytes\":1048576,\"network\":false}},"
    "\"contentPolicy\":{\"publicIndex\":false,\"marketplace\":false}}";

std::string EscapeJsonString(const std::string &value)
{
    std::string escaped;
    escaped.reserve(value.size() + 16);

    for (char ch : value) {
        const auto byte = static_cast<unsigned char>(ch);
        switch (ch) {
            case '\\':
                escaped += "\\\\";
                break;
            case '"':
                escaped += "\\\"";
                break;
            case '\b':
                escaped += "\\b";
                break;
            case '\f':
                escaped += "\\f";
                break;
            case '\n':
                escaped += "\\n";
                break;
            case '\r':
                escaped += "\\r";
                break;
            case '\t':
                escaped += "\\t";
                break;
            default:
                if (byte < 0x20) {
                    constexpr char kHex[] = "0123456789abcdef";
                    escaped += "\\u00";
                    escaped += kHex[(byte >> 4) & 0x0F];
                    escaped += kHex[byte & 0x0F];
                } else {
                    escaped += ch;
                }
                break;
        }
    }

    return escaped;
}

std::string RuntimeReasonCode(const std::string &message)
{
    if (message.find("request JSON exceeds operation dispatch boundary") != std::string::npos) {
        return "request_too_large";
    }
    if (message.find("unexpected payload length") != std::string::npos) {
        return "result_too_large";
    }
    if (message.find("result payload is not plausible JSON envelope") != std::string::npos ||
        message.find("bad result magic") != std::string::npos ||
        message.find("unexpected result flags") != std::string::npos ||
        message.find("reserved result header field") != std::string::npos ||
        message.find("result header is outside wasm memory") != std::string::npos ||
        message.find("result payload is outside wasm memory") != std::string::npos) {
        return "malformed_result";
    }
    if (message.find("wasm_runtime_load failed") != std::string::npos) return "wasm_load_failed";
    if (message.find("wasm_runtime_instantiate failed") != std::string::npos) return "wasm_instantiate_failed";
    if (message.find("wasm_runtime_full_init failed") != std::string::npos ||
        message.find("wasm_runtime_init_thread_env failed") != std::string::npos ||
        message.find("wasm_runtime_create_exec_env failed") != std::string::npos) return "wasm_environment_failed";
    if (message.find("missing export:") != std::string::npos) return "missing_export";
    if (message.find("wasm call failed:") != std::string::npos) return "wasm_call_failed";
    if (message.find("koma_source_init returned") != std::string::npos) return "source_init_failed";
    if (message.find("unsupported operation:") != std::string::npos) return "unsupported_operation";
    return "runtime_error";
}

std::string ErrorJson(const std::string &code, const std::string &message, const std::string &reasonCode)
{
    return std::string("{\"ok\":false,\"runtime\":\"wamr-unavailable\",\"error\":{\"code\":\"") +
        EscapeJsonString(code) + "\",\"message\":\"" + EscapeJsonString(message) +
        "\"},\"reasonCode\":\"" + EscapeJsonString(reasonCode) + "\",\"warnings\":[]}";
}

std::string RuntimeErrorJson(const std::string &message)
{
    return ErrorJson("WAMR_RUNTIME_ERROR", "source runtime call rejected", RuntimeReasonCode(message));
}

bool HasTestOnlyGuard(const std::string &requestJson, const char *guard)
{
    return requestJson.find("\"komaTestOnly\":true") != std::string::npos &&
        requestJson.find(guard) != std::string::npos;
}

#if defined(KOMA_ENABLE_WAMR)

thread_local bool g_forceCancelForCurrentCall = false;

class ForcedCancelScope {
public:
    explicit ForcedCancelScope(bool enabled) : previous_(g_forceCancelForCurrentCall)
    {
        g_forceCancelForCurrentCall = enabled;
    }

    ~ForcedCancelScope()
    {
        g_forceCancelForCurrentCall = previous_;
    }

    ForcedCancelScope(const ForcedCancelScope &) = delete;
    ForcedCancelScope &operator=(const ForcedCancelScope &) = delete;

private:
    bool previous_;
};

void CheckExternalWasmBytes(const std::vector<uint8_t> &wasmBytes)
{
    if (wasmBytes.size() < 8) {
        throw std::runtime_error("fixture wasm bytes are too short");
    }
    if (wasmBytes.size() > kMaxFixtureWasmBytes) {
        throw std::runtime_error("fixture wasm bytes exceed test boundary limit");
    }
    if (wasmBytes[0] != 0x00 || wasmBytes[1] != 0x61 || wasmBytes[2] != 0x73 || wasmBytes[3] != 0x6d) {
        throw std::runtime_error("fixture wasm bytes are missing wasm magic");
    }
    if (wasmBytes[4] != 0x01 || wasmBytes[5] != 0x00 || wasmBytes[6] != 0x00 || wasmBytes[7] != 0x00) {
        throw std::runtime_error("fixture wasm bytes are not wasm version 1");
    }
}

using RuntimeClock = std::chrono::steady_clock;

long long ElapsedUs(RuntimeClock::time_point start)
{
    return std::chrono::duration_cast<std::chrono::microseconds>(RuntimeClock::now() - start).count();
}

long long ThreadCpuUs()
{
    timespec time {};
    if (clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) != 0) return -1;
    return static_cast<long long>(time.tv_sec) * 1000000 + time.tv_nsec / 1000;
}

struct SourceHostTiming {
    unsigned calls = 0;
    long long wallUs = 0;
    long long cpuUs = 0;
};

struct SourceCallTiming {
    const char *operationExport = "";
    long long loadUs = 0;
    long long instantiateUs = 0;
    long long initUs = 0;
    long long invokeUs = 0;
    long long invokeCpuUs = -1;
    long long payloadUs = 0;
    bool measuringHost = false;
    bool moduleReused = false;
    SourceHostTiming http;
    SourceHostTiming html;
};

thread_local SourceCallTiming *g_sourceCallTiming = nullptr;

class SourceTimingScope {
public:
    explicit SourceTimingScope(SourceCallTiming &timing) : previous_(g_sourceCallTiming)
    {
        g_sourceCallTiming = &timing;
    }
    ~SourceTimingScope() { g_sourceCallTiming = previous_; }
private:
    SourceCallTiming *previous_;
};

class SourceHostTimer {
public:
    explicit SourceHostTimer(SourceHostTiming SourceCallTiming::*category) :
        timing_(g_sourceCallTiming && g_sourceCallTiming->measuringHost ? &(g_sourceCallTiming->*category) : nullptr),
        start_(timing_ ? RuntimeClock::now() : RuntimeClock::time_point{}),
        cpuStart_(timing_ ? ThreadCpuUs() : -1) {}
    ~SourceHostTimer()
    {
        if (!timing_) return;
        ++timing_->calls;
        timing_->wallUs += ElapsedUs(start_);
        const auto cpuEnd = ThreadCpuUs();
        if (cpuStart_ < 0 || cpuEnd < 0) timing_->cpuUs = -1;
        else if (timing_->cpuUs >= 0) timing_->cpuUs += cpuEnd - cpuStart_;
    }
private:
    SourceHostTiming *timing_;
    RuntimeClock::time_point start_;
    long long cpuStart_;
};

struct CoverLog {
    int32_t level;
    uint32_t originalLength;
    std::string message;
};

struct LocalCoverProbe {
    bool needsOrdinaryCall = false;
    std::vector<CoverLog> logs;
};

// WASM start can reach imports before its exec-env has an HTTP context.
thread_local LocalCoverProbe *g_localCoverProbe = nullptr;

bool RequireOrdinarySourceCall(wasm_exec_env_t execEnv)
{
    if (!g_localCoverProbe) return false;
    g_localCoverProbe->needsOrdinaryCall = true;
    wasm_runtime_set_exception(wasm_runtime_get_module_inst(execEnv), "cover requires ordinary source call");
    return true;
}

void WriteHostLog(int32_t level, uint32_t messageLen, const std::string &sanitized)
{
#if defined(KOMA_HAS_HILOG)
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime",
        "HOST_LOG level=%{public}d len=%{public}u message=%{public}s",
        level, messageLen, sanitized.c_str());
#else
    std::fprintf(stderr, "KomaSourceRuntime HOST_LOG level=%d len=%u message=%s\n",
        level, messageLen, sanitized.c_str());
#endif
}

void HostLog(wasm_exec_env_t execEnv, int32_t level, char *message, uint32_t messageLen)
{
    (void)execEnv;
    constexpr size_t kMaxCoverProbeLogs = 8;
    if (g_localCoverProbe && g_localCoverProbe->logs.size() >= kMaxCoverProbeLogs) return;
    const uint32_t safeLen = messageLen > kMaxHostLogBytes ? kMaxHostLogBytes : messageLen;
    std::string sanitized;
    sanitized.reserve(safeLen);
    for (uint32_t i = 0; i < safeLen; i++) {
        const char ch = message[i];
        sanitized += (ch >= 0x20 && ch <= 0x7e) ? ch : '?';
    }

    if (g_localCoverProbe) {
        g_localCoverProbe->logs.push_back({level, messageLen, std::move(sanitized)});
    } else {
        WriteHostLog(level, messageLen, sanitized);
    }
}

int32_t HostCheckCancel(wasm_exec_env_t execEnv)
{
    (void)execEnv;
    const int32_t result = g_forceCancelForCurrentCall ? 1 : 0;
#if defined(KOMA_HAS_HILOG)
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime", "HOST_CHECK_CANCEL result=%{public}d", result);
#else
    std::fprintf(stderr, "KomaSourceRuntime HOST_CHECK_CANCEL result=%d\n", result);
#endif
    return result;
}

int32_t HostHttpRequest(wasm_exec_env_t execEnv, char *request, uint32_t requestLen, char *out, uint32_t outCap)
{
    if (RequireOrdinarySourceCall(execEnv)) return -1;
    SourceHostTimer timer(&SourceCallTiming::http);
    const auto *context = static_cast<const std::string *>(wasm_runtime_get_user_data(execEnv));
    return koma::http::HostRequest(request, requestLen, out, outCap, context ? *context : "");
}

int32_t HostHtmlParse(wasm_exec_env_t execEnv, char *html, uint32_t htmlLen)
{
    (void)execEnv;
    SourceHostTimer timer(&SourceCallTiming::html);
    return koma::html::Parse(html, htmlLen);
}

int32_t HostHtmlSelect(wasm_exec_env_t execEnv, int32_t descriptor, char *selector, uint32_t selectorLen)
{
    (void)execEnv;
    SourceHostTimer timer(&SourceCallTiming::html);
    return koma::html::Select(descriptor, selector, selectorLen);
}

int32_t HostHtmlSelectAll(wasm_exec_env_t execEnv, int32_t descriptor, char *selector, uint32_t selectorLen, char *out, uint32_t outCap)
{
    (void)execEnv;
    SourceHostTimer timer(&SourceCallTiming::html);
    return koma::html::SelectAll(descriptor, selector, selectorLen, out, outCap);
}

int32_t HostHtmlAttr(wasm_exec_env_t execEnv,
    int32_t descriptor,
    char *attr,
    uint32_t attrLen,
    char *out,
    uint32_t outCap)
{
    (void)execEnv;
    return koma::html::Attr(descriptor, attr, attrLen, out, outCap);
}

int32_t HostHtmlText(wasm_exec_env_t execEnv, int32_t descriptor, char *out, uint32_t outCap)
{
    (void)execEnv;
    return koma::html::Text(descriptor, out, outCap);
}

int32_t HostHtmlClose(wasm_exec_env_t execEnv, int32_t descriptor)
{
    (void)execEnv;
    return koma::html::Close(descriptor);
}

int32_t HostUnixTimeMs(wasm_exec_env_t execEnv, char *out, uint32_t outCap)
{
    if (RequireOrdinarySourceCall(execEnv)) return -1;
    auto moduleInst = wasm_runtime_get_module_inst(execEnv);
    if (out == nullptr || outCap != 8 ||
        !wasm_runtime_validate_native_addr(moduleInst, out, 8)) return -1;
    timespec ts {};
    if (clock_gettime(CLOCK_REALTIME, &ts) != 0 || ts.tv_sec < 0 ||
        ts.tv_nsec < 0 || ts.tv_nsec >= 1000000000 ||
        static_cast<uint64_t>(ts.tv_sec) > (UINT64_MAX - 999u) / 1000u) return -2;
    const uint64_t ms = static_cast<uint64_t>(ts.tv_sec) * 1000u +
        static_cast<uint64_t>(ts.tv_nsec) / 1000000u;
    if (ms == 0) return -2;
    for (uint32_t i = 0; i < 8; ++i) out[i] = static_cast<char>(ms >> (8u * i));
    return 8;
}

int32_t HostRandomBytes(wasm_exec_env_t execEnv, char *out, uint32_t outCap)
{
    if (RequireOrdinarySourceCall(execEnv)) return -1;
    auto moduleInst = wasm_runtime_get_module_inst(execEnv);
    if (out == nullptr || outCap == 0 || outCap > 256 ||
        !wasm_runtime_validate_native_addr(moduleInst, out, outCap)) return -1;
    // POSIX interface declared by the current installed Harmony native SDK.
    // OS entropy failure is explicit; never fallback to a seed, clock or rand().
    uint8_t local[256] {};
    if (getentropy(local, outCap) != 0) return -2;
    std::memcpy(out, local, outCap);
    return static_cast<int32_t>(outCap);
}


NativeSymbol g_komaHostSymbols[] = {
    {"unix_time_ms", reinterpret_cast<void *>(HostUnixTimeMs), "(*~)i", nullptr},
    {"random_bytes", reinterpret_cast<void *>(HostRandomBytes), "(*~)i", nullptr},
    {"log", reinterpret_cast<void *>(HostLog), "(i*~)", nullptr},
    {"check_cancel", reinterpret_cast<void *>(HostCheckCancel), "()i", nullptr},
    {"http_request", reinterpret_cast<void *>(HostHttpRequest), "(*~*~)i", nullptr},
    {"html_parse", reinterpret_cast<void *>(HostHtmlParse), "(*~)i", nullptr},
    {"html_select", reinterpret_cast<void *>(HostHtmlSelect), "(i*~)i", nullptr},
    {"html_select_all", reinterpret_cast<void *>(HostHtmlSelectAll), "(i*~*~)i", nullptr},
    {"html_attr", reinterpret_cast<void *>(HostHtmlAttr), "(i*~*~)i", nullptr},
    {"html_text", reinterpret_cast<void *>(HostHtmlText), "(i*~)i", nullptr},
    {"html_close", reinterpret_cast<void *>(HostHtmlClose), "(i)i", nullptr},
};

uint32_t ReadLeU32(const uint8_t *p)
{
    return static_cast<uint32_t>(p[0]) |
        (static_cast<uint32_t>(p[1]) << 8u) |
        (static_cast<uint32_t>(p[2]) << 16u) |
        (static_cast<uint32_t>(p[3]) << 24u);
}

void RequireCall(wasm_exec_env_t execEnv,
    wasm_module_inst_t moduleInst,
    wasm_function_inst_t fn,
    uint32_t argc,
    uint32_t argv[],
    const char *name)
{
    if (!wasm_runtime_call_wasm(execEnv, fn, argc, argv)) {
        const char *exception = wasm_runtime_get_exception(moduleInst);
        throw std::runtime_error(std::string("wasm call failed: ") + name + ": " +
            (exception ? exception : "unknown exception"));
    }
}

bool JsonEnvelopeIsPlausible(const std::string &payload)
{
    if (payload.empty() || payload.front() != '{' || payload.back() != '}') {
        return false;
    }

    int depth = 0;
    bool inString = false;
    bool escaped = false;
    for (char ch : payload) {
        if (inString) {
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                inString = false;
            }
            continue;
        }

        if (ch == '"') {
            inString = true;
        } else if (ch == '{' || ch == '[') {
            depth++;
        } else if (ch == '}' || ch == ']') {
            depth--;
            if (depth < 0) {
                return false;
            }
        }
    }

    return depth == 0 && !inString && payload.find("\"ok\":") != std::string::npos;
}

std::string ExtractOperation(const std::string &requestJson)
{
    if (requestJson.size() > kSourceRuntimeMaxPayloadBytes) {
        throw std::runtime_error("request JSON exceeds operation dispatch boundary");
    }

    const std::string key = "\"operation\"";
    size_t pos = requestJson.find(key);
    if (pos == std::string::npos) {
        throw std::runtime_error("missing operation");
    }
    pos += key.size();
    while (pos < requestJson.size() && (requestJson[pos] == ' ' || requestJson[pos] == '\n' ||
        requestJson[pos] == '\r' || requestJson[pos] == '\t')) {
        pos++;
    }
    if (pos >= requestJson.size() || requestJson[pos] != ':') {
        throw std::runtime_error("invalid operation field");
    }
    pos++;
    while (pos < requestJson.size() && (requestJson[pos] == ' ' || requestJson[pos] == '\n' ||
        requestJson[pos] == '\r' || requestJson[pos] == '\t')) {
        pos++;
    }
    if (pos >= requestJson.size() || requestJson[pos] != '"') {
        throw std::runtime_error("operation must be a string");
    }
    pos++;

    std::string operation;
    while (pos < requestJson.size()) {
        const char ch = requestJson[pos++];
        if (ch == '\\') {
            throw std::runtime_error("escaped operation values are not supported");
        }
        if (ch == '"') {
            if (operation == "source_info" || operation == "search" ||
                operation == "get_manga" || operation == "get_chapters" ||
                operation == "get_pages" || operation == "get_comments" || operation == "get_listings" ||
                operation == "get_manga_list" || operation == "get_home" ||
                operation == "get_filters" || operation == "get_settings" ||
                operation == "get_authentication" || operation == "refresh_authentication" ||
                operation == "authenticate" || operation == "logout" ||
                operation == "get_image_request" ||
                operation == "test_oversized_result" ||
                operation == "test_malformed_result") {
                return operation;
            }
            throw std::runtime_error("unsupported operation: " + operation);
        }
        if (operation.size() >= 32) {
            throw std::runtime_error("operation value is too long");
        }
        operation += ch;
    }

    throw std::runtime_error("unterminated operation string");
}

const char *ExportForOperation(const std::string &operation)
{
    if (operation == "source_info") {
        return "koma_source_info";
    }
    if (operation == "search") {
        return "koma_source_search";
    }
    if (operation == "get_manga") {
        return "koma_source_get_manga";
    }
    if (operation == "get_chapters") {
        return "koma_source_get_chapters";
    }
    if (operation == "get_pages") {
        return "koma_source_get_pages";
    }
    if (operation == "get_comments") {
        return "koma_source_get_comments";
    }
    if (operation == "get_listings") {
        return "koma_source_get_listings";
    }
    if (operation == "get_manga_list") {
        return "koma_source_get_manga_list";
    }
    if (operation == "get_home") {
        return "koma_source_get_home";
    }
    if (operation == "get_filters") {
        return "koma_source_get_filters";
    }
    if (operation == "get_settings") {
        return "koma_source_get_settings";
    }
    if (operation == "get_authentication") {
        return "koma_source_get_authentication";
    }
    if (operation == "refresh_authentication") {
        return "koma_source_refresh_authentication";
    }
    if (operation == "authenticate") {
        return "koma_source_authenticate";
    }
    if (operation == "logout") {
        return "koma_source_logout";
    }
    if (operation == "get_image_request") {
        return "koma_source_get_image_request";
    }
    if (operation == "test_oversized_result") {
        return "koma_test_oversized_result";
    }
    if (operation == "test_malformed_result") {
        return "koma_test_malformed_result";
    }
    throw std::runtime_error("unsupported operation: " + operation);
}

class SourceModuleCode {
public:
    explicit SourceModuleCode(std::vector<uint8_t> wasmBytes, const std::string &sourceId = "",
        bool cacheable = true) :
        sourceId_(sourceId),
        original_(cacheable && !sourceId.empty() ? wasmBytes : std::vector<uint8_t>{}),
        bytes_(std::move(wasmBytes))
    {
        char errorBuf[256] = {};
        module_ = wasm_runtime_load(bytes_.data(), static_cast<uint32_t>(bytes_.size()), errorBuf, sizeof(errorBuf));
        if (!module_) {
            throw std::runtime_error(std::string("wasm_runtime_load failed: ") + errorBuf);
        }
    }

    ~SourceModuleCode() { wasm_runtime_unload(module_); }

    SourceModuleCode(const SourceModuleCode &) = delete;
    SourceModuleCode &operator=(const SourceModuleCode &) = delete;

    wasm_module_t Get() const { return module_; }
    const std::string &SourceId() const { return sourceId_; }

    bool Matches(const std::string &sourceId, const std::vector<uint8_t> &bytes) const
    {
        // WAMR may rewrite its backing buffer. Match the installed bytes
        // against the original, including replacements with the same ID.
        return !original_.empty() && sourceId_ == sourceId && original_ == bytes;
    }

private:
    std::string sourceId_;
    std::vector<uint8_t> original_;
    std::vector<uint8_t> bytes_;
    wasm_module_t module_ = nullptr;
};

class Runtime {
    WasmRuntimeMemory memory_{kRuntimeHeapBytes};

public:
    Runtime()
    {
        RuntimeInitArgs initArgs{};
        memory_.Configure(initArgs);
        initArgs.native_module_name = "koma_host";
        initArgs.native_symbols = g_komaHostSymbols;
        initArgs.n_native_symbols = static_cast<uint32_t>(sizeof(g_komaHostSymbols) / sizeof(g_komaHostSymbols[0]));

        if (!wasm_runtime_full_init(&initArgs)) {
            throw std::runtime_error("wasm_runtime_full_init failed");
        }
        if (!RegisterImageProcessorImports()) {
            wasm_runtime_destroy();
            throw std::runtime_error("image processor imports registration failed");
        }
        initialized_ = true;
    }

    ~Runtime()
    {
        sourceModules_ = {};
        imageProcessorModules.Clear();
        if (initialized_) {
            wasm_runtime_destroy();
        }
    }

    Runtime(const Runtime &) = delete;
    Runtime &operator=(const Runtime &) = delete;

    std::shared_ptr<const SourceModuleCode> AcquireSourceModule(
        const std::string &sourceId, std::vector<uint8_t> wasmBytes, bool &reused)
    {
        if (sourceId.empty()) {
            reused = false;
            return std::make_shared<SourceModuleCode>(std::move(wasmBytes), "", false);
        }
        std::lock_guard<std::mutex> lock(sourceModuleMu_);
        // Serialize lookup and load so concurrent same-source calls share one
        // parsed read-only wasm_module_t. Instances remain isolated per call.
        const auto match = std::find_if(sourceModules_.begin(), sourceModules_.end(),
            [&](const auto &code) { return code && code->Matches(sourceId, wasmBytes); });
        reused = match != sourceModules_.end();
        if (reused) {
            std::rotate(sourceModules_.begin(), match, std::next(match));
            return sourceModules_.front();
        }
        const bool cacheable = memory_.Available() >= kRuntimeLaneBudgetBytes;
        if (!cacheable) sourceModules_ = {};
        auto code = std::make_shared<SourceModuleCode>(std::move(wasmBytes), sourceId, cacheable);
        if (cacheable && memory_.Available() >= kRuntimeLaneBudgetBytes) {
            for (auto &slot : sourceModules_) {
                if (slot && slot->SourceId() == sourceId) slot.reset();
            }
            std::stable_partition(sourceModules_.begin(), sourceModules_.end(),
                [](const auto &slot) { return static_cast<bool>(slot); });
            std::move_backward(sourceModules_.begin(), std::prev(sourceModules_.end()), sourceModules_.end());
            sourceModules_.front() = code;
        }
        return code;
    }

    void DiscardIdleModuleUnderPressure()
    {
        imageProcessorModules.DiscardUnderPressure();
        std::lock_guard<std::mutex> lock(sourceModuleMu_);
        if (sourceModules_.front() && memory_.Available() < kRuntimeLaneBudgetBytes) {
            sourceModules_ = {};
        }
    }

    ImageProcessorModuleCache imageProcessorModules{memory_, kRuntimeLaneBudgetBytes};

private:
    bool initialized_ = false;
    std::mutex sourceModuleMu_;
    // Bounded LRU of immutable loaded modules shared across concurrent calls.
    // Active instances keep their module alive via shared_ptr even on eviction.
    std::array<std::shared_ptr<const SourceModuleCode>, kSourceModuleCacheCapacity> sourceModules_{};
};

// WAMR initialization and its allocator are process-global. Keep them alive
// across a burst of calls, with a shared memory budget and a bounded idle lifetime.
std::mutex g_runtimeLifetimeMu;
std::condition_variable g_runtimeSlotAvailable;
std::unique_ptr<Runtime> g_runtime;
uint32_t g_runtimeUsers = 0;
uint32_t g_imageRuntimeUsers = 0;
uint32_t g_localCoverRuntimeUsers = 0;
std::unordered_map<std::string, uint32_t> g_activeSourceCounts;
uint32_t g_activeSourceCalls = 0;
bool g_unidentifiedSourceActive = false;

class RuntimeIdleReaper {
public:
    static RuntimeIdleReaper &Get()
    {
        static RuntimeIdleReaper reaper;
        return reaper;
    }

    void KeepWarmLocked()
    {
        deadline_ = Clock::now() + std::chrono::seconds(2);
        changed_.notify_one();
    }

    void CancelLocked()
    {
        deadline_.reset();
        changed_.notify_one();
    }

private:
    using Clock = std::chrono::steady_clock;

    RuntimeIdleReaper() : worker_([this] { Reap(); }) {}

    ~RuntimeIdleReaper()
    {
        {
            std::lock_guard<std::mutex> lock(g_runtimeLifetimeMu);
            stopping_ = true;
        }
        changed_.notify_one();
        worker_.join();
    }

    void Reap()
    {
        std::unique_lock<std::mutex> lock(g_runtimeLifetimeMu);
        while (!stopping_) {
            if (!deadline_) {
                changed_.wait(lock, [this] { return stopping_ || deadline_.has_value(); });
                continue;
            }
            const auto deadline = *deadline_;
            if (!changed_.wait_until(lock, deadline, [this, deadline] {
                    return stopping_ || deadline_ != deadline;
                })) {
                if (g_runtimeUsers == 0) g_runtime.reset();
                deadline_.reset();
            }
        }
    }

    bool stopping_ = false;
    std::optional<Clock::time_point> deadline_;
    std::condition_variable changed_;
    std::thread worker_;
};

enum class RuntimeLane { Source, ImagePlugin, LocalCover };

class RuntimeLease {
public:
    explicit RuntimeLease(const std::string &sourceId = "", RuntimeLane lane = RuntimeLane::Source,
        uint32_t maxSameSource = 1) :
        sourceId_(sourceId), lane_(lane),
        maxSameSource_(std::clamp(maxSameSource, 1u, kMaxConcurrentSourceCalls))
    {
        std::unique_lock<std::mutex> lock(g_runtimeLifetimeMu);
        // Limit concurrent calls per source according to the caller's configured cap.
        // An unidentified call has no safe key, so it remains process-exclusive.
        g_runtimeSlotAvailable.wait(lock, [this] {
            if (lane_ == RuntimeLane::ImagePlugin) {
                return !g_unidentifiedSourceActive && g_imageRuntimeUsers < kMaxConcurrentImageCalls;
            }
            if (lane_ == RuntimeLane::LocalCover) {
                return !g_unidentifiedSourceActive && g_localCoverRuntimeUsers < kMaxConcurrentLocalCoverCalls;
            }
            if (sourceId_.empty()) return g_runtimeUsers == 0;
            const auto it = g_activeSourceCounts.find(sourceId_);
            const uint32_t activeForSource = it == g_activeSourceCounts.end() ? 0u : it->second;
            return !g_unidentifiedSourceActive && g_activeSourceCalls < kMaxConcurrentSourceCalls &&
                activeForSource < maxSameSource_;
        });
        try {
            if (lane_ == RuntimeLane::ImagePlugin) ++g_imageRuntimeUsers;
            else if (lane_ == RuntimeLane::LocalCover) ++g_localCoverRuntimeUsers;
            else if (sourceId_.empty()) g_unidentifiedSourceActive = true;
            else {
                ++g_activeSourceCounts[sourceId_];
                ++g_activeSourceCalls;
            }
            if (!g_runtime) {
                g_runtime = std::make_unique<Runtime>();
            } else if (g_runtimeUsers == 0) {
                RuntimeIdleReaper::Get().CancelLocked();
            }
            g_runtime->DiscardIdleModuleUnderPressure();
            ++g_runtimeUsers;
        } catch (...) {
            ReleaseSlot();
            lock.unlock();
            g_runtimeSlotAvailable.notify_all();
            throw;
        }
    }

    ~RuntimeLease()
    {
        {
            std::lock_guard<std::mutex> lock(g_runtimeLifetimeMu);
            ReleaseSlot();
            if (--g_runtimeUsers == 0) {
                try {
                    RuntimeIdleReaper::Get().KeepWarmLocked();
                } catch (...) {
                    g_runtime.reset();
                }
            }
        }
        // A same-source waiter may be ineligible while another source is free.
        g_runtimeSlotAvailable.notify_all();
    }

    RuntimeLease(const RuntimeLease &) = delete;
    RuntimeLease &operator=(const RuntimeLease &) = delete;

private:
    void ReleaseSlot()
    {
        if (lane_ == RuntimeLane::ImagePlugin) --g_imageRuntimeUsers;
        else if (lane_ == RuntimeLane::LocalCover) --g_localCoverRuntimeUsers;
        else if (sourceId_.empty()) g_unidentifiedSourceActive = false;
        else {
            const auto it = g_activeSourceCounts.find(sourceId_);
            if (it != g_activeSourceCounts.end()) {
                if (it->second <= 1u) g_activeSourceCounts.erase(it);
                else --it->second;
            }
            if (g_activeSourceCalls > 0u) --g_activeSourceCalls;
        }
    }

    std::string sourceId_;
    RuntimeLane lane_;
    uint32_t maxSameSource_;
};

class ThreadEnv {
public:
    ThreadEnv()
    {
        if (!wasm_runtime_init_thread_env()) {
            throw std::runtime_error("wasm_runtime_init_thread_env failed");
        }
        initialized_ = true;
    }

    ~ThreadEnv()
    {
        if (initialized_) {
            wasm_runtime_destroy_thread_env();
        }
    }

    ThreadEnv(const ThreadEnv &) = delete;
    ThreadEnv &operator=(const ThreadEnv &) = delete;

private:
    bool initialized_ = false;
};

class HtmlScope {
public:
    HtmlScope() { koma::html::Init(); }
    ~HtmlScope() { koma::html::Shutdown(); }

    HtmlScope(const HtmlScope &) = delete;
    HtmlScope &operator=(const HtmlScope &) = delete;
};

bool CanRestrictCoverImports(wasm_module_t module)
{
    // Keep unguarded imports (including WAMR's built-in clock) and any future
    // host imports on the ordinary lane until explicitly reviewed here.
    const char *allowed[] = {"log", "check_cancel", "http_request", "unix_time_ms", "random_bytes",
        "html_parse", "html_select", "html_select_all", "html_attr", "html_text", "html_close"};
    const int32_t count = wasm_runtime_get_import_count(module);
    for (int32_t i = 0; i < count; ++i) {
        wasm_import_t import {};
        wasm_runtime_get_import_type(module, i, &import);
        if (import.kind != WASM_IMPORT_EXPORT_KIND_FUNC || !import.module_name || !import.name ||
            std::strcmp(import.module_name, "koma_host") != 0) return false;
        bool allowedImport = false;
        for (const char *name : allowed) {
            if (std::strcmp(import.name, name) == 0) {
                allowedImport = true;
                break;
            }
        }
        if (!allowedImport) return false;
    }
    return count >= 0;
}

class LocalCoverScope {
public:
    LocalCoverScope() { g_localCoverProbe = &probe_; }
    ~LocalCoverScope() { g_localCoverProbe = nullptr; }
    bool HasDependency() const { return probe_.needsOrdinaryCall; }
    void WriteLogs() const
    {
        for (const auto &log : probe_.logs) WriteHostLog(log.level, log.originalLength, log.message);
    }
private:
    LocalCoverProbe probe_;
};

class Module {
public:
    explicit Module(std::vector<uint8_t> wasmBytes, const std::string &httpContextJson = "") :
        Module(std::make_shared<SourceModuleCode>(std::move(wasmBytes), "", false), httpContextJson) {}

    Module(std::shared_ptr<const SourceModuleCode> code, const std::string &httpContextJson) :
        httpContextJson_(httpContextJson), code_(std::move(code))
    {
        try {
            char errorBuf[256] = {0};
            if (g_localCoverProbe && !CanRestrictCoverImports(code_->Get())) {
                throw std::runtime_error("cover has unrestricted imports");
            }

            const auto instantiateStart = RuntimeClock::now();
            moduleInst_ = wasm_runtime_instantiate(code_->Get(), kWasmStackBytes, kWasmHeapBytes, errorBuf, sizeof(errorBuf));
            if (!moduleInst_) {
                throw std::runtime_error(std::string("wasm_runtime_instantiate failed: ") + errorBuf);
            }

            execEnv_ = wasm_runtime_create_exec_env(moduleInst_, kWasmStackBytes);
            if (!execEnv_) {
                throw std::runtime_error("wasm_runtime_create_exec_env failed");
            }
            wasm_runtime_set_user_data(execEnv_, &httpContextJson_);
            if (g_sourceCallTiming) g_sourceCallTiming->instantiateUs = ElapsedUs(instantiateStart);
        } catch (...) {
            Release();
            throw;
        }
    }

    ~Module() { Release(); }

    Module(const Module &) = delete;
    Module &operator=(const Module &) = delete;

private:
    void Release()
    {
        if (execEnv_) {
            wasm_runtime_destroy_exec_env(execEnv_);
            execEnv_ = nullptr;
        }
        if (moduleInst_) {
            wasm_runtime_deinstantiate(moduleInst_);
            moduleInst_ = nullptr;
        }
    }

public:
    std::string RunOperation(const std::string &requestJson)
    {
        const auto initStart = RuntimeClock::now();
        ValidateAdd();
        InitWithManifest();
        if (g_sourceCallTiming) g_sourceCallTiming->initUs = ElapsedUs(initStart);

        const std::string operation = ExtractOperation(requestJson);
        const char *exportName = ExportForOperation(operation);
        if (g_sourceCallTiming) g_sourceCallTiming->operationExport = exportName;
        const bool forceCancel = HasTestOnlyGuard(requestJson, kTestCancelGuard);
        if (operation == "source_info" ||
            operation == "test_oversized_result" ||
            operation == "test_malformed_result") {
            ForcedCancelScope cancelScope(forceCancel);
            wasm_function_inst_t operationFn = Lookup(exportName);
            uint32_t argv[1] = {0};
            InvokeOperation(operationFn, 0, argv, exportName);
            return ReadEnvelope(argv[0], exportName);
        }

        const uint32_t requestLen = static_cast<uint32_t>(requestJson.size());
        uint64_t requestPtr = wasm_runtime_module_dup_data(moduleInst_, requestJson.data(), requestLen);
        if (requestPtr == 0) {
            throw std::runtime_error("failed to copy request into wasm memory");
        }

        wasm_function_inst_t operationFn = Lookup(exportName);
        uint32_t argv[2] = {static_cast<uint32_t>(requestPtr), requestLen};
        try {
            ForcedCancelScope cancelScope(forceCancel);
            InvokeOperation(operationFn, 2, argv, exportName);
        } catch (...) {
            wasm_runtime_module_free(moduleInst_, requestPtr);
            throw;
        }
        wasm_runtime_module_free(moduleInst_, requestPtr);

        return ReadEnvelope(argv[0], exportName);
    }

private:
    void InvokeOperation(wasm_function_inst_t function, uint32_t argc, uint32_t argv[], const char *name)
    {
        if (!g_sourceCallTiming) {
            RequireCall(execEnv_, moduleInst_, function, argc, argv, name);
            return;
        }
        const auto start = RuntimeClock::now();
        const auto cpuStart = ThreadCpuUs();
        g_sourceCallTiming->measuringHost = true;
        RequireCall(execEnv_, moduleInst_, function, argc, argv, name);
        g_sourceCallTiming->measuringHost = false;
        g_sourceCallTiming->invokeUs = ElapsedUs(start);
        const auto cpuEnd = ThreadCpuUs();
        if (cpuStart >= 0 && cpuEnd >= 0) g_sourceCallTiming->invokeCpuUs = cpuEnd - cpuStart;
    }

    wasm_function_inst_t Lookup(const char *name)
    {
        wasm_function_inst_t fn = wasm_runtime_lookup_function(moduleInst_, name);
        if (!fn) {
            throw std::runtime_error(std::string("missing export: ") + name);
        }
        return fn;
    }

    void ValidateAdd()
    {
        wasm_function_inst_t add = wasm_runtime_lookup_function(moduleInst_, "add");
        if (!add) {
            return;  // real source modules may not export add; skip fixture validation
        }
        uint32_t argv[2] = {2, 3};
        RequireCall(execEnv_, moduleInst_, add, 2, argv, "add");
        if (argv[0] != 5) {
            throw std::runtime_error("add(2,3) returned " + std::to_string(argv[0]));
        }
    }

    void InitWithManifest()
    {
        const uint32_t manifestLen = static_cast<uint32_t>(std::strlen(kManifestJson));
        uint64_t manifestPtr = wasm_runtime_module_dup_data(moduleInst_, kManifestJson, manifestLen);
        if (manifestPtr == 0) {
            throw std::runtime_error("failed to copy manifest into wasm memory");
        }

        wasm_function_inst_t init = Lookup("koma_source_init");
        uint32_t argv[2] = {static_cast<uint32_t>(manifestPtr), manifestLen};
        try {
            RequireCall(execEnv_, moduleInst_, init, 2, argv, "koma_source_init");
        } catch (...) {
            wasm_runtime_module_free(moduleInst_, manifestPtr);
            throw;
        }
        wasm_runtime_module_free(moduleInst_, manifestPtr);

        if (static_cast<int32_t>(argv[0]) != 0) {
            throw std::runtime_error("koma_source_init returned " + std::to_string(argv[0]));
        }
    }

    std::string ReadEnvelope(uint32_t resultPtr, const char *exportName)
    {
        const auto start = RuntimeClock::now();
        if (resultPtr == 0) {
            throw std::runtime_error(std::string(exportName) + " returned null result pointer");
        }
        if (!wasm_runtime_validate_app_addr(moduleInst_, resultPtr, 16)) {
            throw std::runtime_error("result header is outside wasm memory");
        }

        const uint8_t *header = static_cast<const uint8_t *>(wasm_runtime_addr_app_to_native(moduleInst_, resultPtr));
        const uint32_t magic = ReadLeU32(header);
        const uint32_t flags = ReadLeU32(header + 4);
        const uint32_t len = ReadLeU32(header + 8);
        const uint32_t reserved = ReadLeU32(header + 12);

        if (magic != kKomaMagic) {
            throw std::runtime_error("bad result magic");
        }
        if ((flags & ~1u) != 0) {
            throw std::runtime_error("unexpected result flags " + std::to_string(flags));
        }
        if (reserved != 0) {
            throw std::runtime_error("reserved result header field is non-zero");
        }
        if (len == 0 || len > kSourceRuntimeMaxPayloadBytes) {
            throw std::runtime_error("unexpected payload length " + std::to_string(len));
        }
        if (!wasm_runtime_validate_app_addr(moduleInst_, resultPtr + 16u, len)) {
            throw std::runtime_error("result payload is outside wasm memory");
        }

        const char *payloadNative = static_cast<const char *>(wasm_runtime_addr_app_to_native(moduleInst_, resultPtr + 16u));
        std::string payload(payloadNative, payloadNative + len);
        if (!JsonEnvelopeIsPlausible(payload)) {
            throw std::runtime_error("result payload is not plausible JSON envelope");
        }

        wasm_function_inst_t freeFn = Lookup("koma_source_free");
        uint32_t freeArgv[1] = {resultPtr};
        RequireCall(execEnv_, moduleInst_, freeFn, 1, freeArgv, "koma_source_free");

        if (g_sourceCallTiming) g_sourceCallTiming->payloadUs = ElapsedUs(start);
        return payload;
    }

    wasm_module_inst_t moduleInst_ = nullptr;
    wasm_exec_env_t execEnv_ = nullptr;
    std::string httpContextJson_;
    std::shared_ptr<const SourceModuleCode> code_;
};

#endif

} // namespace

ImageProcessorResult RunImageProcessor(std::vector<uint8_t> wasm, const uint8_t *rgba,
    size_t byteCount, uint32_t width, uint32_t height, const std::string &configuration, bool sourceOwned)
{
#if defined(KOMA_ENABLE_WAMR)
    try {
        const auto cpuStart = ThreadCpuUs();
        const auto admissionStart = RuntimeClock::now();
        RuntimeLease runtime("", RuntimeLane::ImagePlugin);
        ThreadEnv environment;
        const auto admissionUs = ElapsedUs(admissionStart);
        auto result = ExecuteImageProcessor(std::move(wasm), rgba, byteCount, width, height, configuration, sourceOwned,
            &g_runtime->imageProcessorModules);
        result.admissionUs = admissionUs;
        const auto cpuEnd = ThreadCpuUs();
        if (cpuStart >= 0 && cpuEnd >= cpuStart) result.nativeCpuUs = cpuEnd - cpuStart;
        return result;
    } catch (const std::exception &error) {
        ImageProcessorResult result;
        result.error = error.what();
        return result;
    }
#else
    return ExecuteImageProcessor(std::move(wasm), rgba, byteCount, width, height, configuration, sourceOwned);
#endif
}

std::string RunImageProcessorInspection(const std::vector<uint8_t> &wasm, bool sourceOwned)
{
#if defined(KOMA_ENABLE_WAMR)
    try {
        RuntimeLease runtime("", RuntimeLane::ImagePlugin);
        ThreadEnv environment;
        return InspectImageProcessor(wasm, sourceOwned);
    } catch (const std::exception &error) { return error.what(); }
#else
    return "wamr_not_built";
#endif
}

std::string RunBundledWasmJsonCall(const std::string &requestJson)
{
#if defined(KOMA_SOURCE_RUNTIME_SMOKE_FIXTURE)
    try {
        RuntimeLease runtime;
        ThreadEnv threadEnv;
        HtmlScope htmlScope;
        Module module(std::vector<uint8_t>(kSourceRuntimeFixtureWasm,
            kSourceRuntimeFixtureWasm + kSourceRuntimeFixtureWasmLen));
        std::string response = module.RunOperation(requestJson);
#if defined(KOMA_HAS_HILOG)
        OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime", "[SourceRuntime] step=wasm_smoke_ok route=bundled");
#endif
        return response;
    } catch (const std::exception &err) {
        return RuntimeErrorJson(err.what());
    }
#elif !defined(KOMA_ENABLE_WAMR)
    (void)requestJson;
    return ErrorJson("WAMR_NOT_BUILT", "native module was built without WAMR_ROOT_DIR", "wamr_not_built");
#else
    (void)requestJson;
    return ErrorJson("SMOKE_FIXTURE_NOT_BUILT", "source runtime smoke fixture is only available in debug builds",
        "smoke_fixture_not_built");
#endif
}

std::string RunWasmJsonCallFromBytes(const std::string &requestJson, std::vector<uint8_t> wasmBytes,
    const std::string &httpContextJson, const std::string &sourceId, bool localCover, uint32_t maxSameSource)
{
#if defined(KOMA_ENABLE_WAMR)
    try {
        if (localCover) {
            if (sourceId.empty() || ExtractOperation(requestJson) != "get_image_request" ||
                HasTestOnlyGuard(requestJson, kTestTimeoutGuard)) return {};
            CheckExternalWasmBytes(wasmBytes);
            RuntimeLease runtime(sourceId, RuntimeLane::LocalCover);
            ThreadEnv threadEnv;
            HtmlScope htmlScope;
            LocalCoverScope restriction;
            bool reused = false;
            auto code = g_runtime->AcquireSourceModule(sourceId, std::move(wasmBytes), reused);
            Module module(std::move(code), httpContextJson);
            auto response = module.RunOperation(requestJson);
            if (restriction.HasDependency()) return {};
            restriction.WriteLogs();
#if defined(KOMA_HAS_HILOG)
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime",
                "[SourceRuntime] step=wasm_local_cover_complete source=%{public}s moduleReused=%{public}d",
                sourceId.c_str(), reused ? 1 : 0);
#endif
            return response;
        }
        if (HasTestOnlyGuard(requestJson, kTestTimeoutGuard)) {
            return ErrorJson("WAMR_RUNTIME_TIMEOUT", "source runtime call timed out", "timeout");
        }
        const auto start = RuntimeClock::now();
        const auto wasmSize = wasmBytes.size();
        CheckExternalWasmBytes(wasmBytes);
        std::string response;
        SourceCallTiming timing;
        long long admissionUs;
        {
            RuntimeLease runtime(sourceId, RuntimeLane::Source, maxSameSource);
            admissionUs = ElapsedUs(start);
            ThreadEnv threadEnv;
            HtmlScope htmlScope;
            SourceTimingScope scope(timing);
            // Concurrent calls share immutable parsed wasm_module_t objects
            // through the bounded LRU while keeping separate instances.
            const auto loadStart = RuntimeClock::now();
            auto code = g_runtime->AcquireSourceModule(sourceId, std::move(wasmBytes), timing.moduleReused);
            timing.loadUs = ElapsedUs(loadStart);
            Module module(std::move(code), httpContextJson);
            response = module.RunOperation(requestJson);
        }
#if defined(KOMA_HAS_HILOG)
        OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime",
            "[SourceRuntime] step=wasm_smoke_ok route=bytes wasmBytes=%{public}zu durationUs=%{public}lld"
            " export=%{public}s admissionUs=%{public}lld loadUs=%{public}lld instantiateUs=%{public}lld"
            " initUs=%{public}lld invokeUs=%{public}lld invokeCpuUs=%{public}lld"
            " httpCalls=%{public}u httpWallUs=%{public}lld httpCpuUs=%{public}lld"
            " htmlCalls=%{public}u htmlWallUs=%{public}lld htmlCpuUs=%{public}lld"
            " payloadUs=%{public}lld resultBytes=%{public}zu moduleReused=%{public}d",
            wasmSize, ElapsedUs(start), timing.operationExport, admissionUs, timing.loadUs, timing.instantiateUs,
            timing.initUs, timing.invokeUs, timing.invokeCpuUs, timing.http.calls, timing.http.wallUs, timing.http.cpuUs,
            timing.html.calls, timing.html.wallUs, timing.html.cpuUs, timing.payloadUs, response.size(),
            timing.moduleReused ? 1 : 0);
#endif
        return response;
    } catch (const std::exception &err) {
        if (localCover) return {};
#if defined(KOMA_HAS_HILOG)
        OH_LOG_Print(LOG_APP, LOG_ERROR, 0x0, "KomaSourceRuntime",
            "RunWasmJsonCallFromBytes exception: %{public}s", err.what());
#endif
        return RuntimeErrorJson(err.what());
    }
#else
    (void)requestJson;
    (void)wasmBytes;
    (void)httpContextJson;
    (void)sourceId;
    (void)maxSameSource;
    if (localCover) return {};
    return ErrorJson("WAMR_NOT_BUILT", "native module was built without WAMR_ROOT_DIR", "wamr_not_built");
#endif
}

} // namespace koma
