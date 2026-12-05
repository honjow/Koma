#!/usr/bin/env python3
"""Remove device smoke fixtures from a historical Release build checkout."""

import argparse
from pathlib import Path
import re
import shutil


def replace_once(content: str, pattern: str, replacement: str, label: str) -> str:
    updated, matches = re.subn(pattern, lambda _: replacement, content, flags=re.MULTILINE | re.DOTALL)
    if matches != 1:
        raise ValueError(f"Expected one historical {label}, found {matches}")
    return updated


def clean_cmake(content: str) -> str:
    return replace_once(
        content,
        r"^    find_program\(KOMA_HOST_XXD xxd\)\n.*?"
        r"^    target_include_directories\(koma_source_runtime PRIVATE \$\{KOMA_GENERATED_DIR\}\)\n",
        "",
        "WASM fixture generation block",
    )


def clean_native_adapter(content: str) -> str:
    content = replace_once(content, r'^#include "source_runtime_fixture_wasm\.h"\n', "", "fixture include")
    content = replace_once(
        content, r"^std::vector<uint8_t> LoadWasmBytesFromBundledFixture\(\)\n\{.*?^\}\n\n",
        "", "bundled fixture loader",
    )
    return replace_once(
        content, r"^std::string RunBundledWasmJsonCall\(const std::string &requestJson\)\n\{.*?^\}\n",
        """std::string RunBundledWasmJsonCall(const std::string &requestJson)
{
    (void)requestJson;
    return ErrorJson("SMOKE_FIXTURE_NOT_BUILT", "source runtime smoke fixture is only available in debug builds",
        "smoke_fixture_not_built");
}
""",
        "bundled smoke entry point",
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path)
    parser.add_argument("fixture_backup", type=Path)
    args = parser.parse_args()
    entry = args.checkout / "entry/src/main"
    cmake = entry / "cpp/CMakeLists.txt"
    adapter = entry / "cpp/wasm_runtime_adapter.cpp"
    raw_fixtures = entry / "resources/rawfile/test"
    cleaned_cmake = clean_cmake(cmake.read_text())
    cleaned_adapter = clean_native_adapter(adapter.read_text())
    if not (raw_fixtures / "rust_source_runtime_fixture.wasm").is_file() or args.fixture_backup.exists():
        raise SystemExit("Expected a fresh historical checkout with the test fixtures")
    shutil.move(raw_fixtures, args.fixture_backup)
    cmake.write_text(cleaned_cmake)
    adapter.write_text(cleaned_adapter)


if __name__ == "__main__":
    main()
