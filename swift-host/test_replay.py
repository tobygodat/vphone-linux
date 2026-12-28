import base64
import json
import os
import shutil
import subprocess
import tempfile
import unittest
import zlib
from pathlib import Path

from render import render

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    sync_playwright = None

REPLAY = Path(__file__).with_name("replay")
ATTACK = '</script><img src="https://example.invalid/x" onerror="alert(1)"><script>'


def frame(step, title):
    return {"step": step, "tree": [{"kind": "text", "title": title}]}


def phone_data(payload):
    return json.loads(zlib.decompress(base64.b64decode(payload["phone"])))


class ReplayTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.host = self.root / "swift-host"
        self.output = self.root / "replay.html"
        self.results = []

    def record(self, error=None, *, crash=False):
        number = f"{len(self.results) + 1:04d}"
        worker = self.host / number
        worker.mkdir(parents=True)
        result = {
            "name": "same name",
            "directory": number,
            "ok": error is None,
            "steps": [["tap", "Save"], ["expect", "Saved"], ["absent", "Draft"]],
        }
        self.results.append(result)
        if error:
            result["error"] = error
        if not crash:
            result.update(completed=1 if error else 3, frames=["000.svg", "001.svg"])
            trace = {
                "completed": result["completed"],
                "frames": [frame(0, "Draft"), frame(1, "Still pending" if error else "Saved")],
            }
            if error:
                result["failed_step"] = 2
                trace["failure"] = error
            (worker / "trace.json").write_text(json.dumps(trace))
        return worker

    def generate(self, *options, status=0, direct=False):
        failed = sum(not x["ok"] for x in self.results)
        report = {
            "ok": not failed,
            "failed": failed,
            "scenarios": len(self.results),
            "results": self.results,
            "output": "/unrelated/private",
        }
        (self.host / "report.json").write_text(json.dumps(report))
        args = [self.host, "--output", self.output] if direct else [self.root]
        result = subprocess.run([REPLAY, *args, *options], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, status, result.stderr)
        if status:
            self.assertNotIn("Traceback", result.stderr)
            return None
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o600)
        page = self.output.read_text()
        self.assertNotIn("/unrelated/private", page)
        self.assertNotIn(ATTACK, page)
        return json.loads(page.split('type="application/json">')[1].split("</script>")[0])

    def test_select_one_position_not_a_name_or_suite_verdict(self):
        self.record()
        self.results[0]["name"] = "private sibling"
        self.record("Expected Saved")
        self.record()
        self.record("exit", crash=True).joinpath("app.log").write_bytes(b"secret prefix" + b"x" * 4096)
        self.results[1]["steps"][0][1] = 'Save ]}, "results": [\n🌱'
        for choice, index in (("first-failure", 2), ("0003", 3), ("4", 4)):
            with self.subTest(choice=choice):
                payload = self.generate("--run", choice, direct=index == 3)
                self.assertEqual(payload["selection"], {"index": index, "total": 4})
                self.assertEqual(payload["runs"], [0])
                self.assertEqual(payload["failed"], int(index != 3))
                (case,) = payload["cases"]
                result = self.results[index - 1]
                for key in ("name", "ok", "steps", "error", "completed", "failed_step"):
                    self.assertEqual(case.get(key), result.get(key))
                self.assertNotIn("private sibling", self.output.read_text())
                if index == 4:
                    self.assertEqual(case["log"], "x" * 4096)
                    self.assertFalse(payload["images"])
                else:
                    tree = frame(1, "Still pending" if index == 2 else "Saved")["tree"]
                    self.assertEqual(base64.b64decode(payload["images"][1]).decode(), render(tree))
                    phone = phone_data(payload)
                    self.assertEqual(base64.b64decode(phone["images"][1]).decode(), render(tree, phone=True))
                self.output.unlink()

    def test_every_step_of_a_run_can_be_replayed(self):
        """A scrolled list, and one step of each kind that a check can have."""
        from runpy import run_path

        arity, known = (run_path(str(REPLAY.with_name(name)))["ARITY"] for name in ("run", "replay"))
        self.assertEqual({key: count for key, count in known.items() if key != "maestro"}, arity)
        steps = [["swipe", "Row 1", "left"], ["move", "Row 1", "Row 2"], ["scroll", "300"], ["scroll", "Row 9"], ["did", "openURL", "x"]]
        worker = self.record()
        rows = [{"kind": "skip", "length": 300}, {"kind": "text", "title": "Row 9"}, {"kind": "skip", "length": 90.5}]
        tree = [{"kind": "column", "ordered": True, "list": True, "listStyle": "plain", "offset": [0, 300],
                 "alignment": ["leading", "center"], "children": rows}]
        self.results[0].update(steps=steps, completed=5, frames=[f"{n:03}.svg" for n in range(5)])
        (worker / "trace.json").write_text(json.dumps({"completed": 5, "frames": [{"step": n, "tree": tree} for n in range(5)]}))
        payload = self.generate()
        self.assertEqual(payload["cases"][0]["steps"], steps)
        self.assertEqual([frame["step"] for frame in payload["cases"][0]["frames"]], list(range(5)))
        self.assertTrue(phone_data(payload))
        page = self.output.read_text()
        for op in arity:
            self.assertRegex(page, rf"[{{ ]{op}: \"")

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_replay_describes_a_slide_a_step_and_a_date(self):
        worker = self.record()
        steps = [["slide", "Volume", "0.6"], ["adjust", "Guests", "up"], ["pick", "Day", "2026-09-25"]]
        self.results[0].update(steps=steps, frames=[f"{n:03}.svg" for n in range(4)])
        (worker / "trace.json").write_text(json.dumps({"completed": 3, "frames": [frame(n, str(n)) for n in range(4)]}))
        self.generate()
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page(offline=True)
            page.goto(self.output.as_uri())
            self.assertEqual(page.locator("ol button span").all_text_contents(), [
                "Launch", "Slide Volume to 0.6", "Adjust Guests up", "Set Day to 2026-09-25",
            ])
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_replay_describes_taps_a_press_and_drags(self):
        worker = self.record()
        steps = [["taps", "Map", "2"], ["press", "Map", "0.8"], ["drag", "Map", "-60 20"], ["drag", "Map", "0 40 0.5"]]
        self.results[0].update(steps=steps, completed=4, frames=[f"{n:03}.svg" for n in range(5)])
        (worker / "trace.json").write_text(json.dumps({"completed": 4, "frames": [frame(n, str(n)) for n in range(5)]}))
        self.generate()
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page(offline=True)
            page.goto(self.output.as_uri())
            self.assertEqual(page.locator("ol button span").all_text_contents(), [
                "Launch", "Tap Map 2 times", "Press Map for 0.8 s", "Drag Map by (-60, 20) points",
                "Drag Map by (0, 40) points after holding for 0.5 s",
            ])
            browser.close()

    def test_selection_requires_a_match_and_a_complete_report(self):
        self.record()
        for choice in ("0", "-1", "1.5", "2", "10001", "first-failure"):
            self.generate("--run", choice, status=2)
        self.record()
        self.results[1]["directory"] = "../private"
        self.generate("--run", "1", status=2)
        self.results[1]["directory"] = "0002"
        self.generate("--run", "1", status=0)
        self.output.unlink()
        report = self.host / "report.json"
        data = report.read_text()
        for broken in (
            data[:-1],
            data + " x",
            data.replace('"failed": 0', '"failed": 1'),
            data.replace('"scenarios": 2', '"scenarios": 1'),
            data.replace('"results":', '"results": [], "results":'),
            data.replace('"0002"', '"0002", "ok": true'),
            data.replace('"0002"', '"0002", "extra": NaN'),
            data.replace('"results": [', '"results": [null,'),
            data.replace('"results": [', '"results": [["fake"],'),
            json.dumps({"results": [json.loads(data)], "ok": True, "failed": 0, "scenarios": 1}),
        ):
            with self.subTest(broken=broken):
                report.write_text(broken)
                result = subprocess.run([REPLAY, self.root, "--run", "1"], capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertNotIn(b"Traceback", result.stderr)
                self.assertFalse(self.output.exists())

    def test_selection_never_follows_links_or_borrows_a_trace(self):
        one = self.record()
        two = self.record()
        (two / "trace.json").unlink()
        (two / "trace.json").symlink_to(one / "trace.json")
        payload = self.generate("--run", "2")
        self.assertIn("warning", payload["cases"][0])
        self.assertFalse(payload["images"])
        self.assertFalse(payload["phone"])
        self.output.unlink()
        target = self.root / "other"
        target.write_text("do not overwrite")
        self.output.symlink_to(target)
        self.generate("--run", "1", status=2)
        self.assertEqual(target.read_text(), "do not overwrite")

    def test_unique_evidence_per_repeat_and_shared_images(self):
        for _ in range(64):
            self.record()
            self.record("Expected Saved")
        payload = self.generate(direct=True)
        self.assertEqual(payload["runs"], [0, 1] * 64)
        self.assertEqual(len(payload["cases"]), 2)
        self.assertEqual(len(payload["images"]), 3)
        self.assertEqual(len(phone_data(payload)["images"]), 3)
        self.assertEqual(payload["cases"][1]["text"], ["Still pending"])
        self.assertLess(self.output.stat().st_size - len(payload["font"]), 32 * 1024)
        self.assertLess(len(payload["font"]), 64 * 1024)
        self.generate(status=2)

    def test_layout_hints_survive_semantically_identical_screens(self):
        worker = self.record()
        trace = json.loads((worker / "trace.json").read_text())
        plain = {"kind": "field", "title": "Name", "value": "Mira"}
        rounded = dict(plain, textFieldStyle="roundedBorder")
        for capture, node in zip(trace["frames"], [plain, rounded]):
            capture["tree"] = [node]
        (worker / "trace.json").write_text(json.dumps(trace))
        payload = self.generate()
        self.assertEqual(len(payload["images"]), 1)
        phone = phone_data(payload)
        self.assertEqual(phone["frames"]["0"], [0, 1])
        for svg, node in zip(phone["images"], [plain, rounded]):
            self.assertEqual(base64.b64decode(svg).decode(), render([node], phone=True))

    def test_navigation_requires_a_marked_bar_not_a_button_name(self):
        row = {
            "kind": "row",
            "gap": 14,
            "children": [
                {"kind": "button", "title": "Back", "identifier": "vphone.back"},
                {"kind": "text", "title": "Library"},
                {"kind": "spacer"},
            ],
        }
        column = {"kind": "column", "alignment": "leading", "gap": 18}
        body = dict(column, children=[{"kind": "button", "title": "Borrow"}])
        old = dict(column, children=[row, body])
        new = dict(column, navigationBar="large", children=[row, dict(body, navigationList=True)])
        for stack in (new, dict(new, navigationBar="unknown"), dict(new, children=[body])):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            trace["frames"][0]["tree"] = [old]
            trace["frames"][1]["tree"] = [stack]
            path.write_text(json.dumps(trace))
        payload = self.generate()
        self.assertTrue(all(len(case["frames"]) == 2 for case in payload["cases"]))
        phone = phone_data(payload)
        self.assertEqual(phone["frames"], {"0": [0, 1]})
        legacy, current = [base64.b64decode(image).decode() for image in phone["images"]]
        self.assertNotIn("<path", legacy)
        self.assertIn("<path", current)
        self.assertEqual(current, render([new], phone=True))

    def test_list_disclosure_needs_a_boolean_link_marker_on_a_button(self):
        column = {"kind": "column", "gap": 8, "alignment": "leading"}
        bar = {"kind": "row", "gap": 14, "children": [{"kind": "text", "title": "Index"}, {"kind": "spacer"}]}
        button = {"kind": "button", "title": "Read"}

        def stack(item):
            body = dict(column, children=[item], navigationList=True)
            return [dict(column, navigationBar="large", children=[bar, body])]

        for marker in (
            {"navigationLink": True},
            {"navigationLink": 1},
            {"navigationLink": True, "kind": "text"},
        ):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            trace["frames"][0]["tree"] = stack(button)
            trace["frames"][1]["tree"] = stack(button | marker)
            path.write_text(json.dumps(trace))
        payload = self.generate()
        self.assertTrue(all(len(case["frames"]) == 2 for case in payload["cases"]))
        self.assertTrue(payload["phone"])
        phone = phone_data(payload)
        self.assertEqual(phone["frames"], {"0": [0, 1]})
        old, new = [base64.b64decode(image).decode() for image in phone["images"]]
        self.assertNotIn("<path", old)
        self.assertIn("<path", new)

    def test_phone_rejects_unknown_or_excessive_data_without_losing_semantic(self):
        self.record()
        for extra in (
            {"maxWidth": ["infinity"]},
            {"textFieldStyle": "unknown"},
            {"navigationList": "true"},
            {"navigationBar": "inline"},
            {"springs": [{"h": 1}]},
            {"children": [{"kind": "text", "title": "hidden"}]},
            {"title": "a" * 65536},
        ):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            trace["frames"][0]["tree"][0].update(extra)
            path.write_text(json.dumps(trace))
        payload = self.generate()
        self.assertEqual(list(phone_data(payload)["frames"]), ["0"])
        self.assertTrue(all(len(c["frames"]) == 2 for c in payload["cases"]))

    def test_phone_preserves_borders_and_height_limits(self):
        border = {"border": "green", "borderWidth": 2}
        height = {"maxWidth": "infinity", "maxHeight": 12.5}
        trees = []
        for hints in (border, height, border | height):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            column = {"kind": "column", "alignment": "center", "gap": 8, **hints}
            tree = [dict(column, children=trace["frames"][1]["tree"])]
            trace["frames"][1]["tree"] = tree
            path.write_text(json.dumps(trace))
            trees.append(tree)
        for options, expected in (((), trees), (("--run", "3"), trees[-1:])):
            payload = self.generate(*options)
            self.assertTrue(payload["phone"])
            phone = phone_data(payload)
            for i, tree in enumerate(expected):
                image = phone["frames"][str(i)][1]
                self.assertEqual(base64.b64decode(phone["images"][image]).decode(), render(tree, phone=True))
            self.output.unlink()

    def test_invalid_borders_and_heights_keep_only_semantic_frames(self):
        self.record()
        invalid = (True, -1, 100001, float("nan"), float("inf"), "infinity", None, [])
        for hints in (
            {"border": "green"},
            {"borderWidth": 2},
            {"border": ATTACK, "borderWidth": 1},
            {"border": [], "borderWidth": 1},
            *({"border": "green", "borderWidth": value} for value in invalid),
            *({"maxHeight": value} for value in invalid),
        ):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            trace["frames"][0]["tree"][0].update(hints)
            path.write_text(json.dumps(trace))
        payload = self.generate()
        self.assertEqual(list(phone_data(payload)["frames"]), ["0"])
        for case in payload["cases"][1:]:
            self.assertEqual(case["frames"], payload["cases"][0]["frames"])

    def test_wrapping_cannot_crowd_out_the_original_replay(self):
        for i in range(8):
            path = self.record() / "trace.json"
            trace = json.loads(path.read_text())
            trace["frames"][1]["tree"] = [{"kind": "text", "padding": 200, "title": f"{i}" + "W" * 32000}]
            path.write_text(json.dumps(trace))
        payload = self.generate()
        self.assertIsNone(payload["phone"])
        self.assertEqual(len(payload["images"]), 9)
        self.assertTrue(all("warning" not in c for c in payload["cases"]))

    def test_markup_is_data_and_only_known_evidence_is_read(self):
        worker = self.record(ATTACK)
        self.results[0]["name"] = ATTACK
        trace = json.loads((worker / "trace.json").read_text())
        trace["frames"][1] = frame(1, ATTACK)
        (worker / "trace.json").write_text(json.dumps(trace))
        (worker / "001.svg").write_text("<svg onload='evil()'/>")
        (worker / "app.log").write_text("unrelated")
        (worker / "source.swift").write_text("unrelated")
        payload = self.generate()
        self.assertNotIn("unrelated", self.output.read_text())
        self.assertEqual(payload["cases"][0]["name"], ATTACK)
        svg = base64.b64decode(payload["images"][1]).decode()
        self.assertEqual(svg, render(frame(1, ATTACK)["tree"]))
        self.assertNotIn("<script", svg)
        phone = phone_data(payload)
        svg = base64.b64decode(phone["images"][1]).decode()
        self.assertEqual(svg, render(frame(1, ATTACK)["tree"], phone=True))
        self.assertNotIn("<script", svg)

    def test_partial_and_invalid_trace(self):
        for value in ("{", "[]", '{"frames":null}', '{"completed":3,"frames":[{"step":0,"tree":[{}]}]}'):
            (self.record() / "trace.json").write_text(value)
        worker = self.record("Expected Saved")
        trace = json.loads((worker / "trace.json").read_text())
        trace["frames"].pop()
        (worker / "trace.json").write_text(json.dumps(trace))
        payload = self.generate()
        self.assertFalse(payload["phone"])
        cases = payload["cases"]
        self.assertTrue(all("warning" in case for case in cases))
        self.assertNotIn("text", cases[-1])
        self.assertEqual([f["step"] for f in cases[-1]["frames"]], [0])
        self.assertEqual(cases[-1]["missing"], [1])

    def test_no_symlinks_hardlinks_or_special_files(self):
        target = self.root / "private"
        target.write_text("unrelated")
        worker = self.record("exit", crash=True)
        (worker / "app.log").symlink_to(target)
        os.link(target, self.record("exit", crash=True) / "app.log")
        os.mkfifo(self.record("exit", crash=True) / "app.log")
        worker = self.record("exit", crash=True)
        worker.rmdir()
        worker.symlink_to(self.root)
        (self.root / "app.log").write_text("unrelated")
        cases = self.generate()["cases"]
        self.assertEqual([case["log"] for case in cases], [""])

    def test_oversized_or_missing_trace_and_bounded_log(self):
        with (self.record() / "trace.json").open("wb") as file:
            file.truncate(2**24)
        (self.record() / "trace.json").unlink()
        (self.record("exit", crash=True) / "app.log").write_bytes(b"ignore" + b"." * 4096 + ATTACK.encode())
        missing, crash = self.generate()["cases"]
        self.assertIn("warning", missing)
        self.assertTrue(crash["log"].endswith(ATTACK))
        self.assertEqual(len(crash["log"]), 4096)

    def test_bad_index_and_outcome_fail_closed(self):
        self.record()
        for key, value in (("directory", "../private"), ("steps", [[]]), ("ok", "yes"), ("completed", 0)):
            original = self.results[0][key]
            self.results[0][key] = value
            self.generate(status=2)
            self.results[0][key] = original
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "requires Playwright and Chromium")
    def test_offline_navigation(self):
        self.record()
        injected = self.record(ATTACK) / "trace.json"
        trace = json.loads(injected.read_text())
        trace["frames"][-1]["tree"].append({"kind": "field", "title": "Name", "value": ATTACK})
        injected.write_text(json.dumps(trace))
        (self.record("exit", crash=True) / "app.log").write_text(ATTACK)
        bad = self.record() / "trace.json"
        trace = json.loads(bad.read_text())
        trace["frames"][-1]["tree"] = [{"kind": "unknown"}]
        bad.write_text(json.dumps(trace))
        self.generate()
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=shutil.which("chromium"))
            page = browser.new_page(offline=True)
            requests = []
            page.on("request", lambda req: requests.append(req.url))
            page.on("pageerror", lambda error: self.fail(str(error)))
            page.goto(self.output.as_uri())
            phone = page.get_by_role("checkbox", name="Phone layout")
            phone.wait_for()
            self.assertTrue(phone.is_checked())
            self.assertEqual(page.locator("h2").inner_text(), "Step 2 failed")
            self.assertIn("Still pending", page.locator("#message").inner_text())
            screen = page.locator("img")
            screen.evaluate("img => img.decode()")
            self.assertEqual(page.locator("script").count(), 1)
            self.assertEqual(screen.count(), 1)
            self.assertGreater(screen.evaluate("img => img.naturalWidth"), 0)
            self.assertEqual(screen.evaluate("img => img.naturalWidth"), 402)
            self.assertIn("Not run", page.locator("ol button:disabled").inner_text())
            page.click("#before")
            self.assertEqual(page.locator("#caption").inner_text(), "Launch screen")
            phone.press("Space")
            self.assertEqual(
                screen.evaluate("async img => {await img.decode(); return img.naturalWidth}"), 390
            )
            self.assertEqual(page.locator("#caption").inner_text(), "Launch screen")
            self.assertEqual(page.locator("#before").get_attribute("aria-pressed"), "true")
            page.click("#after")
            self.assertIn("step 1", page.locator("#caption").inner_text())
            page.click("#previous")
            self.assertEqual(page.locator("#position").inner_text(), "Step 1 of 3")
            page.select_option("#run", index=0)
            self.assertEqual(page.locator("h2").inner_text(), "All 3 steps passed")
            self.assertFalse(phone.is_checked())
            phone.check()
            page.select_option("#run", index=2)
            self.assertTrue(screen.is_hidden())
            self.assertIsNone(screen.get_attribute("src"))
            self.assertIn(ATTACK, page.locator("#message").inner_text())
            page.select_option("#run", index=3)
            self.assertTrue(phone.is_hidden())
            self.assertTrue(screen.is_hidden())
            self.assertIn("Incomplete trace", page.locator("#message").inner_text())
            self.assertIn("Phone layout", page.locator("#layoutNote").inner_text())
            page.click("ol li:first-child button")
            self.assertEqual(
                screen.evaluate("async img => {await img.decode(); return img.naturalWidth}"), 390
            )
            page.select_option("#run", index=1)
            self.assertTrue(phone.is_checked())
            self.assertEqual(requests, [self.output.as_uri()])
            page.add_init_script("window.DecompressionStream = undefined")
            page.reload()
            self.assertIn("browser", page.locator("#layoutNote").inner_text())
            self.assertEqual(
                screen.evaluate("async img => {await img.decode(); return img.naturalWidth}"), 390
            )
            self.assertEqual(page.locator("h2").inner_text(), "Step 2 failed")
            browser.close()


if __name__ == "__main__":
    unittest.main()
