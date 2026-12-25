#include <napi/native_api.h>

#include <cstddef>
#include <chrono>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

#include "http_host.h"
#include "java_regex_host.h"
napi_value KomaSourceBrowserHttp(napi_env, napi_callback_info);
napi_value KomaCancelSourceBrowserHttp(napi_env, napi_callback_info);
napi_value KomaRunImageProcessor(napi_env, napi_callback_info);
napi_value KomaInspectImageProcessor(napi_env, napi_callback_info);
#include "source_package_file_checks.h"
#include "wasm_runtime_adapter.h"

#if __has_include(<hilog/log.h>)
#include <hilog/log.h>
#define KOMA_HAS_HILOG 1
#endif

namespace {

constexpr const char *kModuleName = "koma_source_runtime";
constexpr const char *kSampleHello = "Koma native source runtime sample";

napi_value CreateUtf8(napi_env env, const std::string &value)
{
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &result);
    return result;
}

std::string GetStringArg(napi_env env, napi_value value)
{
    size_t length = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &length);

    std::string result(length + 1, '\0');
    size_t copied = 0;
    napi_get_value_string_utf8(env, value, &result[0], result.size(), &copied);
    result.resize(copied);
    return result;
}

bool GetByteVectorArg(napi_env env, napi_value value, std::vector<uint8_t> &bytes)
{
    bool isTypedArray = false;
    napi_is_typedarray(env, value, &isTypedArray);
    if (isTypedArray) {
        napi_typedarray_type type = napi_uint8_array;
        size_t length = 0;
        void *data = nullptr;
        napi_value arrayBuffer = nullptr;
        size_t byteOffset = 0;
        napi_get_typedarray_info(env, value, &type, &length, &data, &arrayBuffer, &byteOffset);
        if (type != napi_uint8_array && type != napi_uint8_clamped_array) {
            return false;
        }
        const auto *begin = static_cast<const uint8_t *>(data);
        bytes.assign(begin, begin + length);
        return true;
    }

    bool isArrayBuffer = false;
    napi_is_arraybuffer(env, value, &isArrayBuffer);
    if (isArrayBuffer) {
        void *data = nullptr;
        size_t byteLength = 0;
        napi_get_arraybuffer_info(env, value, &data, &byteLength);
        const auto *begin = static_cast<const uint8_t *>(data);
        bytes.assign(begin, begin + byteLength);
        return true;
    }

    return false;
}

napi_value Hello(napi_env env, napi_callback_info info)
{
    (void)info;
    return CreateUtf8(env, kSampleHello);
}

napi_value Add(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    double left = 0;
    double right = 0;
    if (argc > 0) {
        napi_get_value_double(env, argv[0], &left);
    }
    if (argc > 1) {
        napi_get_value_double(env, argv[1], &right);
    }

    napi_value result = nullptr;
    napi_create_double(env, left + right, &result);
    return result;
}

napi_value RunJsonCall(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    std::string requestJson;
    if (argc > 0) {
        requestJson = GetStringArg(env, argv[0]);
    }

    const std::string response = koma::RunBundledWasmJsonCall(requestJson);
    return CreateUtf8(env, response);
}

napi_value RunJsonCallFromBytes(napi_env env, napi_callback_info info)
{
    size_t argc = 6;
    napi_value argv[6] = {};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    std::string requestJson;
    if (argc > 0) {
        requestJson = GetStringArg(env, argv[0]);
    }

    std::vector<uint8_t> wasmBytes;
    if (argc < 2 || !GetByteVectorArg(env, argv[1], wasmBytes)) {
        return CreateUtf8(env,
            "{\"ok\":false,\"runtime\":\"wamr-unavailable\",\"error\":{\"code\":\"BAD_WASM_BYTES\","
            "\"message\":\"runJsonCallFromBytes expects Uint8Array or ArrayBuffer\"},"
            "\"reasonCode\":\"bad_wasm_bytes\",\"warnings\":[]}");
    }

    bool localCover = false;
    if (argc > 4) napi_get_value_bool(env, argv[4], &localCover);
    uint32_t maxSameSource = 1;
    if (argc > 5) {
        napi_valuetype type = napi_undefined;
        if (napi_typeof(env, argv[5], &type) == napi_ok && type == napi_number) {
            uint32_t parsed = 1;
            if (napi_get_value_uint32(env, argv[5], &parsed) == napi_ok && parsed >= 1) {
                maxSameSource = parsed;
            }
        }
    }
    const std::string response = koma::RunWasmJsonCallFromBytes(requestJson, std::move(wasmBytes),
        argc > 2 ? GetStringArg(env, argv[2]) : "", argc > 3 ? GetStringArg(env, argv[3]) : "", localCover,
        maxSameSource);
    return CreateUtf8(env, response);
}

