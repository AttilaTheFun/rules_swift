# Copyright 2022 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Definitions for bzlmod module extensions."""

load("@bazel_features//:features.bzl", "bazel_features")
load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")
load("//swift/internal:repositories.bzl", "swift_rules_dependencies")
load("//swift/internal/extensions:standalone_toolchain.bzl", _standalone_toolchain = "standalone_toolchain")
load("//swift/internal/extensions:swift_releases.bzl", "SWIFT_RELEASES")
load(
    "//swift/internal/extensions:swift_sdk_releases.bzl",
    "ANDROID_NDK_RELEASES",
    "DEFAULT_ANDROID_NDK_VERSION",
    "SWIFT_SDK_RELEASES",
    "android_ndk_download_url",
    "swift_sdk_download_url",
)
load(
    "//swift/internal/extensions:swift_sdks.bzl",
    "ANDROID_ARCHS",
    "ANDROID_NDK_BUILD_FILE_CONTENT",
    "androidndk_adapter_repository",
    "swift_android_sdk_repository",
    "swift_wasm_sdk_repository",
)
load(
    "//swift/internal/extensions:toolchains.bzl",
    _android_libcxx_aliases = "android_libcxx_aliases",
    _android_sdk_toolchains_for_platform = "android_sdk_toolchains_for_platform",
    _toolchains_for_platform = "toolchains_for_platform",
    _toolchains_repository = "toolchains_repository",
    _wasm_sdk_toolchains_for_platform = "wasm_sdk_toolchains_for_platform",
)
load("//tools/explicit_modules:extensions.bzl", _system_sdk = "system_sdk")

system_sdk = _system_sdk

def _non_module_deps_impl(module_ctx):
    swift_rules_dependencies()

    metadata_kwargs = {}
    if bazel_features.external_deps.extension_metadata_has_reproducible:
        metadata_kwargs["reproducible"] = True

    return module_ctx.extension_metadata(
        **metadata_kwargs
    )

non_module_deps = module_extension(implementation = _non_module_deps_impl)

def _ndk_host_os(platform):
    """Returns the Android NDK host OS for a host toolchain platform name."""
    return "darwin" if platform == "xcode" else "linux"

