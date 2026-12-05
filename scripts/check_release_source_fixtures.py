#!/usr/bin/env python3
"""Reject source runtime smoke fixtures in a release HAP or APP."""

import argparse
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile


def check_hap(hap, label, native_fixture):
    for member in hap.namelist():
        if member.startswith("resources/rawfile/test/") and not member.endswith("/"):
            raise SystemExit(f"{label}: debug resource in release package: {member}")
        if member.startswith("libs/") and member.endswith("/libkoma_source_runtime.so"):
            if native_fixture in hap.read(member):
                raise SystemExit(f"{label}: debug source fixture embedded in {member}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("packages", type=Path, nargs="+", metavar="HAP_OR_APP")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    native_fixture = (repo / "entry/src/main/resources/rawfile/test/rust_source_runtime_fixture.wasm").read_bytes()

    for path in args.packages:
        with ZipFile(path) as package:
            if path.suffix == ".hap":
                check_hap(package, path, native_fixture)
            elif path.suffix == ".app":
                modules = [member for member in package.namelist() if member.endswith(".hap")]
                if not modules:
                    raise SystemExit(f"{path}: no HAP modules found")
                for member in modules:
                    with ZipFile(BytesIO(package.read(member))) as hap:
                        check_hap(hap, f"{path}/{member}", native_fixture)
            else:
                parser.error(f"expected a HAP or APP package: {path}")
        print(f"{path}: no source runtime smoke fixtures")


if __name__ == "__main__":
    main()
