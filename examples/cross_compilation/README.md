# Cross-compilation example (Android)

Builds plain `swift_library` / `swift_binary` targets for Android using the
Swift SDK toolchain registered by this repository's `MODULE.bazel` (via the
`swift` extension's `android_sdk` tag). See `doc/standalone_toolchain.md` for the
toolchain setup.

All targets are tagged `manual` because they download the Swift SDK bundle and
the NDK and require the cross toolchain to be registered.

### Sourcing the NDK from `hermetic_android_toolchains`

By default the `android_sdk` tag downloads the NDK itself. If your module already
manages the NDK through keith's
[`hermetic_android_toolchains`](https://github.com/keith/hermetic_android_toolchains)
(`@androidndk`), point the tag at its per-host repositories instead of fetching a
second copy:

```starlark
android = use_extension("@hermetic_android_toolchains//:extensions.bzl", "android")
android.sdk(version = "35", build_tools_version = "35.0.0")
android.ndk(version = "r27c", api_level = 28)
use_repo(android, "androidndk_darwin", "androidndk_linux")

swift.android_sdk(
    toolchain_name = "swift_toolchain",
    ndk_repos = {"darwin": "androidndk_darwin", "linux": "androidndk_linux"},
)
```

rules_swift adapts each repository's host-named subpackage (clang, `llvm-ar`,
sysroot, `libc++_shared.so`) to the interface its toolchain needs, and discovers
the sysroot from the NDK's `source.properties`. (Requires
[keith/hermetic_android_toolchains#63](https://github.com/keith/hermetic_android_toolchains/pull/63)
for the `libc++_shared.so` / `source.properties` labels.)

## Targets

| Target | Output | Demonstrates |
|---|---|---|
| `:Greeter` | `.swiftmodule` + `.a` | A normal `swift_library` reused across targets |
| `:libSwiftJNI.so` | `libSwiftJNI.so` | An Android **JNI shared library** (`swift_binary(linkshared)`) that calls `:Greeter` |

```sh
# Android JNI shared library:
bazel build //examples/cross_compilation:libSwiftJNI.so
```

`:libSwiftJNI.so` builds `:SwiftJNI` under the `:android-aarch64` platform; you
can equivalently pass `--platforms=//examples/cross_compilation:android-aarch64`
on the command line.

## Android app

`android_app/` contains the Kotlin app (and a documented packaging recipe) that
loads `libSwiftJNI.so` and calls into it, completing the
Kotlin → Swift (JNI `.so`) → Swift library chain. Packaging an APK uses
`rules_android` + an Android SDK in the consuming module; see
`android_app/README.md`.