def _setup_android_sdk(*, tag, toolchain_name, swift_version, platforms):
    """Creates the repositories for a `swift.android_sdk` tag.

    Args:
        tag: The `android_sdk` tag.
        toolchain_name: The name of the `swift.toolchain` tag the SDK extends.
        swift_version: The Swift release version of that toolchain.
        platforms: The host platforms the toolchain was created for.

    Returns:
        BUILD file content with the `toolchain` declarations to add to the
        toolchains hub repository.
    """
    sha256 = tag.sha256
    if not sha256:
        if swift_version not in SWIFT_SDK_RELEASES:
            fail("No known Android Swift SDK for version `{}`. Please choose one of {}, or provide the SDK's sha256.".format(
                swift_version,
                SWIFT_SDK_RELEASES.keys(),
            ))
        sha256 = SWIFT_SDK_RELEASES[swift_version]["android"]

    # `source.properties` (whose directory is the NDK root, used to find the
    # sysroot) always lives at the *real* NDK repository's root, which is not
    # always the repository named in `ndk_repos_by_host` (the adapter path below
    # points that at a wrapper repo).
    ndk_source_props_by_host = {}
    if tag.ndk_repos:
        # Per-host `@androidndk` repositories from keith's
        # `hermetic_android_toolchains`. Unlike the flat `ndk_repo` interface,
        # these keep the NDK's clang/ar/sysroot/libc++ in a host-named subpackage
        # (`toolchains/llvm/prebuilt/<host>-x86_64`) and split it across one
        # repository per host, so we wrap each one in an adapter that re-exports
        # the flat interface `swift_android_sdk_repository` consumes.
        #
        # The dict keys are labels in those repositories, resolved in the
        # consumer's repo mapping (the repositories are not visible by apparent
        # name in this extension). We take each label's canonical repository name
        # to build canonical (`@@`-prefixed) labels for the NDK's subpackaged
        # tools, which resolve regardless of any repo mapping.
        ndk_repos_by_host = {}
        for source_properties, host_os in tag.ndk_repos.items():
            ndk_repo = source_properties.repo_name
            clang_package = "@@{}//toolchains/llvm/prebuilt/{}-x86_64".format(ndk_repo, host_os)
            sysroot_package = clang_package + "/sysroot"
            adapter = "{}_androidndk_adapter_{}".format(toolchain_name, host_os)
            androidndk_adapter_repository(
                name = adapter,
                clang = clang_package + ":bin/clang",
                libcxx_shared_aarch64 = sysroot_package + ":libcxx_shared_aarch64-linux-android",
                libcxx_shared_x86_64 = sysroot_package + ":libcxx_shared_x86_64-linux-android",
                llvm_ar = clang_package + ":bin/llvm-ar",
                toolchain_files = clang_package + ":all_files",
            )
            ndk_repos_by_host[host_os] = adapter
            ndk_source_props_by_host[host_os] = source_properties
    elif tag.ndk_repo:
        # Bring-your-own NDK: reuse a repository the consumer already manages
        # (e.g. one created by rules_android_ndk) instead of downloading our own
        # copy. It must expose the same interface the hermetic NDK repo does:
        # `:clang`, `:llvm_ar`, `:toolchain_files`, `:source.properties`, and
        # `:libcxx_shared_<arch>`. The repository is host-appropriate by
        # construction, so it serves every host platform.
        ndk_repos_by_host = {
            host_os: tag.ndk_repo
            for host_os in ("darwin", "linux")
        }
        ndk_source_props_by_host = {
            host_os: "@{}//:source.properties".format(tag.ndk_repo)
            for host_os in ("darwin", "linux")
        }
    else:
        # Default: download the NDK ourselves, hermetically.
        ndk_version = tag.ndk_version or DEFAULT_ANDROID_NDK_VERSION
        ndk_sha256s = tag.ndk_sha256s
        if not ndk_sha256s:
            if ndk_version not in ANDROID_NDK_RELEASES:
                fail("No known Android NDK release `{}`. Please choose one of {}, or provide the NDK's sha256s.".format(
                    ndk_version,
                    ANDROID_NDK_RELEASES.keys(),
                ))
            ndk_sha256s = ANDROID_NDK_RELEASES[ndk_version]

        host_oses = {_ndk_host_os(platform): None for platform in platforms}
        ndk_repos_by_host = {}
        for host_os in host_oses:
            ndk_repo = "{}_android_ndk_{}".format(toolchain_name, host_os)
            ndk_repos_by_host[host_os] = ndk_repo
            ndk_source_props_by_host[host_os] = "@{}//:source.properties".format(ndk_repo)
            http_archive(
                name = ndk_repo,
                build_file_content = ANDROID_NDK_BUILD_FILE_CONTENT,
                sha256 = ndk_sha256s.get(host_os, ""),
                strip_prefix = "android-ndk-" + ndk_version,
                url = android_ndk_download_url(ndk_version, host_os),
            )

    # Host-independent aliases for the NDK's `libc++_shared.so`, so an APK rule
    # can bundle it without naming the build host.
    build_file_content = _android_libcxx_aliases(
        ndk_repos_by_host = ndk_repos_by_host,
        archs = ANDROID_ARCHS,
    )
    for platform in platforms:
        ndk_repo = ndk_repos_by_host[_ndk_host_os(platform)]
        repository_name = "{}_android_sdk_{}".format(toolchain_name, platform)
        swift_android_sdk_repository(
            name = repository_name,
            api_level = tag.api_level,
            host_swiftc = "@{}_{}//:usr/bin/swiftc".format(toolchain_name, platform),
            ndk_repo = ndk_repo,
            ndk_source_properties = ndk_source_props_by_host[_ndk_host_os(platform)],
            sha256 = sha256,
            swift_version = swift_version,
            toolchain_repo = "{}_{}".format(toolchain_name, platform),
            url = swift_sdk_download_url(swift_version, "android"),
        )
        build_file_content += _android_sdk_toolchains_for_platform(
            platform = platform,
            sdk_repository = repository_name,
            archs = ANDROID_ARCHS,
        )
    return build_file_content

def _setup_wasm_sdk(*, tag, toolchain_name, swift_version, platforms):
    """Creates the repositories for a `swift.wasm_sdk` tag.

    Args:
        tag: The `wasm_sdk` tag.
        toolchain_name: The name of the `swift.toolchain` tag the SDK extends.
        swift_version: The Swift release version of that toolchain.
        platforms: The host platforms the toolchain was created for.

    Returns:
        BUILD file content with the `toolchain` declarations to add to the
        toolchains hub repository.
    """
    sha256 = tag.sha256
    if not sha256:
        if swift_version not in SWIFT_SDK_RELEASES:
            fail("No known WebAssembly Swift SDK for version `{}`. Please choose one of {}, or provide the SDK's sha256.".format(
                swift_version,
                SWIFT_SDK_RELEASES.keys(),
            ))
        sha256 = SWIFT_SDK_RELEASES[swift_version]["wasm"]

    build_file_content = ""
    for platform in platforms:
        repository_name = "{}_wasm_sdk_{}".format(toolchain_name, platform)
        swift_wasm_sdk_repository(
            name = repository_name,
            sha256 = sha256,
            swift_version = swift_version,
            toolchain_repo = "{}_{}".format(toolchain_name, platform),
            url = swift_sdk_download_url(swift_version, "wasm"),
        )
        build_file_content += _wasm_sdk_toolchains_for_platform(
            platform = platform,
            sdk_repository = repository_name,
        )
    return build_file_content

