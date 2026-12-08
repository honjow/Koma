#pragma once

#include <atomic>
#include <cstddef>
#include <cstdlib>
#include <new>

#include "wasm_export.h"

namespace koma {

// Bound live WAMR allocations without creating and clearing a contiguous arena
// whenever the short idle window expires between two reader pages.
class WasmRuntimeMemory {
public:
    explicit WasmRuntimeMemory(size_t limit) : limit_(limit) {}

    void Configure(RuntimeInitArgs &args)
    {
        args.mem_alloc_type = Alloc_With_Allocator;
        args.mem_alloc_option.allocator.user_data = this;
        args.mem_alloc_option.allocator.malloc_func = reinterpret_cast<void *>(Allocate);
        args.mem_alloc_option.allocator.realloc_func = reinterpret_cast<void *>(Reallocate);
        args.mem_alloc_option.allocator.free_func = reinterpret_cast<void *>(Free);
    }

    size_t Available() const
    {
        return limit_ - allocated_.load(std::memory_order_relaxed);
    }

private:
    struct alignas(std::max_align_t) Block {
        size_t bytes;
    };

    size_t AllocationSize(unsigned int size) const
    {
        const size_t payload = size == 0 ? 1 : size;
        if (limit_ < sizeof(Block) || payload > limit_ - sizeof(Block)) return 0;
        return payload + sizeof(Block);
    }

    bool Reserve(size_t bytes)
    {
        size_t used = allocated_.load(std::memory_order_relaxed);
        while (bytes <= limit_ - used) {
            if (allocated_.compare_exchange_weak(used, used + bytes, std::memory_order_relaxed)) return true;
        }
        return false;
    }

    void Release(size_t bytes)
    {
        allocated_.fetch_sub(bytes, std::memory_order_relaxed);
    }

    static void *Allocate(void *data, unsigned int size)
    {
        auto &memory = *static_cast<WasmRuntimeMemory *>(data);
        const size_t bytes = memory.AllocationSize(size);
        if (bytes == 0 || !memory.Reserve(bytes)) return nullptr;
        void *allocation = std::malloc(bytes);
        if (allocation == nullptr) {
            memory.Release(bytes);
            return nullptr;
        }
        return new (allocation) Block{bytes} + 1;
    }

    static void *Reallocate(void *data, void *pointer, unsigned int size)
    {
        if (pointer == nullptr) return Allocate(data, size);
        auto &memory = *static_cast<WasmRuntimeMemory *>(data);
        auto *block = static_cast<Block *>(pointer) - 1;
        const size_t oldBytes = block->bytes;
        const size_t bytes = memory.AllocationSize(size);
        if (bytes == 0) return nullptr;
        const size_t growth = bytes > oldBytes ? bytes - oldBytes : 0;
        if (growth > 0 && !memory.Reserve(growth)) return nullptr;
        void *allocation = std::realloc(block, bytes);
        if (allocation == nullptr) {
            memory.Release(growth);
            return nullptr;
        }
        if (bytes < oldBytes) memory.Release(oldBytes - bytes);
        return new (allocation) Block{bytes} + 1;
    }

    static void Free(void *data, void *pointer)
    {
        if (pointer == nullptr) return;
        auto &memory = *static_cast<WasmRuntimeMemory *>(data);
        auto *block = static_cast<Block *>(pointer) - 1;
        const size_t bytes = block->bytes;
        std::free(block);
        memory.Release(bytes);
    }

    const size_t limit_;
    std::atomic<size_t> allocated_{0};
};

} // namespace koma
