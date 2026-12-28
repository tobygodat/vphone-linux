"""Check the stand-ins for MediaPlayer and Compression on Linux."""

import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed

TEXT = "".join(f"line {number * number} of the text, " for number in range(400))
APP = """import SwiftUI
import MediaPlayer
import Compression
struct Volume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { MPVolumeView(frame: .zero) }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
struct Root: View {
    @State private var player = MPMusicPlayerController.applicationMusicPlayer
    @State private var access = "asking"
    private func code(_ bytes: [UInt8], _ size: Int, _ algorithm: compression_algorithm = COMPRESSION_ZLIB, encode: Bool = false) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: size)
        let count = encode ? compression_encode_buffer(&out, size, bytes, bytes.count, nil, algorithm)
            : compression_decode_buffer(&out, size, bytes, bytes.count, nil, algorithm)
        return Array(out[..<count])
    }
    private var packed: [UInt8] { Array(Data(base64Encoded: "PACKED")!) }
    var body: some View { VStack {
        Text(verbatim: "read \\(code(packed, 100_000).count) \\(code(packed, 10).count)")
        Text(verbatim: "wrong \\(code([7, 7, 7], 100).count) \\(code(packed, 100, COMPRESSION_LZFSE).count)")
        Text(access)
        Text(verbatim: "volume \\(AVAudioSession.sharedInstance().outputVolume == 1) \\(player.playbackState == .stopped) \\(player.nowPlayingItem == nil)")
        Volume().frame(height: 40)
        Button("Ask") {
            let center = MPRemoteCommandCenter.shared()
            center.playCommand.addTarget { _ in .success }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Song"]
            MPMediaLibrary.requestAuthorization { access = $0 == .denied ? "denied" : "other" }
            let seen = AVAudioSession.sharedInstance().observe(\\.outputVolume, options: [.initial, .new]) { print("volume", $1.newValue ?? -1) }
            seen.invalidate()
            let text = Array(Data(base64Encoded: "PLAIN")!), small = code(text, text.count, encode: true)
            print("packed", Data(small).base64EncodedString())
        }
    } }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        for name in ("MediaPlayer", "Compression"):
            self.assertIn(name, needed(f"import {name}"))
            self.assertNotIn(name, needed(f"// {name}"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_packed_bytes_and_a_silent_player(self):
        from base64 import b64decode, b64encode

        packer = zlib.compressobj(9, zlib.DEFLATED, -15)
        packed = packer.compress(TEXT.encode()) + packer.flush()
        source = APP.replace("PACKED", b64encode(packed).decode()).replace("PLAIN", b64encode(TEXT.encode()).decode())
        steps = [["expect", f"read {len(TEXT)} 10"], ["expect", "wrong 0 0"], ["expect", "volume true true true"],
                 ["tap", "Ask"], ["eventually", "denied", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(source)
            (temp / "checks.json").write_text(json.dumps({"media": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--view", "Root", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
            logs = "".join(path.read_text(errors="replace") for path in (temp / "out").rglob("*.log")) if (temp / "out").exists() else ""
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        found = re.search(r"packed (\S+)", output + logs)
        self.assertIsNotNone(found, output + logs)
        small = b64decode(found[1])
        self.assertLess(len(small), len(TEXT) / 2)
        self.assertEqual(zlib.decompress(small, -15).decode(), TEXT)
        self.assertIn("volume 1.0", output + logs)
        for call in ("MPVolumeView", "MPRemoteCommandCenter", "MPNowPlayingInfoCenter", "Compression lzfse"):
            self.assertIn(f"{call}: ", output)


if __name__ == "__main__":
    unittest.main()
