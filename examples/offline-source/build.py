"""Build a standalone example outside the HarmonyOS app's resource tree."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parent
target = root / "target"
rustc = subprocess.check_output(["rustup", "which", "--toolchain", "stable", "rustc"], text=True).strip()
subprocess.run([
    "rustup", "run", "stable", "cargo", "rustc", "--locked", "--release",
    "--target-dir", str(target), "--target", "wasm32-unknown-unknown",
    "--", "-C", "target-feature=-reference-types",
], cwd=root, check=True, env={**os.environ, "RUSTC": rustc})
wasm = (target / "wasm32-unknown-unknown/release/koma_offline_example.wasm").read_bytes()
manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
manifest["wasmSha256"] = hashlib.sha256(wasm).hexdigest()
package = target / "offline-example.koma"
with ZipFile(package, "w", compression=ZIP_DEFLATED) as archive:
    archive.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False))
    archive.writestr("source.wasm", wasm)
    archive.write(root / manifest["icon"], manifest["icon"])
# The package hash covers the ZIP, including its manifest. The WASM hash does not.
entry = {key: manifest[key] for key in (
    "id", "name", "version", "lang", "nsfw", "author", "description", "contentRating", "homepage", "icon"
)}
entry["pkg"] = package.name
entry["sha256"] = hashlib.sha256(package.read_bytes()).hexdigest()
(target / entry["icon"]).write_bytes((root / entry["icon"]).read_bytes())
(target / "index.json").write_text(json.dumps([entry], ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print(package)
