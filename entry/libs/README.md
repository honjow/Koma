# Reader processing native dependency

`reader-enhancement-c161518.har` is built from the existing independent
[erosTeam/reader-enhancement](https://github.com/erosTeam/reader-enhancement/tree/c161518e8023aa48ec8c3ace92270cc8bdbd1d73)
commit `c161518e8023aa48ec8c3ace92270cc8bdbd1d73`.
It contains the arm64-v8a ncnn/MindSpore image-processing NAPI library and OpenMP runtime.
Model weights are not bundled; installation is an explicit Reader model action.

The host detector/model/queue adapters are ported from NextE commit
`59a7a67970b4d4ac104eaa44efbd7c5e0fe12857`. Koma supplies its own preferences,
public model download transport, source-file leases and export URI. No NextE
application settings, accounts or credentials are imported.

The native library is built with the API26 SDK, CMake Release, arm64-v8a and c++_shared.
The public ArkTS module, OpenMP runtime and notices are retained from the 640f310 HAR.
No NextE application modules or account state are included.

HAR SHA-256: `9f9b0fae6203a5849e237fd06af57b7d02deef3a5dde958b19aaab37b5dd1158`.
MIT, ncnn BSD-3-Clause and OpenMP notices are retained in `reader-enhancement-licenses/`.
