# rules_swift PR split + @androidndk integration — handoff context

(Working doc; safe to delete. Captures state for resuming after compaction.)

## PRs (bazelbuild/rules_swift), fork = AttilaTheFun/rules_swift

- **#1820 linkshared** — MERGED. `swift_binary(linkshared=True)` (generic shared lib; no wasm reactor).
- **#1821 framework** — MERGED. Shared Swift-SDK toolchain machinery (`swift_sdks.bzl` helpers/templates, `toolchains.bzl` `_SDK_TOOLCHAIN_PLATFORM`, `swift_toolchain.bzl` `linkopts`/`linker_inputs` attrs + `_swift_sdk_linkopts_cc_info`, `swift_sdk_releases.bzl`). Unit test in `//test:utils` (`swift_sdk_download_url`). Helpers carry `# buildifier: disable=unused-variable` where unused.
- **#1817 wasm** — OPEN. branch `wasm-support`. Rebased onto new main, clean diff, builds `Reactor.wasm`/`web_app`. Adds `swift.wasm_sdk` + wasm reactor in `swift_binary`.
- **#1818 android** — OPEN. branch `android-support`. Rebased onto new main, clean, builds `libSwiftJNI.so` with the **hermetic NDK download** (current). Has an `ndk_repo` "bring-your-own NDK" attr hook + dual-NDK support. **THIS is where @androidndk integration goes.**
- **#1819 windows** — OPEN. branch `windows-support`. Rebased, analyzes clean. Windows host toolchain + test_observer/worker fixes.
- **#1809** — original combined PR, left open as reference. branch `lshire-android-wasm-support`.
- **#1813** — adin's static-linux PR (not mine), unaffected.

Rebase pattern used: `git rebase --onto upstream/main foundation <branch>` (A/B were squash-merged, so `foundation` is not an ancestor of main).

## Repos
- rules_swift: `/Users/logan/Developer/rules_swift` (origin=AttilaTheFun, upstream=bazelbuild). Currently on `android-support`.
- hermetic_android_toolchains FORK: `/Users/logan/Developer/hermetic_android_toolchains` (origin=AttilaTheFun, upstream=keith). On BCR as **0.1.1**.
- universal_ui (the real-app consumer): `/Users/logan/Developer/universal_ui`. Builds an Android APK; pins rules_swift via `git_override` at old commit `1bf9976`. **Uses ALL platforms (wasm+android+windows+apple)** — so an e2e test needs a combined branch, not a single platform PR. `.bazelversion` is `8.2.1`.

## Current task (in progress)
Implement @androidndk in #1818 + a fork PR to hermetic_android_toolchains, get `libSwiftJNI.so` building E2E against the fork via `git_override`, explain rationale in the PR. Then e2e-test universal_ui's Android app (task #80).

## How #1818's android rule consumes the NDK today (`swift/internal/extensions/swift_sdks.bzl` `_swift_android_sdk_impl`)
- sysroot: resolves `ndk_source_properties` label → `.dirname` → `toolchains/llvm/prebuilt/<single>/sysroot` (execroot-relative string) → `swift_toolchain(sdkroot=...)`.
- clang builtin headers: from the **host** swiftc's `lib/clang/<ver>/include` (matches swiftc's embedded clang), passed `-Xcc -I<headers>`.
- cc_toolchain (mine): references `@{ndk_repo}//:clang`, `:llvm_ar`, `:toolchain_files`.
- libc++: `android_libcxx_aliases` → `@{ndk_repo}//:libcxx_shared_<arch>` (host-independent alias). Needed by APK packaging (downstream), NOT by `libSwiftJNI.so` itself.
- `swift_toolchain` linkopts add the Swift SDK's `swiftrt.o` + `-L<swift_static-arch>/android` (from the downloaded Android Swift SDK bundle — that download STAYS).

