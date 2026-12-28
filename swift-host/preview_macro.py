#!/usr/bin/env python3
"""Swift compiler plugin protocol v7: type-checked previews declare no runtime code."""

import json
import sys


def respond(message):
    if "getCapability" in message:
        return {"getCapabilityResult": {"capability": {"protocolVersion": 7}}}
    if attached := message.get("expandAttachedMacro"):
        macro = attached["macro"]
        if (macro["moduleName"], macro["typeName"], attached["macroRole"]) != ("VPhonePreviews", "Previewable", "peer"):
            raise ValueError("Unsupported Swift macro request")
        return {"expandMacroResult": {"expandedSource": "", "diagnostics": []}}
    request = message["expandFreestandingMacro"]
    macro = request["macro"]
    if (macro["moduleName"], macro["typeName"], macro["name"], request["macroRole"]) != (
        "VPhonePreviews", "Preview", "Preview", "declaration"
    ):
        raise ValueError("Unsupported Swift macro request")
    expansion = '#error("Use #Preview at file scope.")' if request["lexicalContext"] else ""
    return {"expandFreestandingMacroResult": {"expandedSource": expansion, "diagnostics": []}}


if __name__ == "__main__":
    while size := int.from_bytes(sys.stdin.buffer.read(8), "little"):
        request = json.loads(sys.stdin.buffer.read(size))
        response = json.dumps(respond(request)).encode()
        sys.stdout.buffer.write(len(response).to_bytes(8, "little") + response)
        sys.stdout.buffer.flush()
