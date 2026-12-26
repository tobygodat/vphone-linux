"""Link Drip's one non-PIC ARMv6 object for touchHLE, without an SDK."""

import plistlib
import sys
from pathlib import Path
from struct import pack, pack_into, unpack_from

PAGE = 4096
SEGMENT = "<II16s8I"
SECTION = "<16s16s9I"
MACH_ARMV6 = (0xFEEDFACE, 12, 6)
LOCAL_POINTER, EXTERNAL_POINTER, ARM_BRANCH24 = 0x04, 0x0C, 0x5D
LDR_PC_FROM_NEXT_WORD = 0xE51FF004
LC_SEGMENT, LC_SYMTAB, LC_UNIXTHREAD, LC_DYSYMTAB = 1, 2, 5, 11
LC_LOAD_DYLIB, LC_LOAD_DYLINKER, LC_VERSION_MIN_IPHONEOS = 12, 14, 37


def words(*values):
    return pack(f"<{len(values)}I", *values)


def load_library(path):
    name = path + bytes(4 - len(path) % 4)
    return words(LC_LOAD_DYLIB, 24 + len(name), 24, 0, 0, 0) + name


def segment_command(name, start, size, protection, headers=b""):
    vmsize = size + (-size % PAGE)
    layout = PAGE + start, vmsize, start, size
    attrs = protection, protection, len(headers) // 68, 0
    return pack(SEGMENT, LC_SEGMENT, 56 + len(headers), name, *layout, *attrs) + headers


def link(obj):
    magic, cpu, subtype, kind, count = unpack_from("<5I", obj)
    if (magic, cpu, subtype) != MACH_ARMV6 or kind != 1:
        raise ValueError("expected an ARMv6 Mach-O object")
    sections = []
    symtab = None
    pos = 28
    for _ in range(count):
        cmd, length = unpack_from("<II", obj, pos)
        if cmd == LC_SEGMENT:
            nsects = unpack_from(SEGMENT, obj, pos)[-2]
            sections = [unpack_from(SECTION, obj, pos + 56 + i * 68) for i in range(nsects)]
        if cmd == LC_SYMTAB:
            symtab = unpack_from("<4I", obj, pos + 8)
        pos += length
    if not sections or not symtab:
        raise ValueError("missing object sections or symbols")
    symoff, nsyms, stroff, strsize = symtab

    image = bytearray(PAGE)
    commands = [pack(SEGMENT, LC_SEGMENT, 56, b"__PAGEZERO", 0, PAGE, 0, 0, 0, 0, 0, 0)]
    offsets = {}
    for segment, protection in [(b"__TEXT", 5), (b"__DATA", 3)]:
        start = 0 if segment == b"__TEXT" else len(image)
        headers = bytearray()
        for i, section in enumerate(sections, 1):
            name, seg, _, size, src, power, _, _, flags, _, _ = section
            if seg.rstrip(b"\0") != segment:
                continue
            image += bytes(-len(image) % (1 << power))
            dst = len(image)
            offsets[i] = dst
            if flags & 255 == 1:
                image += bytes(size)
                flags &= ~255
            else:
                image += obj[src : src + size]
            headers += pack(SECTION, name, seg, PAGE + dst, size, dst, power, 0, 0, flags, 0, 0)
        if segment == b"__TEXT":
            image += bytes(-len(image) % 4)
            stubs = len(image)
            image += bytes(nsyms * 8)
        image += bytes(-len(image) % PAGE)
        commands.append(segment_command(segment, start, len(image) - start, protection, headers))

    entry = None
    imports = {}
    targets = {}
    symbols = bytearray()
    for i in range(nsyms):
        idx, kind, sect, _, value = unpack_from("<IBBHI", obj, symoff + i * 12)
        if kind == 1:
            imports[i] = len(imports)
            symbols += pack("<IBBHI", idx, kind, 0, 0, 0)
        elif sect:
            targets[i] = offsets[sect] + value - sections[sect - 1][2]
            if obj[stroff + idx : stroff + idx + 6] == b"_main\0":
                entry = PAGE + targets[i]
    if not entry:
        raise ValueError("missing _main entry point")

    external = bytearray()
    for i, section in enumerate(sections, 1):
        relocs, count = section[6:8]
        for j in range(count):
            delta, bits = unpack_from("<II", obj, relocs + j * 8)
            index, kind = bits & 0xFFFFFF, bits >> 24
            dst = offsets[i] + delta
            (value,) = unpack_from("<I", image, dst)
            if kind == LOCAL_POINTER:
                value += PAGE + offsets[index] - sections[index - 1][2]
            elif kind == EXTERNAL_POINTER:
                external += words(PAGE + dst, EXTERNAL_POINTER << 24 | imports[index])
            elif kind == ARM_BRANCH24:
                if index not in targets:
                    stub = stubs + imports[index] * 8
                    targets[index] = stub
                    pack_into("<I", image, stub, LDR_PC_FROM_NEXT_WORD)
                    external += words(PAGE + stub + 4, EXTERNAL_POINTER << 24 | imports[index])
                value = (value & 0xFF000000) | (((targets[index] - dst - 8) // 4) & 0xFFFFFF)
            else:
                raise ValueError(f"unsupported ARM relocation: {kind:#x}")
            pack_into("<I", image, dst, value)

    linkedit = len(image)
    image += external + symbols + obj[stroff : stroff + strsize]
    commands += [
        segment_command(b"__LINKEDIT", linkedit, len(image) - linkedit, 1),
        words(LC_SYMTAB, 24, linkedit + len(external), len(imports), len(image) - strsize, strsize),
        words(LC_DYSYMTAB, 80, 0, 0, 0, 0, 0, len(imports), *([0] * 8), linkedit, len(external) // 8, 0, 0),
        words(LC_UNIXTHREAD, 84, 1, 17, *([0] * 15), entry, 0),
        words(LC_VERSION_MIN_IPHONEOS, 16, 0x30100, 0),
        words(LC_LOAD_DYLINKER, 28, 12) + pack("16s", b"/usr/lib/dyld"),
        load_library(b"/usr/lib/libobjc.A.dylib"),
        load_library(b"/System/Library/Frameworks/Foundation.framework/Foundation"),
        load_library(b"/System/Library/Frameworks/UIKit.framework/UIKit"),
    ]
    header = b"".join(commands)
    if len(header) + 28 > PAGE:
        raise ValueError("load commands overflow")
    image[: 28 + len(header)] = words(*MACH_ARMV6, 2, len(commands), len(header), 4) + header
    return image


if __name__ == "__main__":
    binary = link(Path(sys.argv[1]).read_bytes())
    app = Path(sys.argv[2])
    app.mkdir(exist_ok=True)
    (app / "Drip").write_bytes(binary)
    (app / "Info.plist").write_bytes(
        plistlib.dumps(
            {
                "CFBundleName": "Drip",
                "CFBundleDisplayName": "Drip",
                "CFBundleIdentifier": "org.example.drip",
                "CFBundleExecutable": "Drip",
                "CFBundleVersion": "1",
                "CFBundlePackageType": "APPL",
                "MinimumOSVersion": "3.1",
                "UIStatusBarHidden": True,
            }
        )
    )
