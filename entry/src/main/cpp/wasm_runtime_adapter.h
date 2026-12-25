#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace koma {

inline constexpr uint32_t kSourceRuntimeMaxPayloadBytes = 1024u * 1024u;

std::string RunBundledWasmJsonCall(const std::string &requestJson);
std::string RunWasmJsonCallFromBytes(const std::string &requestJson, std::vector<uint8_t> wasmBytes,
    const std::string &httpContextJson = "", const std::string &sourceId = "", bool localCover = false,
    uint32_t maxSameSource = 1);

} // namespace koma
