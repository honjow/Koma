#include "image_processor_host.h"

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <iterator>
#include <mutex>
#include <stdexcept>
#include <thread>
#include <type_traits>

#if defined(KOMA_ENABLE_WAMR)
#include "wasm_export.h"

namespace koma {
namespace {
constexpr size_t kMaxImageBytes = 256u * 1024u * 1024u;
constexpr size_t kMaxEncodedBytes = 128u * 1024u * 1024u;
constexpr size_t kMaxConfigurationBytes = 4u * 1024u * 1024u;
constexpr size_t kMaxModuleBytes = 2u * 1024u * 1024u;
constexpr uint32_t kMaxMemoryPages = 128;
constexpr auto kExecutionTime = std::chrono::seconds(5);

struct ImageCall {
    const uint8_t *input;
    size_t inputSize;
    uint32_t width, height;
    const std::string &configuration;
    ImageProcessorResult output;
    uint32_t nextOutputRow = 0;
    size_t nextOutputByte = 0;
    std::chrono::steady_clock::time_point deadline = std::chrono::steady_clock::now() + kExecutionTime;
};

// The import table is global to WAMR. A normal source invocation must never
// interpret its own user data as an ImageCall or see another worker's pixels.
thread_local wasm_exec_env_t processorEnvironment = nullptr;
class ProcessorScope {
public:
    explicit ProcessorScope(wasm_exec_env_t env) { processorEnvironment = env; }
    ~ProcessorScope() { processorEnvironment = nullptr; }
};

ImageCall *Call(wasm_exec_env_t env)
{
    return env != nullptr && env == processorEnvironment ?
        static_cast<ImageCall *>(wasm_runtime_get_user_data(env)) : nullptr;
}

bool Region(uint32_t imageWidth, uint32_t imageHeight, int32_t x, int32_t y,
    int32_t width, int32_t height, uint32_t capacity, size_t &bytes)
{
    if (x < 0 || y < 0 || width <= 0 || height <= 0 ||
        static_cast<uint64_t>(x) + width > imageWidth ||
        static_cast<uint64_t>(y) + height > imageHeight) return false;
    bytes = static_cast<size_t>(width) * static_cast<size_t>(height) * 4;
    return bytes <= capacity;
}

int32_t Width(wasm_exec_env_t env) { const auto *call = Call(env); return call ? call->width : 0; }
int32_t Height(wasm_exec_env_t env) { const auto *call = Call(env); return call ? call->height : 0; }
int32_t Cancelled(wasm_exec_env_t env)
{
    const auto *call = Call(env);
    return !call || std::chrono::steady_clock::now() >= call->deadline ? 1 : 0;
}
int32_t ConfigurationLength(wasm_exec_env_t env)
{
    const auto *call = Call(env);
    return call ? static_cast<int32_t>(call->configuration.size()) : -1;
}
int32_t ReadConfiguration(wasm_exec_env_t env, uint8_t *destination, uint32_t capacity)
{
    const auto *call = Call(env);
    if (!call || !destination || capacity < call->configuration.size()) return -1;
    std::memcpy(destination, call->configuration.data(), call->configuration.size());
    return static_cast<int32_t>(call->configuration.size());
}
int32_t ReadRegion(wasm_exec_env_t env, int32_t x, int32_t y, int32_t width,
    int32_t height, uint8_t *destination, uint32_t capacity)
{
    const auto *call = Call(env);
    size_t bytes = 0;
    if (Cancelled(env) || !destination || !Region(call->width, call->height, x, y, width, height, capacity, bytes)) return -1;
    for (int32_t row = 0; row < height; ++row) {
        std::memcpy(destination + static_cast<size_t>(row) * width * 4,
            call->input + (static_cast<size_t>(y + row) * call->width + x) * 4,
            static_cast<size_t>(width) * 4);
    }
    return static_cast<int32_t>(bytes);
}
int32_t CreateOutput(wasm_exec_env_t env, int32_t width, int32_t height)
{
    auto *call = Call(env);
    if (Cancelled(env) || call->width == 0 || width <= 0 || height <= 0 || call->output.width != 0 ||
        static_cast<uint64_t>(width) * height * 4 > kMaxImageBytes) return -1;
    try { call->output.pixels.resize(static_cast<size_t>(width) * height * 4); }
    catch (...) { return -1; }
    call->output.width = static_cast<uint32_t>(width);
    call->output.height = static_cast<uint32_t>(height);
    return 0;
}
int32_t WriteOutput(wasm_exec_env_t env, int32_t x, int32_t y, int32_t width,
    int32_t height, const uint8_t *source, uint32_t count)
{
    auto *call = Call(env);
    size_t bytes = 0;
    if (Cancelled(env) || !source || x != 0 || width != static_cast<int32_t>(call->output.width) ||
        y != static_cast<int32_t>(call->nextOutputRow) ||
        !Region(call->output.width, call->output.height, x, y, width, height, count, bytes) || bytes != count) return -1;
    std::memcpy(call->output.pixels.data() + static_cast<size_t>(y) * width * 4, source, bytes);
    call->nextOutputRow += static_cast<uint32_t>(height);
    return static_cast<int32_t>(bytes);
}

// Encoded bytes and RGBA share the same sandbox and deadline. Byte I/O is
// available only in the encoded stage of an explicitly declared source module.
int32_t ByteLength(wasm_exec_env_t env)
{
    const auto *call = Call(env);
    return call && call->width == 0 ? static_cast<int32_t>(call->inputSize) : -1;
}

int32_t ReadBytes(wasm_exec_env_t env, uint32_t offset, uint8_t *destination, uint32_t count)
{
    const auto *call = Call(env);
    if (Cancelled(env) || call->width != 0 || !destination || !count || offset > call->inputSize ||
        count > call->inputSize - offset) return -1;
    std::memcpy(destination, call->input + offset, count);
    return static_cast<int32_t>(count);
}

int32_t CreateByteOutput(wasm_exec_env_t env, uint32_t count)
{
    auto *call = Call(env);
    if (Cancelled(env) || call->width != 0 || !count || count > kMaxEncodedBytes || !call->output.pixels.empty()) return -1;
    try { call->output.pixels.resize(count); }
    catch (...) { return -1; }
    return 0;
}

int32_t WriteBytes(wasm_exec_env_t env, const uint8_t *source, uint32_t count)
{
    auto *call = Call(env);
    if (Cancelled(env) || call->width != 0 || !source || !count ||
        count > call->output.pixels.size() - call->nextOutputByte) return -1;
    std::memcpy(call->output.pixels.data() + call->nextOutputByte, source, count);
    call->nextOutputByte += count;
    return static_cast<int32_t>(count);
}

NativeSymbol imageSymbols[] = {
    {"width", reinterpret_cast<void *>(Width), "()i", nullptr},
    {"height", reinterpret_cast<void *>(Height), "()i", nullptr},
    {"config_len", reinterpret_cast<void *>(ConfigurationLength), "()i", nullptr},
    {"config_read", reinterpret_cast<void *>(ReadConfiguration), "(*~)i", nullptr},
    {"read_region", reinterpret_cast<void *>(ReadRegion), "(iiii*~)i", nullptr},
    {"output_create", reinterpret_cast<void *>(CreateOutput), "(ii)i", nullptr},
    {"output_write", reinterpret_cast<void *>(WriteOutput), "(iiii*~)i", nullptr},
    {"check_cancel", reinterpret_cast<void *>(Cancelled), "()i", nullptr},
    {"bytes_len", reinterpret_cast<void *>(ByteLength), "()i", nullptr},
    {"bytes_read", reinterpret_cast<void *>(ReadBytes), "(i*~)i", nullptr},
    {"bytes_output_create", reinterpret_cast<void *>(CreateByteOutput), "(i)i", nullptr},
    {"bytes_output_write", reinterpret_cast<void *>(WriteBytes), "(*~)i", nullptr},
};

// A start function runs before an execution environment can own its deadline.
// Processor ABI v1 therefore has explicit exports only, with no WASM start section.
void ValidateSections(const std::vector<uint8_t> &wasm)
{
    if (wasm.size() < 8 || wasm.size() > kMaxModuleBytes) throw std::runtime_error("invalid_module_size");
    size_t cursor = 8;
    while (cursor < wasm.size()) {
        const uint8_t id = wasm[cursor++];
        uint32_t count = 0, shift = 0;
        uint8_t value = 0;
        do {
            if (cursor == wasm.size() || shift > 28) throw std::runtime_error("invalid_module_section");
            value = wasm[cursor++];
            if (shift == 28 && (value & 0xF0)) throw std::runtime_error("invalid_module_section");
            count |= static_cast<uint32_t>(value & 0x7F) << shift;
            shift += 7;
        } while (value & 0x80);
        if (id == 8) throw std::runtime_error("processor_start_not_allowed");
        if (count > wasm.size() - cursor) throw std::runtime_error("invalid_module_section");
        cursor += count;
    }
}

class Instance {
public:
    wasm_module_inst_t instance = nullptr;
    wasm_exec_env_t environment = nullptr;
    ~Instance()
    {
        if (environment) wasm_runtime_destroy_exec_env(environment);
        if (instance) wasm_runtime_deinstantiate(instance);
    }
    uint32_t Invoke(const char *name)
    {
        auto function = wasm_runtime_lookup_function(instance, name);
        if (!function) throw std::runtime_error("processor_missing_export");
        uint32_t result[1] {0};
        if (!wasm_runtime_call_wasm(environment, function, 0, result))
            throw std::runtime_error(Cancelled(environment) ? "processor_timeout" : "processor_trap");
        return result[0];
    }
};

void ValidateModule(wasm_module_t module, bool sourceOwned)
{
    const int32_t importCount = wasm_runtime_get_import_count(module);
    if (importCount < 0) throw std::runtime_error("processor_import_invalid");
    for (int32_t i = 0; i < importCount; ++i) {
        wasm_import_t item {};
        wasm_runtime_get_import_type(module, i, &item);
        if (item.kind != WASM_IMPORT_EXPORT_KIND_FUNC || !item.module_name || !item.name ||
            std::strcmp(item.module_name, "koma_image") != 0 ||
            (!sourceOwned && std::strncmp(item.name, "bytes_", 6) == 0))
            throw std::runtime_error("processor_import_not_allowed");
    }
    bool hasMemory = false;
    bool hasAbi = false, hasProcess = false;
    for (int32_t i = 0; i < wasm_runtime_get_export_count(module); ++i) {
        wasm_export_t item {};
        wasm_runtime_get_export_type(module, i, &item);
        if (item.kind == WASM_IMPORT_EXPORT_KIND_FUNC && item.name &&
            (std::strcmp(item.name, "koma_image_processor_abi") == 0 || std::strcmp(item.name, "koma_image_process") == 0)) {
            if (wasm_func_type_get_param_count(item.u.func_type) != 0 ||
                wasm_func_type_get_result_count(item.u.func_type) != 1 ||
                wasm_func_type_get_result_valkind(item.u.func_type, 0) != WASM_I32)
                throw std::runtime_error("processor_export_signature");
            if (std::strcmp(item.name, "koma_image_processor_abi") == 0) hasAbi = true;
            else hasProcess = true;
        }
        if (item.kind != WASM_IMPORT_EXPORT_KIND_MEMORY) continue;
        if (hasMemory || !item.name || std::strcmp(item.name, "memory") != 0 ||
            wasm_memory_type_get_init_page_count(item.u.memory_type) > kMaxMemoryPages ||
            wasm_memory_type_get_max_page_count(item.u.memory_type) > kMaxMemoryPages)
            throw std::runtime_error("processor_memory_limit");
        hasMemory = true;
    }
    if (!hasMemory) throw std::runtime_error("processor_missing_memory");
    if (!hasAbi || !hasProcess) throw std::runtime_error("processor_missing_export");
}

class Deadline {
public:
    explicit Deadline(wasm_module_inst_t instance) : worker_([this, instance] {
        std::unique_lock<std::mutex> lock(mutex_);
        if (!condition_.wait_for(lock, kExecutionTime, [this] { return done_; })) wasm_runtime_terminate(instance);
    }) {}
    ~Deadline()
    {
        { std::lock_guard<std::mutex> lock(mutex_); done_ = true; }
        condition_.notify_one();
        worker_.join();
    }
private:
    std::mutex mutex_;
    std::condition_variable condition_;
    bool done_ = false;
    std::thread worker_;
};
} // namespace

class ImageProcessorModule {
public:
    ImageProcessorModule(std::vector<uint8_t> bytes, bool sourceOwned, bool cacheable)
        : original_(cacheable ? bytes : std::vector<uint8_t>{}), bytes_(std::move(bytes)), sourceOwned_(sourceOwned)
    {
        ValidateSections(bytes_);
        char error[256] {};
        module_.reset(wasm_runtime_load(bytes_.data(), bytes_.size(), error, sizeof(error)));
        if (!module_) throw std::runtime_error("processor_load_failed");
        ValidateModule(module_.get(), sourceOwned_);
    }