## @androidndk structure (hermetic_android_toolchains)
- `android` extension (`@hermetic_android_toolchains//:extensions.bzl`) **requires BOTH** `android.sdk(version=,build_tools_version=)` AND `android.ndk(version=)` tags. NDK r27c supported (`version="r27c", api_level=28`).
- Creates `@androidndk` (redirect; just `register_toolchains("@androidndk//:all")` — rules_android_ndk **legacy crosstool** `cc_toolchain`) and per-host `@androidndk_<platform>` (darwin/linux/windows) holding the extracted NDK at `toolchains/llvm/prebuilt/<host>-x86_64/...`.
- Per-host root BUILD = `ndk/BUILD.androidndk.bazel` (exposes cpufeatures, native_app_glue, exports `source.properties` is NOT yet exported but file exists at root).
- sysroot BUILD generated from `@rules_android_ndk//:BUILD.ndk_sysroot.tpl` at `<clang_dir>/sysroot/BUILD.bazel` → exposes `:all_files` (glob `**/*`), `:static_runtime_lib_<target>` etc. `libc++_shared.so` is in `all_files` but has NO clean target (dynamic_runtime_lib glob is commented out).
- License env: `ACCEPTED_ANDROID_NDK_LICENSE_VERSION=r27c` (+ SDK needs `ACCEPTED_ANDROID_SDK_LICENSE_VERSION`).

## KEY FINDING (host-resolution)
You CANNOT expose host-resolved NDK file labels from `@androidndk` via `select()` (select resolves on target, not exec/host). `@androidndk` host-selects via **toolchain resolution** (cc toolchains only). So the **consumer (rules_swift) must host-select the per-host repo at repo-rule time** (`repository_ctx.os.name` → `@androidndk_<host>`). The fork PR's job = expose `source.properties` + a clean `libc++_shared.so` target + (optionally) a sysroot filegroup from the **per-host** repos.

## Planned implementation
**Fork PR (hermetic_android_toolchains):** in the per-host repo, expose `source.properties` (exports_files) + `libcxx_shared_<arch>` targets. libc++ lives in the sysroot subpackage (package boundary), so likely needs hermetic's own sysroot template (copy `BUILD.ndk_sysroot.tpl`, add `libcxx_shared_<arch>` filegroups) OR reference `sysroot:all_files`. Explain rationale: Swift (non-cc-toolchain) consumers need the sysroot PATH + libc++ as labels; host-resolution is done consumer-side.

**rules_swift #1818:** add `bazel_dep(hermetic_android_toolchains, git_override→fork)` + `android.sdk(...)` + `android.ndk(version="r27c",api_level=28)` + `use_repo(... "androidndk","androidndk_darwin","androidndk_linux", ...)` + license env in `.bazelrc`. Rework `_swift_android_sdk_impl`: host-select per-host repo for sysroot path + sysroot `all_files` (compile inputs); drop my android `cc_toolchain` and register `@androidndk//:all` for linking; keep the Swift SDK bundle download + linkopts. Build `libSwiftJNI.so`. Keep the hermetic-download path behind the `ndk_repo`-unset default? (decide). swiftc needs `-sdk <ndk_sysroot>` for the clang importer.

## FINALIZED integration design (adapter repo) — 2026-06-24

Fork PR keith/hermetic_android_toolchains#63 is OPEN (branch `expose-ndk-files-for-swift`, commit a8fabd7): adds `libcxx_shared_<triple>` to the sysroot template + `exports_files(["source.properties"])`. Validated.

@androidndk's per-host repo (`@@+android+androidndk_<host>`) exposes everything we need, but in a host-named SUBPACKAGE, not at root, and as SEPARATE per-host repos — so it does NOT match the `ndk_repo` hook's expected root interface (`:clang`,`:llvm_ar`,`:toolchain_files`,`:libcxx_shared_<arch>`). Confirmed available labels (host=darwin):
- `@R//toolchains/llvm/prebuilt/darwin-x86_64:bin/clang` (plain driver) and `:bin/llvm-ar`
- `@R//toolchains/llvm/prebuilt/darwin-x86_64:all_files` (glob `**/*` over the clang dir = bin+lib+sysroot)
- `@R//toolchains/llvm/prebuilt/darwin-x86_64/sysroot:libcxx_shared_<triple>` (triple = aarch64-linux-android / x86_64-linux-android)
- `@R//:source.properties` (root; from the fork PR)

