#include "sync_checkpoint_json.h"

#include <cerrno>
#include <limits>
#include <napi/native_api.h>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

namespace {
napi_value Undefined(napi_env env)
{
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

bool ReadBytes(int fd, uint32_t offset, std::string &bytes)
{
    size_t read = 0;
    while (read < bytes.size()) {
        const ssize_t count = pread(fd, bytes.data() + read, bytes.size() - read, static_cast<off_t>(offset) + read);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return false;
        read += static_cast<size_t>(count);
    }
    return true;
}

napi_value ReadCheckpointRange(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value args[3] = {};
    int32_t fd = -1;
    uint32_t offset = 0;
    uint32_t length = 0;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 3 ||
        napi_get_value_int32(env, args[0], &fd) != napi_ok ||
        napi_get_value_uint32(env, args[1], &offset) != napi_ok ||
        napi_get_value_uint32(env, args[2], &length) != napi_ok) return Undefined(env);
    std::string bytes(length, '\0');
    if (!ReadBytes(fd, offset, bytes)) return Undefined(env);
    napi_value result = nullptr;
    if (napi_create_string_utf8(env, bytes.data(), bytes.size(), &result) != napi_ok) return Undefined(env);
    return result;
}

napi_value CheckpointOutline(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value arg = nullptr;
    int32_t fd = -1;
    struct stat state {};
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) != napi_ok || argc != 1 ||
        napi_get_value_int32(env, arg, &fd) != napi_ok || fstat(fd, &state) != 0 ||
        state.st_size <= 0 || state.st_size >= std::numeric_limits<uint32_t>::max()) return Undefined(env);

    std::string bytes(static_cast<size_t>(state.st_size), '\0');
    if (!ReadBytes(fd, 0, bytes)) return Undefined(env);
    std::vector<koma::sync::SyncPayloadRange> spans;
    if (!koma::sync::CheckpointArchiveScanner<char>(bytes).ReadPayloads(spans)) return Undefined(env);

    napi_value ranges = nullptr;
    if (napi_create_array_with_length(env, spans.size(), &ranges) != napi_ok) return Undefined(env);
    std::string header;
    size_t offset = 0;
    uint32_t position = 0;
    for (const auto &span : spans) {
        header.append(bytes, offset, span.start - offset);
        header += '[' + std::to_string(position) + ']';
        offset = span.end;

        napi_value row = nullptr;
        if (napi_create_array_with_length(env, 3 + span.batches.size() * 2, &row) != napi_ok) return Undefined(env);
        uint32_t index = 0;
        const auto append = [&index, env, row](size_t value) {
            napi_value element = nullptr;
            return napi_create_uint32(env, static_cast<uint32_t>(value), &element) == napi_ok &&
                napi_set_element(env, row, index++, element) == napi_ok;
        };
        if (!append(span.archive ? 1 : 0) || !append(span.start) || !append(span.end)) return Undefined(env);
        for (const auto &batch : span.batches) {
            if (!append(batch.start) || !append(batch.end)) return Undefined(env);
        }
        if (napi_set_element(env, ranges, position++, row) != napi_ok) return Undefined(env);
    }
    header.append(bytes, offset, bytes.size() - offset);
    napi_value result = nullptr;
    napi_value headerValue = nullptr;
    if (napi_create_object(env, &result) != napi_ok ||
        napi_create_string_utf8(env, header.data(), header.size(), &headerValue) != napi_ok ||
        napi_set_named_property(env, result, "header", headerValue) != napi_ok ||
        napi_set_named_property(env, result, "ranges", ranges) != napi_ok) return Undefined(env);
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor properties[] = {
        {"checkpointOutline", nullptr, CheckpointOutline, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"readCheckpointRange", nullptr, ReadCheckpointRange, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}

napi_module module{1, 0, nullptr, Init, "koma_sync_checkpoint", nullptr, {0}};
}

extern "C" __attribute__((constructor)) void RegisterSyncCheckpointModule()
{
    napi_module_register(&module);
}