    wasm_module_t Get() const { return module_.get(); }

    bool Matches(const std::vector<uint8_t> &wasm, bool sourceOwned) const
    {
        return sourceOwned_ == sourceOwned && original_ == wasm;
    }

private:
    // WAMR can rewrite its backing bytes and references them until unload.
    // Compare cache identity against the original bytes and import policy.
    std::vector<uint8_t> original_;
    std::vector<uint8_t> bytes_;
    bool sourceOwned_;
    std::unique_ptr<std::remove_pointer_t<wasm_module_t>, decltype(&wasm_runtime_unload)>
        module_{nullptr, wasm_runtime_unload};
};

std::shared_ptr<const ImageProcessorModule> ImageProcessorModuleCache::Acquire(
    std::vector<uint8_t> wasm, bool sourceOwned, bool &reused)
{
    std::lock_guard<std::mutex> lock(mutex_);
    // Serialize lookup and load so overlapping first requests load the same
    // code once. Each request instantiates and executes outside this lock.
    const auto match = std::find_if(recent_.begin(), recent_.end(), [&](const auto &code) {
        return code && code->Matches(wasm, sourceOwned);
    });
    reused = match != recent_.end();
    if (reused) {
        std::rotate(recent_.begin(), match, std::next(match));
        return recent_.front();
    }
    const bool cacheable = HasSpace();
    if (!cacheable) recent_ = {};
    auto code = std::make_shared<ImageProcessorModule>(std::move(wasm), sourceOwned, cacheable);
    if (cacheable && HasSpace()) {
        std::move_backward(recent_.begin(), std::prev(recent_.end()), recent_.end());
        recent_.front() = code;
    }
    return code;
}

bool ImageProcessorModuleCache::HasSpace() const
{
    mem_alloc_info_t memory{};
    return wasm_runtime_get_mem_alloc_info(&memory) && memory.total_free_size >= reserveBytes_;
}

void ImageProcessorModuleCache::DiscardUnderPressure()
{
    std::lock_guard<std::mutex> lock(mutex_);
    if (recent_.front() && !HasSpace()) recent_ = {};
}

void ImageProcessorModuleCache::Clear()
{
    std::lock_guard<std::mutex> lock(mutex_);
    recent_ = {};
}

bool RegisterImageProcessorImports()
{
    return wasm_runtime_register_natives("koma_image", imageSymbols,
        static_cast<uint32_t>(sizeof(imageSymbols) / sizeof(imageSymbols[0])));
}

std::string InspectImageProcessor(const std::vector<uint8_t> &wasm, bool sourceOwned)
{
    try {
        ImageProcessorModule module(wasm, sourceOwned, false);
        return "";
    } catch (const std::exception &error) { return error.what(); }
}

ImageProcessorResult ExecuteImageProcessor(std::vector<uint8_t> wasm,
    const uint8_t *rgba, size_t byteCount, uint32_t width, uint32_t height,
    const std::string &configuration, bool sourceOwned, ImageProcessorModuleCache *cache)
{
    ImageProcessorResult result;
    try {
        const bool encoded = sourceOwned && width == 0 && height == 0;
        const bool validInput = encoded ? byteCount > 0 && byteCount <= kMaxEncodedBytes :
            width > 0 && height > 0 && byteCount <= kMaxImageBytes &&
            static_cast<uint64_t>(width) * height == byteCount / 4 && byteCount % 4 == 0;
        if (!rgba || !validInput || configuration.size() > kMaxConfigurationBytes)
            throw std::runtime_error("invalid_image_input");
        const auto prepareStart = std::chrono::steady_clock::now();
        auto code = cache ? cache->Acquire(std::move(wasm), sourceOwned, result.moduleReused)
            : std::make_shared<ImageProcessorModule>(std::move(wasm), sourceOwned, false);
        const auto instantiateStart = std::chrono::steady_clock::now();
        result.modulePrepareUs = std::chrono::duration_cast<std::chrono::microseconds>(
            instantiateStart - prepareStart).count();
        // The retained code owns no per-image state. A new instance and
        // execution context isolate globals, pixels and timeout termination.
        Instance module;
        char error[256] {};
        module.instance = wasm_runtime_instantiate(code->Get(), 64 * 1024, 256 * 1024, error, sizeof(error));
        if (!module.instance) throw std::runtime_error("processor_instantiate_failed");
        module.environment = wasm_runtime_create_exec_env(module.instance, 64 * 1024);
        if (!module.environment) throw std::runtime_error("processor_environment_failed");
        result.instantiateUs = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - instantiateStart).count();
        ImageCall call {rgba, byteCount, width, height, configuration, {}};
        wasm_runtime_set_user_data(module.environment, &call);
        ProcessorScope scope(module.environment);
        Deadline deadline(module.instance);
        if (module.Invoke("koma_image_processor_abi") != 1) throw std::runtime_error("processor_abi_not_supported");
        const auto invokeStart = std::chrono::steady_clock::now();
        const int32_t status = static_cast<int32_t>(module.Invoke("koma_image_process"));
        result.invokeUs = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - invokeStart).count();
        if (Cancelled(module.environment)) throw std::runtime_error("processor_timeout");
        if (status == 0) return result;
        const bool complete = encoded ? !call.output.pixels.empty() && call.nextOutputByte == call.output.pixels.size() :
            call.output.width != 0 && call.nextOutputRow == call.output.height;
        if (status != 1 || !complete)
            throw std::runtime_error("processor_incomplete_output");
        result.changed = true;
        result.width = call.output.width;
        result.height = call.output.height;
        result.pixels = std::move(call.output.pixels);
    } catch (const std::exception &error) {
        result.error = error.what();
    }
    return result;
}
} // namespace koma
#else
namespace koma {
bool RegisterImageProcessorImports() { return false; }
std::string InspectImageProcessor(const std::vector<uint8_t> &, bool) { return "wamr_not_built"; }
ImageProcessorResult ExecuteImageProcessor(std::vector<uint8_t>, const uint8_t *, size_t, uint32_t, uint32_t,
    const std::string &, bool, ImageProcessorModuleCache *) { ImageProcessorResult result; result.error = "wamr_not_built"; return result; }
}
#endif
