"""Leaves out the #Preview blocks that alone keep an app from compiling. Only a failed build comes here."""

import re
import subprocess

ERROR = re.compile(r"^(?:(?P<path>\S.*?):(?P<line>\d+):(?P<column>\d+): )?error: (?P<text>.*)$", re.M)
# The driver's own words for a compiler that found errors, or that crashed after it. The second build crashes too if that had another reason.
DRIVER = re.compile(r"\S+ command failed (?:with exit code 1\b|due to signal \d)|fatalError$")
# A #Preview at the top level, from its first character to its last token.
BLOCK = re.compile(r"^  \(macro_expansion_decl \S+ range=\[.*:(\d+):(\d+) - line:(\d+):(\d+)\][^\n]* \"Preview\"", re.M)
# The compiler doesn't list the previews inside these. Without the lines, everything between them is at the top level too.
CONDITION = re.compile(rb"^[ \t]*#(?:if|elseif|else|endif)\b[^\n]*", re.M)


def blocks(compiler, data, folder):
    """Where the compiler sees previews in a file, as pairs of offsets. None if it can't be parsed, as nothing then tells where a block ends."""
    copy = folder / "previews.swift"
    copy.write_bytes(CONDITION.sub(lambda line: b" " * len(line[0]), data))
    parsed = subprocess.run([compiler, "-frontend", "-dump-parse", "-parse-as-library", copy], capture_output=True, check=False)
    copy.unlink()
    if parsed.returncode:
        return None
    starts = [0, *(match.end() for match in re.finditer(b"\n", data))]
    found = []
    for match in BLOCK.finditer(parsed.stdout.decode(errors="replace")):
        line, column, last, end = map(int, match.groups())
        start, stop = starts[line - 1] + column - 1, starts[last - 1] + end
        if data[start:start + 8] != b"#Preview" or data[stop - 1:stop] not in (b"}", b")"):
            return None
        found.append((start, stop, starts))
    return found


def without(compiler, output, sources, rewritten, folder):
    """The sources without their broken previews, and what to say of each one. Two empty values if anything else is wrong too."""
    errors, texts, notes = {}, {}, []
    paths = {str(path): path for path in sources}
    for error in ERROR.finditer(output):
        if not error["path"] and DRIVER.match(error["text"]):
            continue
        if error["path"] not in paths:
            return {}, []
        errors.setdefault(error["path"], []).append((int(error["line"]), int(error["column"]), error["text"]))
    for name, found in errors.items():
        path = paths[name]
        data = rewritten[path].encode() if path in rewritten else path.read_bytes()
        previews = blocks(compiler, data, folder)
        if not previews:
            return {}, []
        first = {}
        for line, column, text in found:
            offset = previews[0][2][line - 1] + column - 1
            block = next(((start, stop) for start, stop, _ in previews if start <= offset < stop), None)
            if not block:
                return {}, []
            first.setdefault(block, f"{name}:{line}: {text}")
        for start, stop in first:
            data = data[:start] + re.sub(rb"[^\n]", b" ", data[start:stop]) + data[stop:]
        texts[path] = data.decode()
        notes += [f"#Preview left out: {first[block]}" for block in sorted(first)]
    return texts, notes
