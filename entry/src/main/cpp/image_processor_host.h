#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#if defined(KOMA_ENABLE_WAMR)
#include <array>
#include <memory>
#include <mutex>
#endif

namespace koma {
class ImageProcessorModuleCache;

struct ImageProcessorResult {
    bool changed = false;
    uint32_t width = 0;
    uint32_t height = 0;
    std::vector<uint8_t> pixels;
    std::string error;
    bool moduleReused = false;
    int64_t modulePrepareUs = 0;
    int64_t instantiateUs = 0;
    int64_t invokeUs = 0;
    int64_t admissionUs = 0;
    int64_t nativeCpuUs = -1;
};

#if defined(KOMA_ENABLE_WAMR)
class ImageProcessorModule;
class WasmRuntimeMemory;

class ImageProcessorModuleCache {
public:
    ImageProcessorModuleCache(const WasmRuntimeMemory &memory, size_t reserveBytes)
        : memory_(memory), reserveBytes_(reserveBytes) {}
    std::shared_ptr<const ImageProcessorModule> Acquire(std::vector<uint8_t> wasm, bool sourceOwned, bool &reused);
    void DiscardUnderPressure();
    void Clear();

private:
    bool HasSpace() const;

    // Keep both official processors warm when a page runs them in succession.
    static constexpr size_t kMaxCachedModules = 2;
    const WasmRuntimeMemory &memory_;
    const size_t reserveBytes_;
    std::mutex mutex_;
    std::array<std::shared_ptr<const ImageProcessorModule>, kMaxCachedModules> recent_{};
};
#endif

// The worker supplies tightly packed RGBA8888. Algorithms and their parameters
// belong to downloaded plugins; this interface contains no named-site behavior.
bool RegisterImageProcessorImports();
std::string InspectImageProcessor(const std::vector<uint8_t> &wasm, bool sourceOwned = false);
std::string RunImageProcessorInspection(const std::vector<uint8_t> &wasm, bool sourceOwned = false);
ImageProcessorResult ExecuteImageProcessor(std::vector<uint8_t> wasm,
    const uint8_t *rgba, size_t byteCount, uint32_t width, uint32_t height,
    const std::string &configuration, bool sourceOwned = false, ImageProcessorModuleCache *cache = nullptr);
ImageProcessorResult RunImageProcessor(std::vector<uint8_t> wasm,
    const uint8_t *rgba, size_t byteCount, uint32_t width, uint32_t height,
    const std::string &configuration, bool sourceOwned = false);
} // namespace koma
