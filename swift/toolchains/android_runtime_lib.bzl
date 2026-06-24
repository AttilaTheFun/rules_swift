"""A rule that selects a single Android NDK runtime library from a sysroot.

The Android NDK's shared C++ runtime (`libc++_shared.so`) must be packaged into
any APK that contains Swift (or other NDK C++) code, but some NDK repositories
expose only a coarse `all_files`/sysroot filegroup with no addressable target for
that one library. This rule picks it out at analysis time, so no change is
needed in the NDK repository.
"""

def _select_android_runtime_lib_impl(ctx):
    suffix = "/usr/lib/{}/{}".format(ctx.attr.triple, ctx.attr.basename)
    matches = [f for f in ctx.files.sysroot if f.path.endswith(suffix)]
    if len(matches) != 1:
        fail("Expected exactly one `{}` under `usr/lib/{}` in the NDK sysroot, found: {}".format(
            ctx.attr.basename,
            ctx.attr.triple,
            [f.path for f in matches],
        ))
    return [DefaultInfo(files = depset(matches))]

select_android_runtime_lib = rule(
    implementation = _select_android_runtime_lib_impl,
    attrs = {
        "basename": attr.string(
            default = "libc++_shared.so",
            doc = "The runtime library file name to select.",
        ),
        "sysroot": attr.label(
            allow_files = True,
            mandatory = True,
            doc = "An NDK file tree containing the sysroot (e.g. its `all_files`).",
        ),
        "triple": attr.string(
            mandatory = True,
            doc = "The Android target triple, e.g. `aarch64-linux-android`.",
        ),
    },
    doc = """\
Selects a single runtime library (by default `libc++_shared.so`) for an Android
target triple out of an NDK sysroot file tree, exposing it as a one-file target.
""",
)