napi_value SourcePackageFilesMatch(napi_env env, napi_callback_info info)
{
#if defined(KOMA_HAS_HILOG)
    const auto startedAt = std::chrono::steady_clock::now();
#endif
    auto result = [env](bool matches) {
        napi_value value = nullptr;
        napi_get_boolean(env, matches, &value);
        return value;
    };
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    bool pathsArray = false;
    bool sizesArray = false;
    if (argc < 2 || napi_is_array(env, argv[0], &pathsArray) != napi_ok || !pathsArray ||
        napi_is_array(env, argv[1], &sizesArray) != napi_ok || !sizesArray) return result(false);
    uint32_t count = 0;
    uint32_t sizesCount = 0;
    if (napi_get_array_length(env, argv[0], &count) != napi_ok ||
        napi_get_array_length(env, argv[1], &sizesCount) != napi_ok || count != sizesCount) return result(false);
    std::vector<std::string> paths;
    std::vector<double> sizes;
    paths.reserve(count);
    sizes.reserve(count);
    for (uint32_t index = 0; index < count; ++index) {
        napi_value path = nullptr;
        napi_value size = nullptr;
        napi_valuetype type = napi_undefined;
        double expected = 0;
        if (napi_get_element(env, argv[0], index, &path) != napi_ok ||
            napi_typeof(env, path, &type) != napi_ok || type != napi_string ||
            napi_get_element(env, argv[1], index, &size) != napi_ok ||
            napi_get_value_double(env, size, &expected) != napi_ok) return result(false);
        paths.push_back(GetStringArg(env, path));
        sizes.push_back(expected);
    }
    const bool matches = koma::SourcePackageFilesMatch(paths, sizes);
#if defined(KOMA_HAS_HILOG)
    const auto elapsedUs = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - startedAt).count();
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime",
        "[SourceRuntime] step=metadata_files_checked count=%{public}u matched=%{public}d durationUs=%{public}lld",
        count, matches, static_cast<long long>(elapsedUs));
#endif
    return result(matches);
}

napi_value PayloadByteLimit(napi_env env, napi_callback_info)
{
    napi_value result = nullptr;
    napi_create_uint32(env, koma::kSourceRuntimeMaxPayloadBytes, &result);
    return result;
}

napi_value ConfigureHttpTransport(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    bool configured = argc == 1 && koma::http::ConfigureArkTsHttpTransport(env, argv[0]);
    napi_value result = nullptr;
    napi_get_boolean(env, configured, &result);
    return result;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"hello", nullptr, Hello, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"add", nullptr, Add, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runJsonCall", nullptr, RunJsonCall, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runJsonCallFromBytes", nullptr, RunJsonCallFromBytes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"payloadByteLimit", nullptr, PayloadByteLimit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runImageProcessor", nullptr, KomaRunImageProcessor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspectImageProcessor", nullptr, KomaInspectImageProcessor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"configureHttpTransport", nullptr, ConfigureHttpTransport, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"javaRegex", nullptr, KomaJavaRegex, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sourceBrowserHttp", nullptr, KomaSourceBrowserHttp, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelSourceBrowserHttp", nullptr, KomaCancelSourceBrowserHttp, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sourcePackageFilesMatch", nullptr, SourcePackageFilesMatch, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}
EXTERN_C_END

static napi_module sourceRuntimeModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = kModuleName,
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterKomaSourceRuntimeModule(void)
{
#if defined(KOMA_HAS_HILOG)
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x0, "KomaSourceRuntime", "[SourceRuntime] step=native_loaded");
#endif
    napi_module_register(&sourceRuntimeModule);
}