def _sdk_tags_by_toolchain_name(tags, kind):
    """Groups SDK tags by the toolchain they extend, rejecting duplicates."""
    tags_by_name = {}
    for tag in tags:
        if tag.toolchain_name in tags_by_name:
            fail("Only one `{}` tag may be used per toolchain, got multiple for `{}`.".format(
                kind,
                tag.toolchain_name,
            ))
        tags_by_name[tag.toolchain_name] = tag
    return tags_by_name

def _standalone_toolchain_impl(module_ctx):
    root_module = None
    for mod in module_ctx.modules:
        if not mod.is_root and not module_ctx.is_dev_dependency:
            fail("Only the root module can use the 'swift' extension. Packages meant to be used as deps should use dev_dependency = True")
        root_module = mod

    if not root_module:
        fail("Could not find a root module. This should never happen.")

    android_sdk_tags = _sdk_tags_by_toolchain_name(
        root_module.tags.android_sdk,
        "android_sdk",
    )
    wasm_sdk_tags = _sdk_tags_by_toolchain_name(
        root_module.tags.wasm_sdk,
        "wasm_sdk",
    )

    toolchain_names = [
        toolchain.name
        for toolchain in root_module.tags.toolchain
    ]
    for toolchain_name in android_sdk_tags:
        if toolchain_name not in toolchain_names:
            fail("The `android_sdk` tag references unknown toolchain `{}`. Please use the name of a `toolchain` tag: {}".format(
                toolchain_name,
                toolchain_names,
            ))
    for toolchain_name in wasm_sdk_tags:
        if toolchain_name not in toolchain_names:
            fail("The `wasm_sdk` tag references unknown toolchain `{}`. Please use the name of a `toolchain` tag: {}".format(
                toolchain_name,
                toolchain_names,
            ))

    toolchains_build_file_content = ""
    for toolchain in root_module.tags.toolchain:
        if toolchain.swift_version and toolchain.swift_version_file:
            fail("Cannot use both swift_version and swift_version_file together. Please choose one.")

        if not toolchain.swift_version and not toolchain.swift_version_file:
            fail("Neither `swift_version` nor `swift_version_file` are set. Please use one to select the version.")

        swift_version = toolchain.swift_version
        if toolchain.swift_version_file:
            swift_version = module_ctx.read(toolchain.swift_version_file).strip()

        if not toolchain.platform_sha256 and swift_version not in SWIFT_RELEASES:
            fail("Version `{}` is not supported by this version of rules_swift. Please choose one of: {}".format(
                swift_version,
                SWIFT_RELEASES.keys(),
            ))

        swift_releases = toolchain.platform_sha256.items() or SWIFT_RELEASES[swift_version].items()
        for platform, sha256 in swift_releases:
            repository_name = toolchain.name + "_{}".format(platform)
            _standalone_toolchain(
                name = repository_name,
                sha256 = sha256,
                platform = platform,
                swift_version = swift_version,
            )
            toolchains_build_file_content += _toolchains_for_platform(
                platform = platform,
                toolchain_repository = repository_name,
            )

        platforms = [platform for platform, _ in swift_releases]
        if toolchain.name in android_sdk_tags:
            toolchains_build_file_content += _setup_android_sdk(
                tag = android_sdk_tags[toolchain.name],
                toolchain_name = toolchain.name,
                swift_version = swift_version,
                platforms = platforms,
            )
        if toolchain.name in wasm_sdk_tags:
            toolchains_build_file_content += _setup_wasm_sdk(
                tag = wasm_sdk_tags[toolchain.name],
                toolchain_name = toolchain.name,
                swift_version = swift_version,
                platforms = platforms,
            )

        _toolchains_repository(
            name = toolchain.name,
            build_file_content = toolchains_build_file_content,
        )

    metadata_kwargs = {}
    if bazel_features.external_deps.extension_metadata_has_reproducible:
        metadata_kwargs["reproducible"] = True

    return module_ctx.extension_metadata(
        **metadata_kwargs
    )

