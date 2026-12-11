cmake_minimum_required(VERSION 3.5.0)
project(KomaSourceRuntimeSample C CXX ASM)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

set(KOMA_SOURCE_RUNTIME_SOURCES
    source_runtime_sample.cpp
    java_regex_host.cpp
    source_browser_http.cpp
    wasm_runtime_adapter.cpp
    image_processor_host.cpp
    image_processor_module.cpp
    html_host.cpp
    http_host.cpp)

add_library(koma_source_runtime SHARED ${KOMA_SOURCE_RUNTIME_SOURCES})
target_compile_features(koma_source_runtime PRIVATE cxx_std_17)
target_include_directories(koma_source_runtime PRIVATE ${NATIVERENDER_ROOT_PATH})
target_link_libraries(koma_source_runtime PUBLIC libace_napi.z.so libhilog_ndk.z.so)
# Keep the browser-compatible transport private to the source runtime. Static
# dependencies avoid a second curl/SSL namespace and a versioned SO in the HAP.
set(KOMA_PROJECT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../..")
# Native AR Engine face tracker for the gaze page turn feature: eyeball
# blendshape coefficients through the HMS AREngine C API human-perception
# session. The faceDetector camera pipeline stays the fallback path.
# The AREngine NDK library ships in the HMS sysroot, not the OpenHarmony
# one OHOS_SDK_NATIVE points at, so its root is derived and linked by path.
add_library(koma_gaze_ar SHARED gaze_ar_tracker.cpp)
target_compile_features(koma_gaze_ar PRIVATE cxx_std_17)
string(REPLACE "openharmony" "hms" KOMA_HMS_NATIVE "${OHOS_SDK_NATIVE}")
if(OHOS_ARCH STREQUAL "arm64-v8a")
    set(KOMA_HMS_LIBDIR "aarch64-linux-ohos")
else()
    set(KOMA_HMS_LIBDIR "${OHOS_ARCH}-linux-ohos")
endif()
set(KOMA_ARENGINE_LIB "${KOMA_HMS_NATIVE}/sysroot/usr/lib/${KOMA_HMS_LIBDIR}/libarengine_ndk.z.so")
if(NOT EXISTS "${KOMA_ARENGINE_LIB}")
    message(FATAL_ERROR "HMS AREngine NDK library not found at ${KOMA_ARENGINE_LIB}")
endif()
target_include_directories(koma_gaze_ar PRIVATE "${KOMA_HMS_NATIVE}/sysroot/usr/include")
target_link_libraries(koma_gaze_ar PRIVATE libace_napi.z.so "${KOMA_ARENGINE_LIB}")

set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${KOMA_PROJECT_ROOT}/scripts/prepare-reader-avif.sh")
execute_process(COMMAND bash "${KOMA_PROJECT_ROOT}/scripts/prepare-reader-avif.sh"
    "${OHOS_SDK_NATIVE}" "${KOMA_PROJECT_ROOT}/.hvigor/avif-deps" "${OHOS_ARCH}"
    RESULT_VARIABLE KOMA_AVIF_RESULT OUTPUT_VARIABLE KOMA_AVIF_ROOT ERROR_VARIABLE KOMA_AVIF_ERROR)
if(NOT KOMA_AVIF_RESULT EQUAL 0)
    message(FATAL_ERROR "Reader AVIF preparation failed: ${KOMA_AVIF_ERROR}")
endif()
string(STRIP "${KOMA_AVIF_ROOT}" KOMA_AVIF_ROOT)
include(FetchContent)
set(LCMS2_BUILD_SHARED OFF)
set(LCMS2_BUILD_STATIC ON)
set(LCMS2_BUILD_TOOLS OFF)
set(LCMS2_BUILD_TESTS OFF)
FetchContent_Declare(koma_lcms
    URL https://codeload.github.com/mm2/Little-CMS/tar.gz/refs/tags/lcms2.20
    URL_HASH SHA256=49908a4492fe7fc886517d636474bd953ebe698d38ecd3ee5862dfa308dd43ae
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
FetchContent_MakeAvailable(koma_lcms)
set_target_properties(lcms2 PROPERTIES POSITION_INDEPENDENT_CODE ON)
add_library(koma_reader_avif SHARED reader_avif_module.cpp reader_avif_decode.cpp)
target_compile_features(koma_reader_avif PRIVATE cxx_std_17)
target_include_directories(koma_reader_avif PRIVATE "${KOMA_AVIF_ROOT}/include")
target_link_options(koma_reader_avif PRIVATE "-Wl,--exclude-libs,ALL")
target_link_libraries(koma_reader_avif PRIVATE libace_napi.z.so libimage_packer.so libpixelmap.so
    "${KOMA_AVIF_ROOT}/lib/libavif.a" "${KOMA_AVIF_ROOT}/lib/libaom.a" lcms2 m)

add_library(koma_reader_vsync SHARED reader_vsync_module.cpp)
target_compile_features(koma_reader_vsync PRIVATE cxx_std_17)
target_link_libraries(koma_reader_vsync PRIVATE libace_napi.z.so libnative_vsync.so)

add_library(koma_sync_checkpoint SHARED sync_checkpoint_module.cpp)
target_compile_features(koma_sync_checkpoint PRIVATE cxx_std_17)
target_link_libraries(koma_sync_checkpoint PRIVATE libace_napi.z.so)

set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${KOMA_PROJECT_ROOT}/scripts/prepare-comic-archive.sh")
execute_process(COMMAND bash "${KOMA_PROJECT_ROOT}/scripts/prepare-comic-archive.sh"
    "${OHOS_SDK_NATIVE}" "${KOMA_PROJECT_ROOT}/.hvigor/archive-deps" "${OHOS_ARCH}"
    RESULT_VARIABLE KOMA_ARCHIVE_RESULT OUTPUT_VARIABLE KOMA_ARCHIVE_ROOT ERROR_VARIABLE KOMA_ARCHIVE_ERROR)
if(NOT KOMA_ARCHIVE_RESULT EQUAL 0)
    message(FATAL_ERROR "Comic archive preparation failed: ${KOMA_ARCHIVE_ERROR}")
endif()
string(STRIP "${KOMA_ARCHIVE_ROOT}" KOMA_ARCHIVE_ROOT)
add_library(koma_archive SHARED comic_archive_module.cpp comic_archive_extract.cpp comic_zip.cpp)
target_compile_features(koma_archive PRIVATE cxx_std_17)
target_include_directories(koma_archive PRIVATE "${KOMA_ARCHIVE_ROOT}/include")
target_link_options(koma_archive PRIVATE "-Wl,--exclude-libs,ALL")
target_link_libraries(koma_archive PRIVATE libace_napi.z.so
    "${KOMA_ARCHIVE_ROOT}/lib/libarchive.a" "${KOMA_ARCHIVE_ROOT}/lib/liblzma.a"
    "${KOMA_ARCHIVE_ROOT}/lib/libbz2.a" libz.so)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${KOMA_PROJECT_ROOT}/scripts/prepare-source-browser-http.sh")
execute_process(COMMAND bash "${KOMA_PROJECT_ROOT}/scripts/prepare-source-browser-http.sh"
    "${OHOS_SDK_NATIVE}" "${KOMA_PROJECT_ROOT}/.hvigor/source-browser-http" "${OHOS_ARCH}"
    RESULT_VARIABLE KOMA_BROWSER_HTTP_RESULT
    OUTPUT_VARIABLE KOMA_BROWSER_HTTP_ROOT ERROR_VARIABLE KOMA_BROWSER_HTTP_ERROR)
if(NOT KOMA_BROWSER_HTTP_RESULT EQUAL 0)
    message(FATAL_ERROR "Source browser HTTP preparation failed: ${KOMA_BROWSER_HTTP_ERROR}")
endif()
string(STRIP "${KOMA_BROWSER_HTTP_ROOT}" KOMA_BROWSER_HTTP_ROOT)
target_include_directories(koma_source_runtime PRIVATE "${KOMA_BROWSER_HTTP_ROOT}/include")
target_link_options(koma_source_runtime PRIVATE "-Wl,--exclude-libs,ALL")
target_link_libraries(koma_source_runtime PRIVATE
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libcurl-impersonate.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libnghttp2.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libcares.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libbrotlidec.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libbrotlicommon.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libzstd.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libssl.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libcrypto.a"
    "${KOMA_BROWSER_HTTP_ROOT}/lib/libz.a" libnet_connection.so)


# Build the pinned ICU dependency automatically for the active SDK. Include the
# filter, build recipe and SDK identity in the cache key so stale data cannot
# survive a recipe or toolchain change. The system's private ICU is never used.
file(SHA256 "${KOMA_PROJECT_ROOT}/scripts/prepare-icu-regex.sh" KOMA_ICU_RECIPE_HASH)
file(SHA256 "${KOMA_PROJECT_ROOT}/scripts/icu-regex-data-filter.json" KOMA_ICU_FILTER_HASH)
file(SHA256 "${OHOS_SDK_NATIVE}/oh-uni-package.json" KOMA_ICU_SDK_HASH)
get_filename_component(KOMA_ICU_COMPILER "${OHOS_SDK_NATIVE}/llvm/bin/clang" REALPATH)
file(SHA256 "${KOMA_ICU_COMPILER}" KOMA_ICU_COMPILER_HASH)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${KOMA_PROJECT_ROOT}/scripts/prepare-icu-regex.sh"
    "${KOMA_PROJECT_ROOT}/scripts/icu-regex-data-filter.json"
    "${OHOS_SDK_NATIVE}/oh-uni-package.json" "${KOMA_ICU_COMPILER}")
string(SHA256 KOMA_ICU_CACHE_HASH "${KOMA_ICU_RECIPE_HASH}:${KOMA_ICU_FILTER_HASH}:${KOMA_ICU_SDK_HASH}:${KOMA_ICU_COMPILER_HASH}:${OHOS_SDK_NATIVE_PLATFORM}:${CMAKE_SYSTEM_PROCESSOR}")
string(SUBSTRING "${KOMA_ICU_CACHE_HASH}" 0 16 KOMA_ICU_CACHE_KEY)
set(KOMA_ICU_ROOT "${KOMA_PROJECT_ROOT}/.hvigor/icu-regex-${KOMA_ICU_CACHE_KEY}")
execute_process(COMMAND bash "${KOMA_PROJECT_ROOT}/scripts/prepare-icu-regex.sh" "${OHOS_SDK_NATIVE}" "${KOMA_ICU_ROOT}"
    RESULT_VARIABLE KOMA_ICU_PREPARE_RESULT OUTPUT_VARIABLE KOMA_ICU_PREPARE_OUTPUT ERROR_VARIABLE KOMA_ICU_PREPARE_ERROR)
if(NOT KOMA_ICU_PREPARE_RESULT EQUAL 0)
    message(FATAL_ERROR "ICU preparation failed: ${KOMA_ICU_PREPARE_ERROR}")
endif()
target_include_directories(koma_source_runtime PRIVATE "${KOMA_ICU_ROOT}/icu4c/source/common" "${KOMA_ICU_ROOT}/icu4c/source/i18n")
target_compile_definitions(koma_source_runtime PRIVATE U_STATIC_IMPLEMENTATION)
target_link_options(koma_source_runtime PRIVATE "-Wl,--exclude-libs,ALL")
target_link_libraries(koma_source_runtime PRIVATE
    "${KOMA_ICU_ROOT}/target/lib/libicui18n.a"
    "${KOMA_ICU_ROOT}/target/lib/libicuuc.a"
    "${KOMA_ICU_ROOT}/target/lib/libicudata.a")

if(DEFINED ENV{WAMR_ROOT_DIR} AND NOT DEFINED WAMR_ROOT_DIR)
    set(WAMR_ROOT_DIR "$ENV{WAMR_ROOT_DIR}")
endif()
if(NOT DEFINED WAMR_ROOT_DIR)
    set(WAMR_ROOT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/wasm-micro-runtime")
endif()

option(KOMA_SOURCE_RUNTIME_SMOKE_FIXTURE "Embed the bundled source runtime smoke fixture" OFF)

if(EXISTS "${WAMR_ROOT_DIR}/build-scripts/runtime_lib.cmake")
    find_program(KOMA_HOST_CLANG clang)
    if(KOMA_SOURCE_RUNTIME_SMOKE_FIXTURE)
        find_program(KOMA_HOST_XXD xxd)
        if(NOT KOMA_HOST_XXD)
            message(FATAL_ERROR "xxd is required to generate source runtime wasm fixture header")
        endif()

        set(KOMA_FIXTURE_WASM_SOURCE ${CMAKE_CURRENT_SOURCE_DIR}/../resources/rawfile/test/rust_source_runtime_fixture.wasm)
        set(KOMA_GENERATED_DIR ${CMAKE_CURRENT_BINARY_DIR}/generated)
        set(KOMA_FIXTURE_HEADER ${KOMA_GENERATED_DIR}/source_runtime_fixture_wasm.h)

        # Distro xxd versions may lack -n; normalize declaration names with sed below.
        add_custom_command(
            OUTPUT ${KOMA_FIXTURE_HEADER}
            COMMAND ${CMAKE_COMMAND} -E make_directory ${KOMA_GENERATED_DIR}
            COMMAND /bin/sh -c
                "${KOMA_HOST_XXD} -i ${KOMA_FIXTURE_WASM_SOURCE} > ${KOMA_FIXTURE_HEADER}.tmp"
            COMMAND /bin/sh -c
                "sed -e 's/^unsigned char .* =/static const unsigned char kSourceRuntimeFixtureWasm[] =/' -e 's/^unsigned int .* =/static const unsigned int kSourceRuntimeFixtureWasmLen =/' ${KOMA_FIXTURE_HEADER}.tmp > ${KOMA_FIXTURE_HEADER}"
            DEPENDS ${KOMA_FIXTURE_WASM_SOURCE}
            VERBATIM)

        add_custom_target(koma_source_runtime_fixture DEPENDS ${KOMA_FIXTURE_HEADER})
        add_dependencies(koma_source_runtime koma_source_runtime_fixture)
        target_include_directories(koma_source_runtime PRIVATE ${KOMA_GENERATED_DIR})
        target_compile_definitions(koma_source_runtime PRIVATE KOMA_SOURCE_RUNTIME_SMOKE_FIXTURE=1)
    endif()

    # --- lexbor (HTML parser with CSS selectors) ---
    set(LEXBOR_ROOT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/lexbor)
    set(LEXBOR_BUILD_SHARED OFF CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_STATIC ON CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_TESTS_CPP OFF CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
    set(LEXBOR_BUILD_UTILS OFF CACHE BOOL "" FORCE)
    set(LEXBOR_INSTALL_HEADERS OFF CACHE BOOL "" FORCE)
    add_subdirectory(${LEXBOR_ROOT_DIR} ${CMAKE_CURRENT_BINARY_DIR}/lexbor EXCLUDE_FROM_ALL)
    target_include_directories(koma_source_runtime PRIVATE ${LEXBOR_ROOT_DIR}/source)
    target_link_libraries(koma_source_runtime PRIVATE lexbor_static)
    target_compile_definitions(koma_source_runtime PRIVATE KOMA_ENABLE_LEXBOR=1)

    # --- WAMR ---
    set(WAMR_BUILD_PLATFORM "linux")
    if(NOT DEFINED WAMR_BUILD_TARGET)
        if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|aarch64)")
            set(WAMR_BUILD_TARGET "AARCH64")
        elseif(CMAKE_SIZEOF_VOID_P EQUAL 8)
            set(WAMR_BUILD_TARGET "X86_64")
        else()
            set(WAMR_BUILD_TARGET "X86_32")
        endif()
    endif()
    set(WAMR_BUILD_INTERP 1)
    # CPU-bound source and image rules share WAMR. The fast interpreter
    # reduces pixel-loop CPU time within the existing sandbox and heap cap.
    set(WAMR_BUILD_FAST_INTERP 1)
    set(WAMR_BUILD_AOT 0)
    set(WAMR_BUILD_JIT 0)
    set(WAMR_BUILD_FAST_JIT 0)
    set(WAMR_BUILD_LIBC_BUILTIN 1)
    set(WAMR_BUILD_LIBC_WASI 0)
    set(WAMR_BUILD_MULTI_MODULE 0)
    set(WAMR_BUILD_MINI_LOADER 0)
    # Rust-generated URL-installed .koma source wasm packages require reference types.
    set(WAMR_BUILD_REF_TYPES 1)
    set(WAMR_BUILD_SIMD 0)
    set(WAMR_BUILD_SHARED_MEMORY 0)
    # Cancellation of a downloaded processor must interrupt pure WASM loops,
    # including algorithms that never call a host import. No pthread/WASI API is exposed.
    # Host-side pure-WASM cancellation; guest pthreads remain disabled.
    # Version pairing and auxiliary-stack contract: third_party/wasm-micro-runtime/KOMA_BUILD.md.
    set(WAMR_BUILD_THREAD_MGR 1)
    set(WAMR_BUILD_LIB_PTHREAD 0)
    set(WAMR_BUILD_BULK_MEMORY 1)
    set(WAMR_DISABLE_HW_BOUND_CHECK 1)
    set(WAMR_BUILD_ALLOC_WITH_USER_DATA 1)

    include(${WAMR_ROOT_DIR}/build-scripts/runtime_lib.cmake)
    add_library(koma_wamr_runtime STATIC ${WAMR_RUNTIME_LIB_SOURCE})
    # Keep the main module's original auxiliary stack intact. Thread-manager
    # cancellation does not imply dividing source/plugin stacks for guest threads.
    target_compile_definitions(koma_wamr_runtime PUBLIC WASM_ENABLE_HEAP_AUX_STACK_ALLOCATION=1)
    target_include_directories(koma_wamr_runtime PUBLIC ${WAMR_ROOT_DIR}/core/iwasm/include)
    target_compile_features(koma_wamr_runtime PRIVATE c_std_99)
    target_compile_definitions(koma_source_runtime PRIVATE KOMA_ENABLE_WAMR=1)
    target_link_libraries(koma_source_runtime PRIVATE koma_wamr_runtime)
else()
    message(FATAL_ERROR "WAMR runtime source not found at ${WAMR_ROOT_DIR}")
endif()
