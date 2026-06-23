# Cross-compilation example (Android)

Builds plain `swift_library` / `swift_binary` targets for Android using the
Swift SDK toolchain registered by this repository's `MODULE.bazel` (via the
`swift` extension's `android_sdk` tag). See `doc/standalone_toolchain.md` for the
toolchain setup.

All targets are tagged `manual` because they download the Swift SDK bundle and
the NDK and require the cross toolchain to be registered.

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