_android_sdk = tag_class(
    attrs = {
        "api_level": attr.int(
            default = 28,
            doc = "The Android API level to target.",
        ),
        "ndk_repo": attr.string(
            doc = """\
The name of an existing repository to use as the Android NDK instead of
downloading one (for example a repository created by `rules_android_ndk`). When
set, `ndk_version` and `ndk_sha256s` are ignored. The repository must expose the
same interface the bundled NDK repository does: the targets `:clang`,
`:llvm_ar`, `:toolchain_files`, `:source.properties`, and
`:libcxx_shared_<arch>`. Mutually exclusive with `ndk_repos`.
""",
        ),
        "ndk_repos": attr.label_keyed_string_dict(
            doc = """\
A dictionary mapping a label in each per-host `@androidndk` repository (created
by keith's `hermetic_android_toolchains`) to its NDK host OS ("darwin",
"linux") -- for example
`{"@androidndk_darwin//:source.properties": "darwin"}`. Use this instead of
`ndk_repo`/`ndk_version` to source the NDK from those toolchains. A label (rather
than a bare repository name) is required so the repository resolves in your
module's repo mapping; rules_swift then adapts that repository's host-named
subpackage (clang, `llvm-ar`, sysroot, `libc++_shared.so`) to the flat interface
it needs. `use_repo` the relevant per-host repositories so the labels resolve.
When set, `ndk_repo`, `ndk_version`, and `ndk_sha256s` are ignored.
""",
        ),
        "ndk_sha256s": attr.string_dict(
            doc = """\
A dictionary of NDK host OS ("darwin", "linux") to the expected SHA-256 of the
NDK archive. May be omitted for NDK versions known to this version of
rules_swift. Ignored when `ndk_repo` is set.
""",
        ),
        "ndk_version": attr.string(
            doc = """\
The Android NDK release (e.g. "r27c") whose sysroot and clang are used. The
Android Swift SDK requires r27 or later. Defaults to a version known to work
with the supported Swift releases.
""",
        ),
        "sha256": attr.string(
            doc = """\
The expected SHA-256 of the SDK artifact bundle. May be omitted for Swift
versions known to this version of rules_swift.
""",
        ),
        "toolchain_name": attr.string(
            doc = "The name of the `toolchain` tag to add this Swift SDK to.",
            mandatory = True,
        ),
    },
    doc = """\
Downloads the Android Swift SDK matching a `toolchain` tag's Swift version
(along with the Android NDK) and defines Swift and C++ toolchains targeting
`aarch64-unknown-linux-android` and `x86_64-unknown-linux-android`.

Register the generated toolchains for the host platforms you build on, e.g.:

```starlark
register_toolchains(
    "@swift_toolchain//:swift_toolchain_android_aarch64_xcode",
    "@swift_toolchain//:cc_toolchain_android_aarch64_xcode",
)
```

and build with a platform that has the `@platforms//os:android` and
`@platforms//cpu:aarch64` (or `x86_64`) constraints.
""",
)

_wasm_sdk = tag_class(
    attrs = {
        "sha256": attr.string(
            doc = """\
The expected SHA-256 of the SDK artifact bundle. May be omitted for Swift
versions known to this version of rules_swift.
""",
        ),
        "toolchain_name": attr.string(
            doc = "The name of the `toolchain` tag to add this Swift SDK to.",
            mandatory = True,
        ),
    },
    doc = """\
Downloads the WebAssembly Swift SDK matching a `toolchain` tag's Swift version
and defines Swift and C++ toolchains targeting `wasm32-unknown-wasip1`.

Register the generated toolchains for the host platforms you build on, e.g.:

```starlark
register_toolchains(
    "@swift_toolchain//:swift_toolchain_wasm32_xcode",
    "@swift_toolchain//:cc_toolchain_wasm32_xcode",
)
```

and build with a platform that has the `@platforms//os:wasi` and
`@platforms//cpu:wasm32` constraints.
""",
)

_toolchain = tag_class(attrs = {
    "name": attr.string(
        doc = "Repository name of the generated toolchain",
        mandatory = True,
    ),
    "platform_sha256": attr.string_dict(
        doc = """A string dictionary of platforms and the corresponding SHA256 of their toolchain archive.

Use the `swift-releases` utility to download swift archives for a given version and calculate
their hashes. For instance:
`bazel run @rules_swift//tools/swift-releases -- list 6.2.4`
""",
    ),
    "swift_version": attr.string(doc = "Version of the swift toolchain to be installed. Cannot be used concurrently with `swift_version_file`"),
    "swift_version_file": attr.label(doc = "A label to the .swift_version file to use. Cannot be used concurrently with `swift_version`"),
})

swift = module_extension(
    implementation = _standalone_toolchain_impl,
    tag_classes = {
        "android_sdk": _android_sdk,
        "toolchain": _toolchain,
        "wasm_sdk": _wasm_sdk,
    },
)
