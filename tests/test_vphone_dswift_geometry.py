"""GeometryReader and its proxy. Expected numbers and orders come from recordings of Apple's simulator."""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout
import random_views

SHARED = """
struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityLabel(name) }
}
struct Sizes: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        GeometryReader { proxy in
            let own = proxy.frame(in: .global), outer = proxy.frame(in: .named("outer"))
            let _ = print("frame", name, own.minX, own.minY, own.width, own.height, outer.minX, outer.minY, proxy.safeAreaInsets.bottom)
            Box(name)
        }
    }
}
"""


class Geometry(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-geometry-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def play(self, source, steps):
        """Run the steps. Returns what the app printed and the tree after each step."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + SHARED + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = work / "out/swift-host/0001"
        frames = json.loads((out / "trace.json").read_text())["frames"]
        return (out / "app.log").read_text().splitlines(), {frame["step"]: frame["tree"] for frame in frames}

    def frames(self, log):
        """The last frame each reader printed: its own, its place in the space named outer, and its bottom safe area."""
        return {line.split()[1]: [float(part) for part in line.split()[2:]] for line in log if line.startswith("frame ")}

    def test_readers_without_rows_do_not_link_the_list_or_lazy_stack(self):
        source = self.base / "Root.swift"
        for content, uses_rows in (('Text("\\(Int(p.size.width))")', False), ('List { LazyVStack { Text("row") } }', True)):
            source.write_text("import SwiftUI\nstruct Root: View { var body: some View { GeometryReader { p in " + content + " } } }")
            app = random_views.build(source).read_bytes()
            self.assertIn(b"GeometryProxy", app)
            for name in (b"7ListBoxC", b"7LazyBoxC", b"7WindowsC"):
                self.assertEqual(name in app, uses_rows, name)

    def test_a_geometry_effect_moves_its_view_and_what_reads_its_place(self):
        log, trees = self.play("""
            struct Shake: GeometryEffect {
                var amount: CGFloat
                var animatableData: CGFloat { get { amount } set { amount = newValue } }
                func effectValue(size: CGSize) -> ProjectionTransform {
                    ProjectionTransform(CGAffineTransform(translationX: size.width * amount, y: 0))
                }
            }
            struct Grow: GeometryEffect {
                func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(scaleX: 2, y: 2)) }
            }
            struct Root: View {
                @State private var amount: CGFloat = 0
                var body: some View {
                    VStack(alignment: .leading, spacing: 0) {
                        Button("Shake") { withAnimation(.linear(duration: 1)) { amount = 0.5 } }
                        Sizes("moved").frame(width: 80, height: 20).modifier(Shake(amount: amount))
                        Sizes("ignored").frame(width: 80, height: 20).modifier(Shake(amount: amount).ignoredByLayout())
                        Color.red.frame(width: 10, height: 10).modifier(Grow())
                        Color.red.frame(width: 10, height: 10).transformEffect(CGAffineTransform(translationX: 5, y: 6))
                    }.frame(width: 200, alignment: .leading)
                }
            }
        """, [["tap", "Shake"], ["pump", 500], ["expect", "Shake"], ["pump", 500], ["expect", "Shake"]])
        def places(name):
            return [float(line.split()[2]) for line in log if line.startswith(f"frame {name} ")]
        moved = places("moved")
        self.assertEqual((moved[0], moved[-1]), (101, 141))
        self.assertIn(121, moved)
        self.assertEqual(set(places("ignored")), {101})
        text = json.dumps(trees)
        self.assertIn('["map", 2.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.0]', text)
        self.assertIn('["map", 1.0, 0.0, 5.0, 0.0, 1.0, 6.0, 0.0, 0.0, 1.0]', text)

    def test_a_projection_can_be_undone(self):
        log, _ = self.play("""
            struct Root: View {
                var body: some View {
                    let _ = {
                        var one = ProjectionTransform(CGAffineTransform(a: 2, b: 1, c: 0, d: 4, tx: 5, ty: 6))
                        one.m13 = 0.5
                        let both = one.concatenating(one.inverted())
                        let rows = [both.m11, both.m12, both.m13, both.m21, both.m22, both.m23, both.m31, both.m32, both.m33]
                        print("rows", rows.map { "\\(Int(($0 * 1000).rounded()))" }.joined(separator: " "))
                        var flat = ProjectionTransform(CGAffineTransform(scaleX: 0, y: 1))
                        print("kinds", one.isAffine, ProjectionTransform().isIdentity, flat.invert())
                    }()
                    Text("done")
                }
            }
        """, [["expect", "done"]])
        self.assertIn("rows 1000 0 0 0 1000 0 0 0 1000", log)
        self.assertIn("kinds false true false", log)

    def test_spaces_at_the_end_of_a_text_have_a_width(self):
        log, _ = self.play("""
            struct Width: View {
                let name: String, text: String
                var body: some View {
                    Text(verbatim: text).font(.system(size: 40, design: .monospaced)).fixedSize()
                        .background(GeometryReader { p in let _ = print("frame", name, p.size.width); Color.clear })
                }
            }
            struct Root: View {
                var body: some View { VStack {
                    Width(name: "blank", text: "    ")
                    Width(name: "letters", text: "abcd")
                    Width(name: "ending", text: "ab  ")
                    Text(verbatim: "ab" + String(repeating: " ", count: 40)).font(.system(size: 40, design: .monospaced))
                        .background(GeometryReader { p in let _ = print("frame", "long", p.size.width, p.size.height); Color.clear })
                        .frame(width: 200)
                } }
            }
        """, [["expect", "abcd"]])
        frames = self.frames(log)
        self.assertGreater(frames["letters"][0], 80)
        self.assertEqual(frames["blank"], frames["letters"])
        self.assertEqual(frames["ending"], frames["letters"])
        self.assertEqual(frames["long"][0], 200)
        self.assertLess(frames["long"][1], 60)

    def test_anchors_become_places_in_the_reader(self):
        log, _ = self.play("""
            struct Marks: PreferenceKey {
                static let defaultValue: [Anchor<CGRect>] = []
                static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
            }
            struct Dots: PreferenceKey {
                static let defaultValue: Anchor<[CGPoint]>? = nil
                static func reduce(value: inout Anchor<[CGPoint]>?, nextValue: () -> Anchor<[CGPoint]>?) { value = value ?? nextValue() }
            }
            struct Root: View {
                @State private var gap = 0.0
                var body: some View {
                    VStack(spacing: gap) {
                        Box("wide").frame(width: 100, height: 40).anchorPreference(key: Marks.self, value: .bounds) { [$0] }
                        Box("small").frame(width: 60, height: 20)
                            .anchorPreference(key: Marks.self, value: .bounds) { [$0] }
                            .transformAnchorPreference(key: Marks.self, value: .rect(CGRect(x: 1, y: 2, width: 3, height: 4))) { $0.append($1) }
                            .anchorPreference(key: Dots.self, value: .init([.center, .bottomTrailing, .point(CGPoint(x: 3, y: 4))])) { $0 }
                    }
                    .overlayPreferenceValue(Marks.self) { marks in
                        GeometryReader { proxy in
                            let _ = print("marks", marks.map { [proxy[$0].minX, proxy[$0].minY, proxy[$0].width, proxy[$0].height] })
                        }
                    }
                    .backgroundPreferenceValue(Dots.self) { dots in
                        GeometryReader { proxy in
                            if let dots { let _ = print("dots", proxy[dots].map { [$0.x, $0.y] }) }
                        }
                    }
                    Button("Spread") { gap = 10 }
                }
            }
        """, [["expect", "Spread"], ["tap", "Spread"]])
        first, last = "marks [[0.0, 0.0, 100.0, 40.0], [20.0, {}, 60.0, 20.0], [21.0, {}, 3.0, 4.0]]", "dots [[50.0, {}], [80.0, {}], [23.0, {}]]"
        self.assertIn(first.format("40.0", "42.0"), log)
        self.assertIn(last.format("50.0", "60.0", "44.0"), log)
        self.assertEqual([line for line in log if line.startswith("marks")][-1], first.format("50.0", "52.0"))
        self.assertEqual([line for line in log if line.startswith("dots")][-1], last.format("60.0", "70.0", "54.0"))

    def test_scroll_transitions_move_the_views_that_apple_moves(self):
        """The places are from ScrollTransitions in swiftui-reference: x, or y for the cards, of views near an edge."""
        _, trees = self.play("""
            struct Row: View {
                let row: Int
                var body: some View { Box("row \\(row)").frame(width: 200, height: 100) }
            }
            struct Root: View {
                @State private var page = 0
                let names = ["plain", "animated", "identity", "half", "across", "sides"]
                var body: some View {
                    VStack(spacing: 0) {
                        Button("Next \\(names[page])") { page += 1 }.frame(height: 40)
                        screen
                    }
                }
                @ViewBuilder private var screen: some View {
                    switch names[page] {
                    case "plain":
                        column { $0.scrollTransition { content, phase in content.offset(x: phase.value * 100).scaleEffect(phase.isIdentity ? 1 : 0.5) } }
                    case "animated": column { $0.scrollTransition(.animated) { content, phase in content.offset(x: phase.value * 100) } }
                    case "identity": column { $0.scrollTransition(.identity) { content, phase in content.offset(x: phase.value * 100) } }
                    case "half": column { $0.scrollTransition(.interactive.threshold(.visible(0.5))) { content, phase in content.offset(x: phase.value * 100) } }
                    case "across":
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) {
                                ForEach(0..<8) { row in
                                    Box("card \\(row)").frame(width: 120, height: 100)
                                        .scrollTransition { content, phase in content.offset(y: phase.value * 50) }
                                }
                            }
                        }
                    default:
                        column { $0.scrollTransition(topLeading: .identity, bottomTrailing: .interactive) { content, phase in content.offset(x: phase.value * 100) } }
                    }
                }
                private func column(@ViewBuilder _ change: @escaping (Row) -> some View) -> some View {
                    ScrollView { VStack(spacing: 10) { ForEach(0..<12) { row in change(Row(row: row)) } } }
                }
            }
        """, [["scroll", "30"], ["scroll", "130"], ["tap", "Next plain"], ["scroll", "30"], ["scroll", "100"],
              ["tap", "Next animated"], ["scroll", "30"], ["tap", "Next identity"], ["scroll", "30"], ["scroll", "40"],
              ["tap", "Next half"], ["scroll", "60"], ["tap", "Next across"], ["expect", "Next sides"]])
        places = {step: {item["label"]: item["rect"] for item in layout.positions(tree) if "label" in item} for step, tree in trees.items()}
        for step, name, axis, expected in (
            (0, "row 5", 0, 101), (0, "row 6", 0, 115.41), (1, "row 0", 0, 93.39), (1, "row 6", 0, 101), (2, "row 1", 0, 88.5), (2, "row 8", 0, 197.5),
            (3, "row 6", 0, 101), (4, "row 0", 0, 101), (5, "row 7", 0, 101), (6, "row 6", 0, 101), (7, "row 0", 0, 101),
            (9, "row 0", 0, 101), (10, "row 0", 0, 67.81), (10, "row 7", 0, 112.88), (10, "row 1", 0, 101),
            (11, "card 2", 1, 421), (11, "card 3", 1, 470.01), (12, "card 0", 1, 396), (12, "card 3", 1, 437.59), (13, "row 6", 0, 110.93),
        ):
            with self.subTest(step=step, name=name):
                self.assertAlmostEqual(places[step][name][axis], expected, delta=0.5)

    def test_a_coordinate_space_is_not_a_transition_step(self):
        self.play("""
            struct Fade: ViewModifier, Sendable {
                let amount: Double
                func body(content: Content) -> some View {
                    content.opacity(amount).coordinateSpace(name: "chart").offset(x: 30 * amount)
                }
            }
            struct Root: View {
                @State private var showing = false
                var body: some View {
                    VStack {
                        Button("Show") { withAnimation(.linear(duration: 1)) { showing = true } }
                        if showing {
                            Text("Chart").transition(.modifier(active: Fade(amount: 0.2), identity: Fade(amount: 0.8)))
                        }
                    }
                }
            }
        """, [["tap", "Show"], ["pump", 500], ["expect", "Chart"], ["pump", 500], ["expect", "Chart"]])

    def test_sizes_are_apples_and_the_drawings(self):
        log, trees = self.play("""
            struct Root: View {
                @State private var page = 0
                var body: some View {
                    VStack(spacing: 10) {
                        Button("Next") { page += 1 }
                        if page == 0 {
                            Sizes("alone")
                            HStack { Box("left").frame(width: 50); Sizes("row"); Sizes("beside") }.frame(height: 60)
                            Sizes("fixed").frame(width: 100, height: 40).padding(7)
                            Sizes("limits").frame(maxWidth: 200, maxHeight: 30)
                            Text("Behind this").padding(5).background(Sizes("behind"))
                            Text("Over this").overlay(Sizes("over"))
                        } else if page == 1 {
                            ScrollView {
                                VStack(spacing: 4) {
                                    Sizes("scrolled")
                                    Sizes("tall").frame(height: 90)
                                    ForEach(0..<3) { Sizes("row\\($0)").frame(height: 20) }
                                }
                            }
                            ScrollView(.horizontal) { HStack { Sizes("across"); Sizes("wide").frame(width: 80) } }.frame(height: 40)
                            Sizes("ideal").fixedSize()
                        } else {
                            Sizes("moved").frame(width: 60, height: 40).offset(x: 12, y: -7)
                            Sizes("placed").frame(width: 60, height: 40).position(x: 100, y: 50).frame(height: 100)
                            Sizes("edge").ignoresSafeArea()
                        }
                    }
                    .coordinateSpace(name: "outer")
                }
            }
        """, [["expect", "Next"], ["tap", "Next"], ["tap", "Next"], ["expect", "Next"]])
        found = self.frames(log)
        apple = {
            "alone": (0, 92.33, 402, 503, 0, 30.33, 0), "row": (58, 605.33, 168, 60, 58, 543.33, 0),
            "beside": (234, 605.33, 168, 60, 234, 543.33, 0), "fixed": (151, 682.33, 100, 40, 151, 620.33, 0),
            "limits": (101, 739.33, 200, 30, 101, 677.33, 0), "behind": (153.5, 779.33, 95, 30.33, 153.5, 717.33, 0),
            "over": (166.67, 819.67, 68.67, 20.33, 166.67, 757.67, 34), "scrolled": (0, 92.33, 402, 10, 0, 30.33, 0),
            "tall": (0, 106.33, 402, 90, 0, 44.33, 0), "row0": (0, 200.33, 402, 20, 0, 138.33, 0),
            "row2": (0, 248.33, 402, 20, 0, 186.33, 0), "across": (0, 780, 10, 40, 0, 718, 0),
            "wide": (18, 780, 80, 40, 18, 718, 0), "ideal": (196, 830, 10, 10, 196, 768, 34),
        }
        for name, frame in apple.items():
            for mine, theirs in zip(found[name], frame, strict=True):
                self.assertAlmostEqual(mine, theirs, delta=1.01, msg=name)
        drawn = {}
        for tree in trees.values():
            drawn.update({item["label"]: item["rect"] for item in layout.positions(tree) if "label" in item})
        for name, frame in found.items():
            for mine, python in zip(frame[:4], drawn[name], strict=True):
                self.assertAlmostEqual(mine, python, delta=1.01, msg=name)

    def test_controls_have_the_size_they_are_drawn_with(self):
        log, trees = self.play("""
            extension View {
                func told(_ name: String) -> some View {
                    onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { box in
                        print("\\(name)|\\(box.minX),\\(box.minY),\\(box.width),\\(box.height)")
                    }
                    .overlay { Color.clear.accessibilityLabel(name) }
                }
            }
            struct Root: View {
                @State private var number = 0.5
                @State private var guests = 2
                @State private var isOn = true
                @State private var day = Date(timeIntervalSince1970: 1_790_000_000)
                var body: some View {
                    VStack {
                        Text("Controls")
                        Slider(value: $number).told("slider")
                        Slider(value: $number) { Text("Volume") } minimumValueLabel: { Text("0") } maximumValueLabel: { Text("1") }.told("labels")
                        Stepper("Guests", value: $guests).told("stepper")
                        Stepper("Guests", value: $guests).labelsHidden().told("bare stepper")
                        Toggle("On", isOn: $isOn).told("toggle")
                        Toggle("On", isOn: $isOn).labelsHidden().told("bare toggle")
                        DatePicker("Due", selection: $day).told("date")
                        HStack { Text("Left"); Slider(value: $number) }.told("row")
                    }
                }
            }
        """, [["expect", "Controls"]])
        drawn = {item["label"]: item["rect"] for item in layout.positions(trees[0]) if "label" in item}
        told = dict(line.split("|") for line in log if "|" in line)
        self.assertEqual(len(told), 8)
        for name, frame in told.items():
            for mine, python in zip(map(float, frame.split(",")), drawn[name], strict=True):
                self.assertAlmostEqual(mine, python, delta=1.01, msg=name)

    def test_readers_share_the_space_with_pickers_and_page_dots(self):
        log, trees = self.play("""
            struct Root: View {
                @State private var selection = 0
                var choice: some View {
                    Picker("Choice", selection: $selection) {
                        Text("One").tag(0)
                        Text("Two").tag(1)
                    }
                }
                var body: some View {
                    VStack {
                        choice.pickerStyle(.menu).background(Sizes("menu"))
                        choice.pickerStyle(.segmented).background(Sizes("segments"))
                        choice.pickerStyle(.wheel).background(Sizes("wheel"))
                        TabView {
                            Sizes("first")
                            Sizes("second")
                        }.tabViewStyle(.page)
                    }
                }
            }
        """, [["expect", "first"], ["swipe", "first", "left"], ["expect", "second"]])
        found = self.frames(log)
        self.assertEqual(set(found), {"menu", "segments", "wheel", "first", "second"})
        for step, page in ((0, "first"), (2, "second")):
            drawn = {item["label"]: item["rect"] for item in layout.positions(trees[step]) if "label" in item}
            for name in ("menu", "segments", "wheel", page):
                for mine, python in zip(found[name][:4], drawn[name], strict=True):
                    self.assertAlmostEqual(mine, python, delta=1.01, msg=name)

    def test_the_closure_runs_once_with_the_right_size_and_keeps_state(self):
        log, _ = self.play("""
            struct Width: PreferenceKey {
                static let defaultValue: CGFloat = 0
                static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
            }
            struct Inside: View {
                let width: CGFloat
                @State private var taps = 0
                var body: some View {
                    let _ = print("inside \\(Int(width))")
                    Text("Inside \\(Int(width)), \\(taps) taps")
                    Button("Tap") { taps += 1 }
                }
            }
            struct Root: View {
                @State private var narrow = false
                @State private var shows = true
                var body: some View {
                    let _ = print("root")
                    VStack {
                        Button("Narrow") { narrow.toggle() }
                        Button("Hide") { shows.toggle() }
                        if shows {
                            GeometryReader { proxy in
                                let _ = print("closure \\(Int(proxy.size.width))")
                                VStack { Inside(width: proxy.size.width) }
                                    .preference(key: Width.self, value: proxy.size.width)
                                    .onAppear { print("appears") }.onDisappear { print("disappears") }
                                    .onChange(of: proxy.size) { print("changes \\(Int($0.width)) to \\(Int($1.width))") }
                            }.frame(width: narrow ? 200 : 300, height: 100)
                        }
                        Color.gray.frame(width: narrow ? 120 : 160, height: 30)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { print("geometry \\(Int($0))") }
                    }
                    .onPreferenceChange(Width.self) { print("preference \\(Int($0))") }
                    .onAppear { print("root appears") }
                }
            }
        """, [["expect", "Inside 300, 0 taps"], ["tap", "Tap"], ["tap", "Narrow"], ["expect", "Inside 200, 1 taps"],
              ["tap", "Hide"], ["absent", "Inside 200, 1 taps"], ["tap", "Hide"], ["expect", "Inside 200, 0 taps"]])
        self.assertEqual(log, [
            "root", "closure 300", "inside 300", "preference 300", "root appears", "geometry 160", "appears",
            "inside 300",
            "root", "closure 200", "inside 200", "preference 200", "geometry 120", "changes 300 to 200",
            "root", "preference 0", "disappears",
            "root", "closure 200", "inside 200", "preference 200", "appears",
        ])

    def test_a_reader_row_settles_when_the_window_ends_in_its_spacing(self):
        self.play(r"""
            struct Root: View {
                var body: some View {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            Text("Top").frame(height: 196)
                            ForEach(0..<8, id: \.self) { i in
                                GeometryReader { _ in Color.clear }.frame(height: 0)
                                Text("Row \(i)").frame(height: 50)
                            }
                        }
                    }.frame(height: 100)
                }
            }
        """, [["expect", "Top"], ["scroll", "200"], ["expect", "Row 0"], ["scroll", "-200"], ["expect", "Top"]])

    def test_short_readers_are_centered_in_list_rows_after_scrolling(self):
        log, trees = self.play("""
            struct Root: View {
                var body: some View {
                    List(0..<60, id: \\.self) { item in
                        GeometryReader { proxy in
                            let box = proxy.frame(in: .global)
                            let _ = print("frame", item, box.minX, box.minY, box.width, box.height)
                            Box("mark \\(item)")
                            Text("row \\(item)")
                        }
                        .listRowInsets(item == 0 ? nil : EdgeInsets(top: 3, leading: 5, bottom: 7, trailing: 11))
                    }
                }
            }
        """, [["expect", "row 0"], ["scroll", "row 40"], ["expect", "row 40"]])
        found = self.frames(log)
        for step, item in ((0, "0"), (2, "40")):
            drawn = next(node["rect"] for node in layout.positions(trees[step]) if node.get("label") == f"mark {item}")
            for mine, python in zip(found[item], drawn, strict=True):
                self.assertAlmostEqual(mine, python, delta=1.01, msg=item)

    def test_readers_inside_readers_lists_and_sheets(self):
        log, trees = self.play("""
            struct Root: View {
                @State private var sheet = false
                @State private var items = Array(0..<60)
                var body: some View {
                    GeometryReader { outer in
                        VStack(spacing: 0) {
                            GeometryReader { inner in
                                Text("half \\(Int(inner.size.width))")
                            }.frame(width: outer.size.width / 2, height: 40)
                            Button("Sheet") { sheet = true }
                            Button("Drop") { items.removeLast(59) }
                            List(items, id: \\.self) { item in
                                GeometryReader { row in Text("item \\(items[item]) of \\(Int(row.size.width))") }
                            }
                        }
                    }
                    .sheet(isPresented: $sheet) {
                        GeometryReader { Text("sheet \\(Int($0.size.width)) by \\(Int($0.size.height))") }
                            .presentationDetents([.height(300)])
                    }
                }
            }
        """, [["expect", "half 201"], ["expect", "item 0 of 330"], ["scroll", "item 40 of 330"], ["expect", "item 40 of 330"],
              ["tap", "Drop"], ["expect", "item 0 of 330"], ["tap", "Sheet"], ["expect", "sheet 402 by 300"]])
        self.assertEqual(log, [])


if __name__ == "__main__":
    unittest.main()
