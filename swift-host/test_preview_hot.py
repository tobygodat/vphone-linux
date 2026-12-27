"""Save edits while the live recorder runs, and read the result in a genuine browser."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

try:
    from playwright.sync_api import expect, sync_playwright
except ImportError:
    sync_playwright = None

HERE = Path(__file__).resolve().parent
SOURCE = """import SwiftUI

@main struct Notes: App { var body: some Scene { WindowGroup { Pad() } } }

struct Pad: View {
    @State private var count = 0
    @State private var note = ""
    private var heading: some View { Text("Notes") }
    var body: some View {
        heading
        TextField("Note", text: $note)
        Text("Count \\(count)")
        Button("Add") { count += 1 }
    }
}
"""


@unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
class HotPreviewTests(unittest.TestCase):
    def test_edits_keep_state_and_recording_until_a_restart_is_needed(self):
        with tempfile.TemporaryDirectory() as temp, sync_playwright() as api:
            source = Path(temp, "Notes.swift")
            source.write_text(SOURCE)
            env = dict(os.environ, XDG_CACHE_HOME=f"{temp}/cache", TMPDIR=temp)
            server = subprocess.Popen([HERE / "preview", "--live", "--hot", source], env=env, text=True,
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            self.addCleanup(server.stdout.close)
            self.addCleanup(server.wait, 10)
            self.addCleanup(server.terminate)
            browser = api.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page()
            page.goto(server.stdout.readline().strip())
            timing, message, picture = page.locator("#timing"), page.locator("#message"), page.locator("#picture")
            expect(picture).to_contain_text("Count 0")

            # Without a recording, a structural edit restarts the app by itself.
            source.write_text(SOURCE.replace("count = 0", "count = 5"))
            expect(picture).to_contain_text("Count 5")
            expect(timing).to_contain_text("Restarted")
            expect(message).to_contain_text("changed outside a function")

            page.get_by_role("button", name="Add", exact=True).click()
            page.get_by_label("Note", exact=True).fill("kept")
            edited = SOURCE.replace("count = 0", "count = 5").replace('Text("Notes")', 'Text("My notes").bold().padding()')
            source.write_text(edited)
            expect(picture).to_contain_text("My notes")
            expect(timing).to_contain_text("Patched")
            expect(picture).to_contain_text("Count 6")
            expect(page.get_by_label("Note", exact=True)).to_have_value("kept")

            source.write_text(edited.replace("My notes", "\\(missing)"))
            expect(timing).to_have_text("Build failed")
            expect(message).to_contain_text("cannot find 'missing' in scope. Fix it and save.")
            source.write_text(edited.replace("count += 1", "count += 10"))
            expect(timing).to_contain_text("Patched")
            page.get_by_role("button", name="Add", exact=True).click()
            expect(picture).to_contain_text("Count 16")
            page.locator("#picture text", has_text="Count 16").click()
            expect(page.locator("#count")).to_have_text("4")

            # A restart would drop the recording, so the tab keeps it for export.
            source.write_text(edited.replace("count = 5", "count = 7"))
            expect(timing).to_have_text("Restart needed")
            expect(page.locator("#problem")).to_contain_text("changed outside a function")
            with page.expect_download() as download:
                page.locator("#export").click()
            self.assertEqual(list(json.loads(Path(download.value.path()).read_text()).values()),
                             [[["tap", "Add"], ["enter", "Note", "kept"], ["tap", "Add"], ["expect", "Count 16"]]])
            page.locator("#reset").click()
            expect(picture).to_contain_text("Count 7")

            # A new session after a patch starts from the patched source.
            source.write_text(edited.replace("count = 5", "count = 7").replace("My notes", "Second patch"))
            expect(picture).to_contain_text("Second patch")
            page.locator("#stop").click()
            page.locator("#reset").click()
            expect(picture).to_contain_text("Second patch")
            browser.close()

    def test_hot_requires_live(self):
        done = subprocess.run([HERE / "preview", "--hot"], capture_output=True, text=True)
        self.assertEqual(done.returncode, 2)
        self.assertIn("--hot requires --live", done.stderr)


if __name__ == "__main__":
    unittest.main()
