#!/usr/bin/env python3
"""Build the Koma member variant with a local endpoint and native OAuth Client ID."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit


def replace_once(original, pattern, replacement):
    result, count = re.subn(pattern, lambda _match: replacement, original, count=1, flags=re.S)
    if count != 1:
        raise SystemExit("Koma membership build fields do not match the tracked profile")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--debug-hap", action="store_true", help="Use the local debug signing product")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    profile = root / "build-profile.json5"
    manifest = root / "entry/src/main/module.json5"
    client_id = os.environ.get("KOMA_ACCOUNT_CLIENT_ID", "")
    api = os.environ.get("KOMA_MEMBERSHIP_API", "")
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", client_id):
        raise SystemExit("Set the OAuth 2.0 Client ID in KOMA_ACCOUNT_CLIENT_ID")
    url = urlsplit(api)
    debug_loopback = args.debug_hap and url.scheme == "http" and url.hostname == "127.0.0.1" and url.port
    if (url.scheme != "https" and not debug_loopback) or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise SystemExit("Set KOMA_MEMBERSHIP_API to the service's HTTPS base URL or the debug-only loopback")
    if debug_loopback and url.path not in ("", "/"):
        raise SystemExit("The debug loopback endpoint must not include a path")
    product = "default" if args.debug_hap else "release"
    source = profile.read_text()
    original_manifest = manifest.read_text()
    if '"client_id"' in original_manifest:
        raise SystemExit("The entry manifest already has a client_id, so this build step did not replace it")
    selected = re.search(r'"name"\s*:\s*"' + product +
                         r'"(?:(?!"name"\s*:).)*?"KOMA_MEMBERSHIP_ENABLED"\s*:\s*(?:true|false),'
                         r'\s*"KOMA_MEMBERSHIP_API"\s*:\s*"[^"]*"', source, flags=re.S)
    if not selected:
        raise SystemExit("The selected product has no membership build fields")
    fields = replace_once(selected[0], r'"KOMA_MEMBERSHIP_ENABLED"\s*:\s*(?:true|false),\s*"KOMA_MEMBERSHIP_API"\s*:\s*"[^"]*"',
                          '"KOMA_MEMBERSHIP_ENABLED": true, "KOMA_MEMBERSHIP_API": ' + json.dumps(api.rstrip("/")))
    configured_profile = source[:selected.start()] + fields + source[selected.end():]
    configured_manifest = replace_once(original_manifest, r'"metadata": \[',
        '"metadata": [\n      ' + json.dumps({"name": "client_id", "value": client_id}) + ",")
    command = ["bash", "scripts/hvigorw.sh"]
    if args.debug_hap:
        command += ["assembleHap", "--mode", "module", "-p", "module=entry@default", "-p", "buildMode=debug"]
    else:
        command += ["assembleApp", "--mode", "project", "-p", "buildMode=release"]
    command += ["-p", "product=" + product, "--no-daemon"]
    try:
        profile.write_text(configured_profile)
        manifest.write_text(configured_manifest)
        subprocess.run(command, cwd=root, check=True)
    finally:
        if profile.read_text() == configured_profile:
            profile.write_text(source)
        if manifest.read_text() == configured_manifest:
            manifest.write_text(original_manifest)


if __name__ == "__main__":
    main()
