"""Build a standalone example outside the HarmonyOS app's resource tree."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parent
target = root / "target"
parser = argparse.ArgumentParser()
parser.add_argument("--capabilities-v2", action="store_true")
rich = parser.parse_args().capabilities_v2
output = target / "capabilities-v2" if rich else target
rustc = subprocess.check_output(["rustup", "which", "--toolchain", "stable", "rustc"], text=True).strip()
env = {**os.environ, "RUSTC": rustc}
if rich:
    # Apply to dependencies as well as the final crate (panic locations).
    env["CARGO_ENCODED_RUSTFLAGS"] = f"--remap-path-prefix={Path.home()}=/build"
subprocess.run([
    "rustup", "run", "stable", "cargo", "rustc", "--locked", "--release",
    "--target-dir", str(output), "--target", "wasm32-unknown-unknown",
    *(["--offline", "--features", "capabilities-v2"] if rich else []),
    "--", "-C", "target-feature=-reference-types",
], cwd=root, check=True, env=env)
wasm = (output / "wasm32-unknown-unknown/release/koma_offline_example.wasm").read_bytes()
manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
if rich:
    if os.fsencode(Path.home()) in wasm:
        raise RuntimeError("non-portable WASM paths")
    manifest.update(json.loads((root / "capabilities-v2.json").read_text(encoding="utf-8")))
manifest["wasmSha256"] = hashlib.sha256(wasm).hexdigest()
package = target / ("offline-capabilities-v2.koma" if rich else "offline-example.koma")
with ZipFile(package, "w", compression=ZIP_DEFLATED) as archive:
    archive.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False))
    archive.writestr("source.wasm", wasm)
    archive.write(root / manifest["icon"], manifest["icon"])
if rich:
    print(package.name)
    raise SystemExit(0)
# The package hash covers the ZIP, including its manifest. The WASM hash does not.
entry = {key: manifest[key] for key in (
    "id", "name", "version", "lang", "nsfw", "author", "description", "contentRating", "homepage", "icon"
)}
entry["pkg"] = package.name
entry["sha256"] = hashlib.sha256(package.read_bytes()).hexdigest()
(target / entry["icon"]).write_bytes((root / entry["icon"]).read_bytes())
(target / "index.json").write_text(json.dumps([entry], ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print(package.name)
