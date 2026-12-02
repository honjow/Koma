# Reader processing native dependency

`reader-enhancement-f12fdac.har` is built from the existing independent
[erosTeam/reader-enhancement](https://github.com/erosTeam/reader-enhancement/tree/f12fdaccc853b178ae68df03fc350ce707956327)
commit `f12fdaccc853b178ae68df03fc350ce707956327`.
It contains the arm64-v8a ncnn/MindSpore image-processing NAPI library and OpenMP runtime.
Model weights are not bundled; installation is an explicit Reader model action.

The host detector/model/queue adapters are ported from NextE commit
`59a7a67970b4d4ac104eaa44efbd7c5e0fe12857`. Koma supplies its own preferences,
public model download transport, source-file leases and export URI. No NextE
application settings, accounts or credentials are imported.

The native library is built with the API26 SDK, CMake Release, arm64-v8a and c++_shared.
The public ArkTS module, OpenMP runtime and notices are retained from the 640f310 HAR.
No NextE application modules or account state are included.

HAR SHA-256: `1bbba332f00715c651f3685829450a39787bee2f88d9d3561b198e7fcd314e44`.
MIT, ncnn BSD-3-Clause and OpenMP notices are retained in `reader-enhancement-licenses/`.
