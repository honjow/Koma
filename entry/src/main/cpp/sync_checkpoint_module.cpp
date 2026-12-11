#include "sync_checkpoint_json.h"

#include <limits>
#include <napi/native_api.h>
#include <string>

namespace {
napi_value Undefined(napi_env env)
{
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value ArchiveGroupRanges(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value arg = nullptr;
    size_t length = 0;
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok || argc != 1 ||
        napi_get_value_string_utf16(env, arg, nullptr, 0, &length) != napi_ok ||
        length >= std::numeric_limits<uint32_t>::max()) {
        return Undefined(env);
    }
    std::u16string text(length + 1, u'\0');
    size_t copied = 0;
    if (napi_get_value_string_utf16(env, arg, text.data(), text.size(), &copied) != napi_ok || copied != length) {
        return Undefined(env);
    }

    std::vector<koma::sync::ArchiveGroupsRange> ranges;
    if (!koma::sync::CheckpointArchiveScanner(std::u16string_view(text.data(), copied)).Read(ranges) ||
        ranges.size() > std::numeric_limits<uint32_t>::max() / 2) {
        return Undefined(env);
    }

    napi_value result = nullptr;
    if (napi_create_array_with_length(env, ranges.size() * 2, &result) != napi_ok) {
        return Undefined(env);
    }
    uint32_t index = 0;
    for (const auto &range : ranges) {
        for (const auto offset : {range.start, range.end}) {
            napi_value value = nullptr;
            if (napi_create_uint32(env, static_cast<uint32_t>(offset), &value) != napi_ok ||
                napi_set_element(env, result, index++, value) != napi_ok) {
                return Undefined(env);
            }
        }
    }
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor property = {
        "archiveGroupRanges", nullptr, ArchiveGroupRanges, nullptr, nullptr, nullptr, napi_default, nullptr,
    };
    napi_define_properties(env, exports, 1, &property);
    return exports;
}

napi_module module{1, 0, nullptr, Init, "koma_sync_checkpoint", nullptr, {0}};
}

extern "C" __attribute__((constructor)) void RegisterSyncCheckpointModule()
{
    napi_module_register(&module);
}
