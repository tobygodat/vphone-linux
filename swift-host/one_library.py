"""Put the host, Swift and Foundation in one library, which the apps of a grid share. Each app is then only its own code."""

import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCES = [HERE / name for name in ("one_library.py", "OneLibrary.c", "support/Offline.c", "OneLauncher.c", "LivePool.c")]
SWIFT = """swiftCore swift_Concurrency swift_StringProcessing swift_RegexParser swiftRegexBuilder swiftObservation
    swiftSynchronization swiftGlibc swiftDispatch swiftSwiftOnoneSupport dispatch BlocksRuntime CoreFoundation Foundation
    FoundationEssentials FoundationInternationalization FoundationNetworking _FoundationICU _FoundationCollections
    _FoundationCShims _CFURLSessionInterface""".split()


class Unlinked(ValueError):
    """The app compiles, but needs something that the library doesn't offer."""


def swift_folder(compiler):
    return Path(compiler).resolve().parent.parent / "lib/swift_static/linux"


def archives(run, compiler, folder):
    """Copies of Swift's static libraries that a shared library can be made of."""
    swift, tools = swift_folder(compiler), Path(compiler).resolve().parent
    change = str(tools / "llvm-objcopy")
    folder.mkdir()
    # The static Foundation hides some names that an app's own subclasses need. The shared one offers them.
    for name in ("Foundation", "FoundationEssentials", "FoundationNetworking", "dispatch"):
        offered = subprocess.run([tools / "llvm-nm", "-D", "--defined-only", "--format=just-symbols",
                                  swift.parent.parent / f"swift/linux/lib{name}.so"], stdout=subprocess.PIPE, text=True, check=True)
        names = folder / "names"
        names.write_text("".join(name.split("@")[0] + "\n" for name in offered.stdout.splitlines()))
        run([change, f"--set-symbols-visibility={names}=default", swift / f"lib{name}.a", folder / f"lib{name}.a"])
    run([change, "--globalize-symbol=__CFProcessPath", swift / "libCoreFoundation.a", folder / "libCoreFoundation.a"])
    # Only apps that use the network load curl.
    name = "lib_CFURLSessionInterface.a"
    run([change, "--wildcard", "--weaken-symbol=curl_*", swift / name, folder / name])


def build(run, compiler, clang, staging, objects):
    """Make libvphone.so and its launcher from the host's objects, which are not needed after that."""
    swift, changed = swift_folder(compiler), staging / "archives"
    archives(run, compiler, changed)
    # curl looks in this library before the system's, but never in an app that is loaded later. So this keeps apps offline.
    own = ["OneLibrary.c", "support/Offline.c"]
    # Two of Swift's archives have the same fatal-error function, hence muldefs.
    run([clang, "-shared", "-fuse-ld=lld", "-o", staging / "libvphone.so", "-Wl,-soname,libvphone.so", "-Wl,-Bsymbolic",
         "-Wl,-z,lazy", "-Wl,-z,muldefs", "-O2", "-fPIC", next(swift.glob("*/swiftrt.o")), *(HERE / name for name in own), *objects,
         "-L", changed, "-L", swift, "-Wl,--whole-archive", *(f"-l{name}" for name in SWIFT), "-Wl,--no-whole-archive",
         "-lstdc++", "-lm"])
    run([clang, "-O2", HERE / "OneLauncher.c", HERE / "LivePool.c", staging / "libvphone.so", "-Wl,-rpath,$ORIGIN",
         "-fuse-ld=lld", "-o", staging / "launcher"])
    shutil.rmtree(changed)
    for path in [*staging.glob("*.o"), *staging.glob("*.a")]:
        path.unlink()


def link(run, compiler, clang, work, library, modules, network):
    """Link work/app.o as a library that the launcher loads."""
    names = work / "names"
    names.write_text("{ global: main; swift_host_start; swift_host_settle; swift_host_note; local: *; };\n")
    try:
        run([clang, "-shared", "-fuse-ld=lld", "-o", work / "app", next(swift_folder(compiler).glob("*/swiftrt.o")), work / "app.o",
             *(part for part in modules if not str(part).startswith("-l")), library / "libvphone.so",
             *(["-Wl,--no-as-needed", "-lcurl"] if network else []), "-Wl,--as-needed", "-lstdc++", "-lm",
             "-Wl,-Bsymbolic", "-Wl,--no-undefined", "-Wl,--gc-sections", "-Wl,-z,nostart-stop-gc",
             f"-Wl,--version-script={names}", "-Wl,--undefined-version"])
    except ValueError as error:
        raise Unlinked(str(error)) from None
    names.unlink()
    (work / "app.o").unlink()
    (work / "launcher").symlink_to(library / "launcher")
