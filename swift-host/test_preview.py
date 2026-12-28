"""Test the loopback API and, with Playwright and Chromium, the browser-to-runner workflow."""

import http.client
import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

try:
    from playwright.sync_api import expect, sync_playwright
except ImportError:
    sync_playwright = None


HERE = Path(__file__).resolve().parent
MARKET = HERE / "examples" / "Market.swift"
NOTEBOOK = [HERE / "examples" / "Notebook.swift", "--view", "Notebook"]
PRESS = HERE / "fixtures" / "Press.swift"
PROJECT = HERE.parent / "tests/fixtures/SwiftProject"
BUNDLE = "Lap Book.xcodeproj"
PRINT = [["enterEnabled", "Title", "Dune"], ["tap", "Print proof"], ["expect", "Queued"]]
WAIT = ["eventually", "Printed", "2000"]
CHECKOUT = [
    ["tap", "more"],
    ["tap", "delivery"],
    ["enter", "First name", "Mara"],
    ["expect", "$54"],
    ["value", "delivery", "on"],
    ["tap", "Place order"],
    ["expect", "For Mara"],
]


class PreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))
        cls.origin = cls.serve()

    @classmethod
    def serve(cls, *args):
        server = subprocess.Popen([HERE / "preview", *args], env=cls.env, text=True, stdout=subprocess.PIPE)
        cls.addClassCleanup(server.stdout.close)
        cls.addClassCleanup(server.wait, 10)
        cls.addClassCleanup(server.terminate)
        url = server.stdout.readline().strip()
        if not url.startswith("http://127.0.0.1:"):
            raise RuntimeError("Expected a private preview URL")
        return url.rstrip("/")

    def request(self, status, steps=None, path="/frame", **headers):
        conn = http.client.HTTPConnection(self.origin.removeprefix("http://"), timeout=10)
        self.addCleanup(conn.close)
        if steps is None:
            conn.request("GET", path, headers=headers)
        else:
            fields = {"Origin": self.origin, "Content-Type": "application/json", **headers}
            conn.request("POST", path, body=json.dumps(steps), headers=fields)
        response = conn.getresponse()
        self.assertEqual(response.status, status)
        self.assertIsNone(response.getheader("Access-Control-Allow-Origin"))
        return response.read()

    def test_private_routes(self):
        self.request(200, path="/")
        self.request(404, path="/changes")
        self.request(404, path="/../Host.swift")
        self.request(403, path="/", Host="example.org")
        self.request(403, [], Host="example.org")
        self.request(403, [], Origin="null")
        self.request(403, [], Origin="https://example.org")
        self.request(403, [], **{"Sec-Fetch-Site": "cross-site"})
        self.request(403, [], **{"Content-Type": "text/plain"})
        self.request(404, [], path="/run")

    def test_only_bounded_step_arrays(self):
        for steps in [
            {"sources": ["other.swift"]},
            [["tap"]],
            [["enter", "First name", 1]],
            [["exec", "anything"]],
            [["expect", "\ud800"]],
            [["tap", "delivery"]] * 129,
        ]:
            self.request(400, steps)
        self.request(413, [["enter", "First name", "x" * 32768]])
        for limit in [1, "", "-1", "0", "01", "1.0", "1e2", "１", "60001"]:
            self.request(400, [["eventually", "$24", limit]])
        self.request(200, [["eventually", "$24", "60000"]])

    def test_wait_and_enabled_field(self):
        self.origin = self.serve(PRESS)
        self.assertIn(b"found 2", self.request(422, [["enter", "Title", "Dune"]]))
        immediate = json.loads(self.request(422, PRINT + [["expect", "Printed"]]))
        self.assertEqual(immediate["failed"], 4)
        self.assertIn("Queued", immediate["svg"])
        expired = json.loads(self.request(422, PRINT + [["eventually", "Printed", "20"]]))
        self.assertEqual(expired["failed"], 4)
        self.assertIn("20 ms", expired["error"])
        self.assertIn("Queued", expired["svg"])
        printed = json.loads(self.request(200, PRINT + [WAIT]))
        self.assertGreaterEqual(printed["waited"]["4"], 450)
        self.assertIn("Printed", printed["svg"])
        self.assertEqual([i["value"] for i in printed["items"] if i["kind"] == "field"], ["Dune", "Dune"])
        self.assertIn(
            b"Draft", self.request(200, PRINT + [WAIT, ["tap", "Reset press"], ["expect", "Draft"]])
        )

    def test_swift_frames_are_independent(self):
        first = json.loads(self.request(200, path="/initial"))
        self.assertIn("$24", first["svg"])
        self.assertIn(b"disabled", self.request(422, [["tap", "less"]]))
        steps = [["tap", "more"], ["tap", "delivery"], ["expect", "$54"]]
        self.assertIn("$54", json.loads(self.request(200, steps))["svg"])
        self.assertIn(b"Step 1", self.request(422, [["expect", "$54"]]))
        self.assertEqual(first, json.loads(self.request(200, [])))

    def test_phone_layout_fits_long_content_without_changing_checks(self):
        name = "Alexandra James-Wiśniewska & Co. <North>" * 9
        steps = [["enter", "First name", name], ["tap", "Place order"], ["expect", "For " + name]]
        result = json.loads(self.request(200, steps))
        semantic = ET.fromstring(result["svg"])
        phone = ET.fromstring(result["phone"])
        self.assertEqual(semantic.get("width"), "390")
        self.assertEqual(phone.get("width"), "402")
        self.assertEqual(phone.get("height"), "874")
        labels = phone.findall(".//{*}text")
        drawn, titles = ["".join(t.itertext()) for t in labels], [i["title"] for i in result["items"]]
        long = titles.index("For " + name)
        self.assertEqual(drawn[:long] + drawn[long + 1:], titles[:long] + titles[long + 1:])
        self.assertTrue(drawn[long].startswith("For Alexandra") and drawn[long].endswith("…"))
        self.assertGreater(len(labels[long]), 1)

    def test_phone_spacers_and_multiline_targets(self):
        source = self.base / "Options.swift"
        source.write_text(
            """import SwiftUI
            struct Options: View {
                var body: some View {
                    VStack(alignment: .trailing) {
                        Button("Back") {}
                        Spacer()
                        HStack {
                            Button("Keep my reservation and ask for a reminder tomorrow") {}
                                .buttonStyle(.borderedProminent)
                            Button("Cancel") {}
                        }
                    }.padding(16)
                }
            }"""
        )
        self.origin = self.serve(source, "--view", "Options")
        phone = ET.fromstring(json.loads(self.request(200, path="/initial"))["phone"])
        back, keep, cancel = phone.findall(".//{*}g[@data-hit]")
        x, y, w, _ = map(float, back.get("data-hit").split())
        right = x + w
        self.assertLess(y, 100)
        x, y, w, h = map(float, keep.get("data-hit").split())
        self.assertGreater(y, 700)
        self.assertGreater(h, 44)
        x, _, w, _ = map(float, cancel.get("data-hit").split())
        self.assertAlmostEqual(x + w, right, places=2)
        self.assertLess(float(keep.get("data-hit").split()[0]) + float(keep.get("data-hit").split()[2]), x)
        self.assertEqual(cancel.find("{*}text/{*}tspan").text, "Cancel")

    def test_phone_overlay_and_bound_labels(self):
        self.origin = self.serve(HERE / "examples/Rally.swift")
        steps = []
        for button, index, color in [("Bay +1", 1, "#0088ff"), ("Moss +1", 0, "#34c759")]:
            steps.append(["tap", button])
            phone = ET.fromstring(json.loads(self.request(200, steps))["phone"])
            court = phone.findall("{*}rect")[1]
            self.assertEqual([court.get(k) for k in ("x", "y", "width", "height")], ["0", "0", "402", "874"])
            self.assertEqual(court.get("fill"), color)
            labels = phone.findall(".//{*}g[@data-hit]")
            self.assertEqual(labels[1 - index].find("{*}rect").get("fill"), "#00c8b3")
            active = labels[index]
            rect = active.find("{*}rect")
            self.assertEqual(rect.get("fill"), color)
            self.assertEqual(rect.get("rx"), "14")
            self.assertIn("6px", rect.get("filter"))
            self.assertEqual(active.find("{*}text").get("fill"), "#ffffff")
            self.assertEqual(
                active.get("data-hit").split(), [rect.get(k) for k in ("x", "y", "width", "height")]
            )

    def test_phone_navigation_keeps_controls_with_their_screen(self):
        source = self.base / "Routes.swift"
        source.write_text(
            """import SwiftUI
            struct Routes: View {
                @State private var saved = false
                var body: some View {
                    NavigationStack {
                        VStack {
                            Button("Back") { saved = true }
                            NavigationLink("Open") {
                                VStack {
                                    Button("Save") { saved = true }
                                    NavigationLink("Map") {
                                        Text("North").navigationTitle("Map").navigationBarTitleDisplayMode(.inline)
                                    }
                                }.navigationTitle("Mountain pass")
                            }
                            Text(saved ? "Saved" : "Draft")
                        }.navigationTitle("Routes")
                    }
                }
            }"""
        )
        self.origin = self.serve(source, "--view", "Routes")

        def screen(*steps):
            result = json.loads(self.request(200, steps))
            phone = ET.fromstring(result["phone"])
            labels = phone.findall(".//{*}text")
            self.assertEqual(["".join(t.itertext()) for t in labels], [i["title"] for i in result["items"]])
            hits = [list(map(float, g.get("data-hit").split())) for g in phone.findall(".//{*}g[@data-hit]")]
            return labels, hits

        root, (decoy, _) = screen()
        self.assertLess(float(root[0][0].get("y")), 200)
        self.assertGreater(decoy[1], 300)
        push = ["tap", "Open"]
        back = ["tap", "vphone.back"]
        detail, (pop, save, _) = screen(push)
        self.assertEqual(pop[2:], [44, 44])
        self.assertLess(pop[0], 40)
        self.assertLess(pop[1] + pop[3], float(detail[1][0].get("y")))
        self.assertEqual(detail[1].get("font-size"), root[0].get("font-size"))
        self.assertGreater(save[1], 300)
        inline, (pop,) = screen(push, ["tap", "Map"])
        self.assertLess(float(inline[1][0].get("y")), pop[1] + pop[3])
        screen(push, ["tap", "Save"], back, ["expect", "Saved"])
        screen(["tap", "Back"], ["expect", "Saved"])

    def test_phone_navigation_list_fills_the_body_below_a_long_title(self):
        source = self.base / "Shelves.swift"
        title = "Reading list: science, travel, fiction & biography"
        source.write_text(
            """import SwiftUI
            struct Shelves: View {
                var body: some View {
                    NavigationStack {
                        VStack {
                            Text("Available")
                            List {
                                NavigationLink("Travel") { Text("Atlas") }
                                Button("Reserve") {}
                            }
                            Text("End")
                        }.navigationTitle("#title#")
                    }
                }
            }""".replace("#title#", title)
        )
        self.origin = self.serve(source, "--view", "Shelves")
        phone = ET.fromstring(json.loads(self.request(200, path="/initial"))["phone"])
        heading, start, _, _, end = phone.findall(".//{*}text")
        # As in NavTitles on iOS 27.2, a large title keeps to one line.
        shown = "".join(heading.itertext())
        self.assertTrue(shown.endswith("…") and title.startswith(shown[:-1]), shown)
        self.assertLess(float(heading[-1].get("y")), float(start[0].get("y")))
        self.assertGreater(float(end[0].get("y")), 800)
        link, reserve = [list(map(float, g.get("data-hit").split())) for g in phone.findall(".//{*}g[@data-hit]")]
        self.assertEqual(link[2:], [370, 52])
        self.assertLessEqual(link[1] + link[3], reserve[1])
        detail = json.loads(self.request(200, [["tap", "Travel"]]))
        self.assertEqual([i["title"] for i in detail["items"]], ["Back", "Atlas"])
        self.assertEqual(len(ET.fromstring(detail["phone"]).findall(".//{*}text")), 2)

    def test_phone_list_link_uses_only_its_available_row(self):
        source = self.base / "Index.swift"
        source.write_text(
            """import SwiftUI
            struct Index: View {
                var body: some View {
                    NavigationStack {
                        VStack {
                            List {
                                VStack(alignment: .leading) {
                                    Text("North")
                                    NavigationLink("Open") { Text("Chart") }.disabled(true)
                                }.padding(12).background(.mint)
                                HStack {
                                    NavigationLink("Sailing directions for the eastern channel") {
                                        Text("Channel")
                                    }.foregroundStyle(.indigo)
                                    Button("Save") {}
                                }
                                NavigationLink("Buy") { Text("Receipt") }.buttonStyle(.borderedProminent)
                            }
                            NavigationLink("About") { Text("Credits") }
                        }.navigationTitle("Atlas")
                    }
                }
            }"""
        )
        self.origin = self.serve(source, "--view", "Index")
        frame = json.loads(self.request(200, path="/initial"))
        phone = ET.fromstring(frame["phone"])
        groups = phone.findall(".//{*}g[@data-hit]")
        first, long, _, buy, _ = groups
        self.assertEqual([g.find("{*}path") is not None for g in groups], [True, True, False, False, False])
        hits = [list(map(float, g.get("data-hit").split())) for g in groups]
        inset = 36 + 12
        self.assertEqual(hits[0][0], inset)
        self.assertEqual(hits[0][0] + hits[0][2], 402 - inset)
        self.assertEqual(first.find("{*}path").get("stroke-width"), "2")
        self.assertLess(hits[1][0] + hits[1][2], hits[2][0])
        self.assertLess(hits[2][2], 100)
        self.assertEqual(float(first.find("{*}text")[0].get("x")), inset)
        self.assertEqual(long.find("{*}text").get("fill"), "#6155f5")
        self.assertGreater(len(long.find("{*}text")), 1)
        self.assertLess(float(buy.find("{*}rect").get("width")), 100)
        self.assertEqual(
            [" ".join(s.text for s in t) for t in phone.findall(".//{*}text")], [i["title"] for i in frame["items"]]
        )
        self.request(422, [["tap", "Open"]])
        self.request(200, [["tap", "About"], ["tap", "vphone.back"], ["expect", "North"]])

    def test_phone_list_link_respects_frames_and_dark_surfaces(self):
        source = self.base / "Night.swift"
        template = """import SwiftUI
            struct Night: View {
                var body: some View {
                    ZStack {
                        LAYER
                        NavigationStack {
                            List {
                                NavigationLink("Orbit") { Text("Path") }
                                NavigationLink(destination: { Text("Port") }) {
                                    Text("Dock").frame(width: 120, height: 40)
                                }
                            }.navigationTitle("Night")
                        }
                    }
                }
            }"""
        gradient = "LinearGradient(gradient: Gradient(colors: [COLORS]), startPoint: .top, endPoint: .bottom)"
        # The list draws its own light background and cards over any layer.
        for layer in (
            "Color.black",
            gradient.replace("COLORS", ".indigo, .black"),
            gradient.replace("COLORS", ".white, .mint"),
        ):
            with self.subTest(layer=layer):
                source.write_text(template.replace("LAYER", layer))
                self.origin = self.serve(source, "--view", "Night")
                frame = json.loads(self.request(200, path="/initial"))
                orbit, dock = ET.fromstring(frame["phone"]).findall(".//{*}g[@data-hit]")
                self.assertEqual(orbit.find("{*}text").get("fill"), "#000000")
                self.assertEqual(orbit.find("{*}path").get("stroke"), "#000")
                # As in FormControls on iOS 27.2, a link with any label takes its whole row.
                self.assertIsNotNone(dock.find("{*}path"))
                self.assertEqual(dock.get("data-hit").split()[2:], ["370", "70"])

    def test_phone_framed_list_keeps_its_card_around_the_rows(self):
        source = self.base / "Short.swift"
        source.write_text(
            """import SwiftUI
            struct Short: View {
                var body: some View {
                    NavigationStack {
                        VStack {
                            List { NavigationLink("Orbit") { Text("Path") } }.frame(height: 300)
                            Text("End")
                        }.navigationTitle("Short")
                    }
                }
            }"""
        )
        self.origin = self.serve(source, "--view", "Short")
        phone = ET.fromstring(json.loads(self.request(200, path="/initial"))["phone"])
        back = next(r for r in phone.findall(".//{*}rect") if r.get("fill") == "#f2f2f7" and r.get("height") == "300")
        card = phone.find(".//{*}path[@fill='#fff']").get("d")
        _, y, _, hit = map(float, phone.find(".//{*}g[@data-hit]").get("data-hit").split())
        self.assertAlmostEqual(y, float(back.get("y")) + 35, delta=1)
        self.assertEqual(hit, 52)
        self.assertIn(f" {y:g}", card)
        self.assertIn(f" {y + hit:g}", card)

    def test_phone_fixed_height_list_leaves_spare_space_to_other_lists(self):
        source = self.base / "Shelf.swift"
        template = """import SwiftUI
            struct Shelf: View {
                var body: some View {
                    NavigationStack {
                        VStack(spacing: 10) {
                            List { Text("Atlas") }.frame(height: 300).background(.mint)
                            OTHER
                            Text("End")
                        }.navigationTitle("Shelf")
                    }
                }
            }"""
        for other in ("", 'List { Text("Maps") }.background(.yellow)'):
            with self.subTest(other=other):
                source.write_text(template.replace("OTHER", other))
                self.origin = self.serve(source, "--view", "Shelf")
                phone = ET.fromstring(json.loads(self.request(200, path="/initial"))["phone"])
                fixed = phone.find(".//{*}rect[@fill='#00c8b3']")
                self.assertEqual(float(fixed.get("height")), 300)
                bottom = float(fixed.get("y")) + 300
                end = float(phone.findall(".//{*}text")[-1][0].get("y"))
                if other:
                    filled = phone.find(".//{*}rect[@fill='#ffcc00']")
                    self.assertAlmostEqual(float(filled.get("y")), bottom + 10, delta=0.01)
                    self.assertGreater(float(filled.get("height")), 200)
                    self.assertGreater(end, 800)
                else:
                    self.assertLess(end - bottom, 40)

    def test_watch_requires_a_current_revision(self):
        source = self.base / "Watch.swift"
        source.write_text(MARKET.read_text())
        self.origin = self.serve(source, "--watch")
        self.request(403, path="/initial", Origin="https://example.org")
        self.request(403, path="/changes", Accept="text/event-stream", **{"Sec-Fetch-Site": "cross-site"})
        self.request(403, path="/changes", Accept="text/event-stream", Origin="https://example.org")
        self.request(403, CHECKOUT, Origin="null")
        self.request(400, {"sources": ["other.swift"]})
        self.request(409, CHECKOUT)

        def replay(status):
            revision = json.loads(self.request(200, path="/initial"))["revision"]
            return json.loads(self.request(status, CHECKOUT, **{"X-Revision": revision}))

        self.assertIn("For Mara", replay(200)["svg"])
        before = json.loads(self.request(200, path="/initial"))["revision"]
        source.write_text(MARKET.read_text().replace("delivery ? 6", "delivery ? 9"))
        self.request(409, CHECKOUT, **{"X-Revision": before})
        result = replay(422)
        self.assertEqual(result["failed"], 4)
        self.assertIn("$57", result["svg"])
        self.assertIn("$54", result["error"])
        self.assertNotIn("For Mara", result["svg"])
        source.unlink()
        self.assertIn("buildError", replay(422))
        source.symlink_to(MARKET)
        self.assertIn("buildError", replay(422))
        source.unlink()
        source.write_text(MARKET.read_text())
        self.assertIn("For Mara", replay(200)["svg"])

    def test_watch_rejects_invalid_recordings(self):
        checks = self.base / "invalid.json"
        for data in [{}, {"a": CHECKOUT, "b": CHECKOUT}, {"a": [["tap", "more"]]}, {"a": CHECKOUT * 20}]:
            checks.write_text(json.dumps(data))
            result = subprocess.run(
                [HERE / "preview", "--watch", "--checks", checks],
                env=self.env,
                capture_output=True,
                timeout=5,
                check=False,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn(b"Traceback", result.stderr)

    def test_preview_project(self):
        self.origin = self.serve(PROJECT / BUNDLE)
        self.assertIn("Laps: 0", json.loads(self.request(200, path="/initial"))["svg"])
        self.assertIn("Laps: 1", json.loads(self.request(200, [["tap", "Finish lap"]]))["svg"])

    def test_watch_project_membership(self):
        root = shutil.copytree(PROJECT, self.base / "Project copy")
        bundle = root / BUNDLE
        metadata = bundle / "project.pbxproj"
        original = metadata.read_text()
        views = root / "Lap Book/Views"
        self.origin = self.serve(bundle, "--watch", "--checks", root / "checks.json")
        initial = json.loads(self.request(200, path="/initial"))
        steps = initial["steps"]
        self.assertEqual(steps, json.loads((root / "checks.json").read_text())["first lap"])

        def revision():
            return json.loads(self.request(200, path="/initial"))["revision"]

        def replay(status):
            return json.loads(self.request(status, steps, **{"X-Revision": revision()}))

        self.assertIn("Laps: 1", replay(200)["svg"])
        (views / "Old Timer.swift").touch()
        (root / "Tests/LapTests.swift").touch()
        self.assertEqual(revision(), initial["revision"])
        other = views / "Added.swift"
        other.write_text('#error("New member")')
        self.request(409, steps, **{"X-Revision": initial["revision"]})
        self.assertIn("New member", replay(422)["buildError"])
        before = revision()
        excluded = '"Views/Old Timer.swift",'
        metadata.write_text(original.replace(excluded, excluded + ' "Views/Added.swift",'))
        self.request(409, steps, **{"X-Revision": before})
        self.assertIn("Laps: 1", replay(200)["svg"])
        metadata.write_text(original.replace("bundle.unit-test", "application").replace('name = "Lap Book"', "name = Laps"))
        self.assertIn("one app target", replay(422)["buildError"])
        metadata.write_text(original)
        other.unlink()
        self.assertIn("Laps: 1", replay(200)["svg"])
        before = revision()
        metadata.touch()
        self.request(409, steps, **{"X-Revision": before})
        view = views / "Lap Count.swift"
        view.write_text(view.read_text().replace("+= 1", "+= 2"))
        self.assertIn("Laps: 2", replay(422)["svg"])

    def test_watch_explicit_source_phase(self):
        root = self.base / "Explicit"
        bundle = root / "Store.xcodeproj"
        bundle.mkdir(parents=True)
        metadata = bundle / "project.pbxproj"
        project = (PROJECT / BUNDLE / "project.pbxproj").read_text()
        group = """
        book = {isa = PBXGroup; children = (first, second); sourceTree = "<group>"; };
        first = {isa = PBXFileReference; path = First.swift; sourceTree = "<group>"; lastKnownFileType = sourcecode.swift; };
        second = {isa = PBXFileReference; path = Second.swift; sourceTree = "<group>"; lastKnownFileType = sourcecode.swift; };
        a = {isa = PBXBuildFile; fileRef = first; };
        b = {isa = PBXBuildFile; fileRef = second; };
        """
        project = project[: project.index("        book =")] + group + project[project.index("        specs =") :]
        project = project.replace("fileSystemSynchronizedGroups = (book,);", "")
        phase = "PBXSourcesBuildPhase; files = ("
        metadata.write_text(project.replace(phase, phase + "a"))
        (root / "First.swift").write_text(MARKET.read_text())
        second = root / "Second.swift"
        second.write_text(MARKET.read_text().replace("delivery ? 6", "delivery ? 9"))
        self.origin = self.serve(bundle, "--watch")

        def revision():
            return {"X-Revision": json.loads(self.request(200, path="/initial"))["revision"]}

        first = revision()
        self.assertIn(b"For Mara", self.request(200, CHECKOUT, **first))
        second.touch()
        self.assertEqual(first, revision())
        metadata.write_text(project.replace(phase, phase + "b"))
        self.request(409, CHECKOUT, **first)
        self.assertIn(b"$57", self.request(422, CHECKOUT, **revision()))
        second.unlink()
        self.assertIn(b"Second.swift", self.request(422, CHECKOUT, **revision()))
        second.write_text(MARKET.read_text())
        self.assertIn(b"For Mara", self.request(200, CHECKOUT, **revision()))

    def test_reject_invalid_project_inputs_before_serving(self):
        root = shutil.copytree(PROJECT, self.base / "Invalid project")
        bundle = root / BUNDLE
        metadata = bundle / "project.pbxproj"
        metadata.write_text(metadata.read_text().replace("bundle.unit-test", "application").replace('name = "Lap Book"', "name = Laps"))
        for args, error in [
            ([bundle, "--watch"], "one app target"),
            ([bundle, MARKET], "one .xcodeproj"),
            ([bundle, "--view", "LapCount"], "one .xcodeproj"),
        ]:
            result = subprocess.run(
                [HERE / "preview", *args], env=self.env, capture_output=True, timeout=5, text=True
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(result.stdout)
            self.assertIn(error, result.stderr)
            self.assertNotIn("Traceback", result.stderr)

    def test_sliders_that_ignore_touches_do_not_take_a_number(self):
        source = self.base / "Sliders.swift"
        source.write_text("""import SwiftUI
struct Sliders: View {
    @State private var volume = 0.25
    var body: some View {
        VStack {
            Slider(value: .constant(0.5)).allowsHitTesting(false)
            Slider(value: .constant(0.75)).disabled(true)
            Slider(value: $volume)
        }
    }
}""")
        self.origin = self.serve(source, "--view", "Sliders")
        sliders = json.loads(self.request(200, []))["items"]
        self.assertEqual([item["disabled"] for item in sliders], [True, True, False])
        self.assertEqual([item.get("ignored", False) for item in sliders], [True, False, False])
        target = sliders[-1]["target"]
        self.request(200, [["slide", target, "1"], ["value", target, "100%"]])
        self.assertEqual(target, "Slider 2")

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_unnamed_sliders_and_repeated_stepper_buttons(self):
        source = self.base / "Controls.swift"
        source.write_text(r"""import SwiftUI
struct Controls: View {
    @State private var first = 0.25
    @State private var second = 0.5
    @State private var guests = 2
    @State private var cars = 1
    var body: some View {
        VStack {
            Slider(value: $first)
            Slider(value: $second)
            Stepper("Guests", value: $guests)
            Stepper("Cars", value: $cars)
            Text("\(Int(first * 100)) \(Int(second * 100)) \(guests) \(cars)")
        }
    }
}""")
        url = self.serve(source, "--view", "Controls")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(url)
            page.get_by_role("slider", name="Slider 2").press("End")
            expect(page.locator(".label").filter(has_text="25 100 2 1")).to_be_visible()
            page.get_by_role("button", name="Cars, Increment", exact=True).click()
            page.locator(".label").filter(has_text="25 100 2 2").click()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_overlay_does_not_hide_the_label_under_the_pointer(self):
        url = self.serve(HERE / "examples" / "Rally.swift")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(url)
            button = page.get_by_role("button", name="Moss +1", exact=True)
            button.click()
            score = page.locator(".label").filter(has_text="Moss 1 : 0 Bay")
            expect(score).to_be_visible()
            button.hover()
            expect(button).to_have_css("background-color", "rgba(0, 0, 0, 0)")
            score.hover()
            expect(score).to_have_css("fill", "rgb(255, 255, 255)")
            score.click()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_watch_second_source_and_independent_tabs(self):
        root = self.base / "Notebook.swift"
        bar = self.base / "FilterBar.swift"
        view, controls = NOTEBOOK[0].read_text().split("struct FilterBar")
        root.write_text(view)
        bar.write_text("import SwiftUI\nstruct FilterBar" + controls)
        url = self.serve(root, bar, "--view", "Notebook", "--watch")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            context = browser.new_context()
            left, right = context.new_page(), context.new_page()
            left.goto(url)
            right.goto(url)
            left.get_by_role("textbox").fill("Saffron")
            left.locator(".label").filter(has_text="Saffron crocus").click()
            expect(left.locator("#message")).to_have_text("1 check passed.")
            left.reload()
            expect(left.locator("#message")).to_have_text("1 check passed.")
            bar.write_text(bar.read_text().replace("Clear", "Clear filter"))
            for page in (left, right):
                expect(page.get_by_role("button", name="Clear filter")).to_be_visible()
            expect(left.get_by_role("textbox")).to_have_value("Saffron")
            expect(left.locator("#count")).to_have_text("2")
            expect(right.get_by_role("textbox")).to_have_value("")
            expect(right.locator("#count")).to_have_text("0")
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_recheck_on_save(self):
        source = self.base / "Market.swift"
        original = MARKET.read_text()
        source.write_text(original)
        changed = original.replace("delivery ? 6", "delivery ? 9")
        checks = self.base / "checkout.json"
        checks.write_text(json.dumps({"checkout": CHECKOUT}))
        url = self.serve(source, "--watch", "--checks", checks)

        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(url)
            message = page.locator("#message")
            timing = page.locator("#timing")
            picture = page.locator("#picture")
            expect(message).to_have_text("3 checks passed.")
            expect(picture).to_contain_text("For Mara")
            saved = self.base / "replacement"
            saved.write_text(changed)
            saved.replace(source)
            expect(timing).to_have_text("Step 4 failed")
            expect(page.locator("li.failed")).to_contain_text("$54")
            expect(page.locator("li.skipped")).to_have_count(3)
            expect(picture).to_contain_text("$57")
            expect(picture).not_to_contain_text("For Mara")
            self.assertEqual(json.loads(page.locator("#json").text_content()), {"checkout": CHECKOUT})
            source.write_text(original.replace("delivery ? 6", "delivery ? missingFee"))
            expect(timing).to_have_text("Build failed")
            expect(page.locator("#problem")).to_contain_text("Market.swift:")
            expect(page.locator("#problem")).to_contain_text("missingFee")
            expect(picture).to_be_empty()
            expect(page.locator("#export")).to_be_enabled()
            page.reload()
            expect(timing).to_have_text("Build failed")
            expect(page.locator("#count")).to_have_text("7")
            source.write_text(changed.replace("delivery ? 9", "delivery ? 8"))
            with page.expect_request("**/frame"):
                source.write_text(changed.replace("delivery ? 9", "delivery ? 7"))
            source.write_text(original)
            expect(message).to_have_text("3 checks passed.")
            expect(picture).to_contain_text("For Mara")
            self.assertEqual(json.loads(page.locator("#json").text_content()), {"checkout": CHECKOUT})
            source.write_text(changed)
            expect(timing).to_have_text("Step 4 failed")
            page.locator(".label").filter(has_text="$57").click()
            expect(message).to_have_text("3 checks passed.")
            page.reload()
            expect(message).to_have_text("3 checks passed.")
            expect(picture).to_contain_text("For Mara")
            updated = CHECKOUT.copy()
            updated[3] = ["expect", "$57"]
            self.assertEqual(json.loads(page.locator("#json").text_content()), {"checkout": updated})
            self.replay(page, "corrected", source)
            browser.close()

    def replay(self, page, name, *sources, failed=False):
        path = self.base / f"{name}.json"
        with page.expect_download() as download:
            page.locator("#export").click()
        download.value.save_as(path)
        self.assertEqual(path.read_text(), page.locator("#json").text_content())
        result = subprocess.run(
            [HERE / "run", *sources, "--checks", path, "--output", self.base / name],
            check=False,
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, int(failed), result.stderr + result.stdout)
        return json.loads(result.stdout)

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_wait_is_a_check_and_process_timeout_keeps_the_recording(self):
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(self.serve(PRESS, "--timeout", "1"))
            inspect = page.get_by_role("button", name="Inspect")
            inspect.click()
            page.get_by_label("Exact text").fill("Missing")
            page.get_by_role("button", name="Wait for text").click()
            expect(page.locator("#message")).to_contain_text("timed out")
            expect(page.locator("#count")).to_have_text("1")
            expect(page.locator("#export")).to_be_enabled()
            page.locator("#undo").click()
            expect(page.locator("#count")).to_have_text("0")
            inspect.click()
            page.get_by_label("Exact text").fill("Draft")
            page.get_by_role("button", name="Wait for text").click()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            self.replay(page, "draft", PRESS)
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_record_wait_and_recheck(self):
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 360, "height": 800})
            page.goto(self.serve(PRESS))
            page.locator("#controls input:enabled").press_sequentially("Dune")
            expect(page.locator("li")).to_have_count(1)
            expect(page.locator("li")).to_contain_text("enterEnabled")
            page.get_by_role("button", name="Print proof").click()
            page.locator(".label").filter(has_text="Queued").click()
            expect(page.locator("#count")).to_have_text("3")
            inspect = page.get_by_role("button", name="Inspect")
            inspect.click()
            page.get_by_label("Exact text").fill("Printed")
            page.get_by_role("button", name="Check now").click()
            expect(page.locator("li.failed")).to_contain_text("expect")
            expect(page.locator("#picture")).to_contain_text("Queued")
            inspect.click()
            expect(page.get_by_label("Exact text")).to_have_value("Printed")
            limit = page.get_by_label("Limit (ms)")
            wait = page.get_by_role("button", name="Wait for text")
            limit.fill("01")
            wait.click()
            self.assertFalse(limit.evaluate("input => input.validity.valid"))
            limit.fill("20")
            wait.click()
            expect(page.locator("li.failed")).to_contain_text("eventually")
            expect(page.locator("#message")).to_contain_text("20 ms")
            failure = self.replay(page, "expired", PRESS, failed=True)["first_failure"]
            self.assertEqual(failure["failed_step"], 4)
            inspect.click()
            limit.fill("2000")
            with page.expect_request("**/frame") as sent:
                wait.click()
            self.assertEqual(sent.value.post_data_json, PRINT + [WAIT])
            expect(page.locator("#message")).to_contain_text("Printed")
            expect(page.locator("#export")).to_be_disabled()
            expect(page.locator("#message")).to_have_text("2 checks passed.")
            expect(page.locator("#controls input:disabled")).to_have_value("Dune")
            page.get_by_role("button", name="Reset press").click()
            expect(page.locator("#picture")).to_contain_text("Draft")
            page.locator(".label").filter(has_text="Draft").click()
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            steps = PRINT + [WAIT, ["tap", "Reset press"], ["expect", "Draft"]]
            self.assertEqual(json.loads(page.locator("#json").text_content()), {"Press.swift": steps})
            self.assertTrue(page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
            self.replay(page, "printed", PRESS)

            source = self.base / "Press.swift"
            original = PRESS.read_text()
            source.write_text(original)
            page.goto(self.serve(source, "--watch", "--checks", self.base / "printed.json"))
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            with page.expect_request("**/frame"):
                page.locator("#replay").click()
            source.write_text(original.replace('"Printed"', '"Published"'))
            expect(page.locator("#timing")).to_have_text("Step 4 failed")
            expect(page.locator("#picture")).to_contain_text("Published")
            expect(page.locator("li.skipped")).to_have_count(2)
            self.assertEqual(json.loads(page.locator("#json").text_content()), {"Press.swift": steps})
            source.write_text(original.replace(".disabled(true)", ".disabled(false)"))
            expect(page.locator("#timing")).to_have_text("Step 1 failed")
            expect(page.locator("#message")).to_contain_text("found 2")
            source.write_text(original)
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            page.reload()
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            self.replay(page, "restored", source)
            self.assertEqual(
                (self.base / "printed.json").read_bytes(), (self.base / "restored.json").read_bytes()
            )
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_form_toolbar_keeps_the_active_field(self):
        source = self.base / "Quote.swift"
        source.write_text(r"""import SwiftUI
struct Quote: View {
    @State private var cost = 0.0
    @FocusState private var editing: Bool
    var body: some View {
        NavigationStack {
            Form {
                TextField("Price", value: $cost, format: .currency(code: "USD").locale(Locale(identifier: "en_US")))
                    .focused($editing)
                Text("Pair: \(cost * 2)")
            }.toolbar {
                if editing { Button("Apply") { editing = false } }
            }
        }
    }
}
""")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(self.serve(source, "--view", "Quote"))
            field = page.get_by_role("textbox", name="Price")
            field.fill("8")
            apply = page.get_by_role("button", name="Apply")
            expect(apply).to_be_visible()
            expect(field).to_be_focused()
            page.keyboard.type(".5")
            expect(page.locator("#picture")).to_contain_text("Pair: 17.0")
            apply.click()
            expect(field).to_have_value("$8.50")
            expect(apply).to_have_count(0)
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_phone_targets_follow_reordered_rows(self):
        trail = HERE / "examples/TrailKit"
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 320, "height": 640}, has_touch=True, is_mobile=True)
            page.goto(self.serve(trail / "TrailKit.swift", trail / "GearRow.swift"))
            layout = page.get_by_label("Phone layout")
            expect(layout).not_to_be_checked()
            layout.check()
            expect(page.locator("#picture svg")).to_have_attribute("viewBox", "0 0 402 874")
            expect(page.locator("#picture tspan").filter(has_text="Log").first).to_have_text("Log")
            jacket = page.locator('[data-target="pack-shell"]')
            log = page.locator('[data-target="log-shell"]')
            expect(log).to_be_disabled()
            jacket.tap(position={"x": jacket.bounding_box()["width"] - 12, "y": 12})
            expect(jacket).to_be_checked()
            page.locator('[data-target="note-shell"]').press_sequentially("Map")
            expect(log).to_be_enabled()
            page.get_by_role("button", name="Reverse order").tap()
            expect(page.locator("#controls input").last).to_have_value("Map")
            log.tap()
            page.locator(".label").filter(has_text="Rain jacket: Map").tap()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            page.get_by_role("button", name="Inspect").tap()
            page.locator("#items button").filter(has_text='pack-shell = "on"').tap()
            expect(page.locator("#message")).to_have_text("2 checks passed.")
            before = page.locator("#json").text_content()
            layout.uncheck()
            expect(page.locator("#picture svg")).to_have_attribute("width", "390")
            layout.check()
            self.assertEqual(before, page.locator("#json").text_content())
            page.locator("#replay").tap()
            expect(page.locator("#message")).to_have_text("Replayed. 2 checks passed.")
            self.assertTrue(page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_scroll_buttons_reach_rows_out_of_view(self):
        app = self.base / "Long.swift"
        app.write_text("""import SwiftUI
            struct Line: View { let id: Int; @State private var n = 0; var body: some View { Button("Row \\(id) \\(n)") { n += 1 } } }
            @main struct Main: App { var body: some Scene { WindowGroup { List(0..<200, id: \\.self) { Line(id: $0) } } } }""")
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            for options in ((), ("--live",)):
                page.goto(self.serve(*options, app))
                row = page.get_by_role("button", name="Row 12 0", exact=True)
                expect(page.get_by_role("button", name="Row 0 0", exact=True)).to_be_visible()
                page.locator("#down").click()
                expect(page.get_by_role("button", name="Row 0 0", exact=True)).to_have_count(0)
                row.click()
                expect(page.get_by_role("button", name="Row 12 1", exact=True)).to_be_visible()
                page.locator("#up").click()
                expect(page.get_by_role("button", name="Row 0 0", exact=True)).to_be_visible()
                self.assertIn('["scroll","-600"]', page.locator("#json").text_content())
            page.goto(self.serve(HERE / "examples/Mixer.swift"))
            expect(page.get_by_role("button", name="Vocals", exact=True)).to_be_visible()
            expect(page.locator("#down")).to_be_hidden()
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_record_symbol_values_and_disabled_rows(self):
        mixer = HERE / "examples/Mixer.swift"
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page(viewport={"width": 360, "height": 800}, has_touch=True, is_mobile=True)
            page.goto(self.serve(mixer))
            vocals = page.get_by_role("button", name="Vocals", exact=True)
            expect(vocals).to_have_attribute("aria-description", "speaker.wave.2")
            vocals.tap()
            expect(vocals).to_have_attribute("aria-description", "speaker.slash")
            page.get_by_role("button", name="Reverse", exact=True).tap()
            expect(page.locator("#controls button").last).to_have_attribute("aria-label", "Vocals")
            page.get_by_role("button", name="Lock", exact=True).tap()
            expect(vocals).to_be_disabled()
            page.get_by_role("button", name="Inspect", exact=True).tap()
            page.locator("#items button").filter(has_text='channel-0 = "speaker.slash"').tap()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            page.get_by_role("button", name="Unlock", exact=True).tap()
            vocals.tap()
            expect(vocals).to_have_attribute("aria-description", "speaker.wave.2")
            page.locator(".label").filter(has_text="Edits: 2").tap()
            expect(page.locator("#message")).to_have_text("2 checks passed.")
            self.replay(page, "mixer", mixer)
            browser.close()

    @unittest.skipUnless(sync_playwright and shutil.which("chromium"), "Needs Playwright and chromium")
    def test_record_export_replay(self):
        with sync_playwright() as api:
            browser = api.chromium.launch(executable_path=shutil.which("chromium"), chromium_sandbox=True)
            page = browser.new_page()
            page.goto(self.origin)
            expect(page.locator("#export")).to_be_disabled()
            page.get_by_role("button", name="+", exact=True).click()
            page.get_by_role("switch").click()
            page.get_by_role("textbox").press_sequentially("Mara")
            page.locator(".label").filter(has_text="$54").click()
            expect(page.locator("#count")).to_have_text("4")
            page.get_by_role("button", name="Inspect").click()
            page.get_by_role("button", name='toggle delivery = "on"').click()
            expect(page.locator("#message")).to_have_text("2 checks passed.")
            page.get_by_role("button", name="Place order", exact=True).click()
            page.locator(".label").filter(has_text="For Mara").click()
            expect(page.locator("#message")).to_have_text("3 checks passed.")
            page.locator("#replay").click()
            expect(page.locator("#message")).to_contain_text("Replayed.")
            self.replay(page, "delivery", MARKET)
            changed = self.base / "Changed.swift"
            changed.write_text(MARKET.read_text().replace("delivery ? 6", "delivery ? 9"))
            failure = self.replay(page, "regression", changed, failed=True)["first_failure"]
            self.assertEqual(failure["failed_step"], 4)
            self.assertIn("$57", failure["error"])
            page.locator("#undo").click()
            expect(page.locator("#count")).to_have_text("6")
            page.locator("#reset").click()
            expect(page.locator("#count")).to_have_text("0")
            expect(page.locator("#export")).to_be_disabled()
            page = browser.new_page(viewport={"width": 360, "height": 800}, has_touch=True, is_mobile=True)
            page.goto(self.serve(*NOTEBOOK))
            note = "Fir & pine <svg> 🌲"
            page.get_by_role("textbox").fill(note)
            page.get_by_role("button", name="Save note").tap()
            page.locator(".label").filter(has_text=note).tap()
            expect(page.locator("#message")).to_have_text("1 check passed.")
            self.assertTrue(page.evaluate("document.documentElement.scrollWidth <= innerWidth"))
            self.replay(page, "notes", *NOTEBOOK)
            browser.close()


if __name__ == "__main__":
    unittest.main()