DECISION: keep `swift_android_sdk_repository` UNTOUCHED (it's the proven path). Add a tiny `androidndk_adapter` repo rule that writes a BUILD with root-level `alias`es satisfying the existing interface:
- `alias(name="clang", actual="@R//tcp/.../<host>:bin/clang")`, same for `llvm_ar`->`:bin/llvm-ar`, `toolchain_files`->`:all_files`
- `alias(name="libcxx_shared_aarch64", actual="@R//.../sysroot:libcxx_shared_aarch64-linux-android")`, x86_64 likewise (maps rules_swift arch -> NDK triple)
- DO NOT alias source.properties: the extension passes `ndk_source_properties="@R//:source.properties"` (the REAL per-host repo) directly, so `rctx.path(...).dirname` still lands on the real NDK root for sysroot derivation. `ndk_repo`=adapter, `ndk_source_properties`=real repo (separate attrs already).
Adapter computes the clang subpackage from a `host_os` attr: darwin->darwin-x86_64, linux->linux-x86_64.

Extension (`_setup_android_sdk` in swift/extensions.bzl): add a per-host `ndk_repos` path. When the consumer supplies per-host @androidndk repos, create one adapter per host (`ndk_repos_by_host[host]=adapter_name`) and set `ndk_source_properties` to the real per-host repo. Keep the existing single-`ndk_repo` root-interface path (rules_android_ndk-style) and the hermetic download default. CI stays on the hermetic download (opt-in @androidndk, tested locally) per the agreed plan.

E2E: `//examples/cross_compilation:libSwiftJNI.so` is built via the MAIN MODULE.bazel `swift.android_sdk(toolchain_name="swift_toolchain")` (line 87). To validate: temporarily wire MODULE.bazel with `bazel_dep`+`git_override`(fork) + the `android` ext (`android.sdk`+`android.ndk(version="r27c")`) + `use_repo` the per-host repos + pass them to `swift.android_sdk`; add license env to `.bazelrc` (`ACCEPTED_ANDROID_NDK_LICENSE_VERSION=r27c`, `ACCEPTED_ANDROID_SDK_LICENSE_VERSION=...`). Build `bazel build //examples/cross_compilation:libSwiftJNI.so`. Then revert MODULE to hermetic default (keep code + example docs).

## IMPLEMENTED 2026-06-24 (on branch android-support, pending E2E validation)
- `swift/internal/extensions/swift_sdks.bzl`: added `androidndk_adapter_repository` (writes a BUILD aliasing the per-host `@androidndk` subpackage targets to flat `:clang`/`:llvm_ar`/`:toolchain_files`/`:libcxx_shared_<arch>` via `str(Label)` canonical labels). `swift_android_sdk_repository` UNCHANGED.
- `swift/extensions.bzl`: imported the adapter; `_setup_android_sdk` now has 3 NDK sources - `tag.ndk_repos` (per-host @androidndk -> adapter, NEW), `tag.ndk_repo` (flat root interface), else hermetic download (default). Tracks `ndk_source_props_by_host` (source.properties always at the REAL repo root, not the adapter). Added `ndk_repos` string_dict tag attr.
- `MODULE.bazel` (TEMP, for local E2E - revert before pushing to keep CI on hermetic download): bazel_dep+git_override hermetic_android_toolchains -> fork commit a8fabd7; `android` ext with `android.sdk(version="35",build_tools_version="35.0.0")`+`android.ndk(version="r27c",api_level=28)`; `use_repo(androidndk_darwin, androidndk_linux)`; `swift.android_sdk(ndk_repos={"darwin":"androidndk_darwin","linux":"androidndk_linux"})`.
- `.bazelrc` (TEMP): `ACCEPTED_ANDROID_{SDK,NDK}_LICENSE_VERSION` repo_env.
- buildifier lint+format clean on all .bzl. NOTE: integration uses rules_swift's OWN cc_toolchain (no need to register @androidndk//:all).
- E2E build: `bazelisk build //examples/cross_compilation:libSwiftJNI.so` (bg task b023n5f9t). If green: revert MODULE.bazel + .bazelrc TEMP bits (keep adapter+extension+tag code + example docs), commit, push android-support, update PR #1818 body. THEN universal_ui e2e (task #80).

## Process notes
- Commits: NO Claude co-author trailer; ASCII messages.
- I (assistant) cannot post GitHub comments under the user's identity (auto-mode classifier blocks); I write drafts to `~/Downloads/` for the user to post. Existing drafts: `pr1809_response.md`, `pr1809_linking_comment.md`, `pr1821_reply.md`, `keith_androidndk_ask.md` (the ask to keith — note its "select() would be perfect" line is slightly off given the host-resolution finding).
- buildifier binary at `/opt/homebrew/bin/buildifier`; CI runs buildifier + gazelle (`bazel run //doc:gazelle`, new .bzl files need bzl_library targets in BUILD).
