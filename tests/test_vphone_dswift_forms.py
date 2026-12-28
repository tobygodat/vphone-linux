"""Drive form controls through real Swift bindings, then check the captured screens."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftForms(unittest.TestCase):
    def run_form(self, source, steps, *, failure=None, locale="en_US.UTF-8"):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            (work / "checks.json").write_text(json.dumps({"edit": steps}))
            proc = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json",
                 "--output", "out", "--jobs", "1"],
                cwd=work, env=dict(os.environ, LC_ALL=locale), capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(proc.returncode, 1 if failure else 0, proc.stdout + proc.stderr)
            run = work / "out/swift-host/0001"
            trace = json.loads((run / "trace.json").read_text())
            if failure:
                self.assertIn(failure, trace["failure"])
                self.assertEqual(trace["completed"], 0)
                return
            self.assertEqual(trace["completed"], len(steps))
            frames = trace["frames"]
            self.assertEqual([f["step"] for f in frames], [
                0, *[i for i, step in enumerate(steps, 1) if step[0] in ("tap", "enter", "submit")],
            ])
            for frame in frames:
                svg = ET.parse(run / f"{frame['step']:03}.svg")
                frame["paint"] = ["".join(e.itertext()) for e in svg.findall(".//{*}text")]
            return frames

    def test_grouped_rows_keep_child_bindings(self):
        frames = self.run_form(r"""
struct Line: View {
    @Binding var count: Int
    @State private var local = 0
    var body: some View {
        Button("Stamp") { count += 1; local += 1 }
        Text("This line: \(local)")
    }
}
struct Root: View {
    @State private var stamps = 0
    var body: some View {
        Form {
            Section { Line(count: $stamps) }
            Section("Production") { Text("Stamps: \(stamps)") }
        }
    }
}
""", [["tap", "Stamp"], ["tap", "Stamp"], ["expect", "This line: 2"], ["expect", "Stamps: 2"]])
        self.assertEqual(frames[-1]["paint"], ["Stamp", "This line: 2", "Production", "Stamps: 2"])
        form, = frames[-1]["tree"]
        self.assertEqual([n["kind"] for n in form["children"]], ["column", "column"])

    def test_currency_uses_complete_localized_numbers(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var cost = 0.0
    var body: some View {
        TextField("Cost", value: $cost, format: .currency(code: "EUR"))
        Text(cost * 2, format: .currency(code: "EUR"))
        Text(40, format: .percent)
        Text(cost, format: .currency(code: "USD").locale(Locale(identifier: "en_US")))
    }
}
""", [
            ["enter", "Cost", "1.204,75"], ["expect", "2.409,50\u00a0€"], ["expect", "$1,204.75"],
            ["enter", "Cost", "4,3xyz"], ["enter", "Cost", "2,2,2"], ["enter", "Cost", "NaN"],
            ["value", "Cost", "1.204,75\u00a0€"], ["enter", "Cost", "6,25\u00a0€"], ["expect", "$6.25"],
        ], locale="de_DE.UTF-8")
        for frame in frames[1:-1]:
            self.assertEqual(frame["paint"], ["1.204,75\u00a0€", "2.409,50\u00a0€", "40\u00a0%", "$1,204.75"])

    def test_drafts_follow_focus_not_the_model(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var rent = 2.5
    @State private var fee = 1.0
    @FocusState private var editingRent: Bool
    @FocusState private var editingFee: Bool
    var body: some View {
        NavigationStack {
            VStack {
                TextField("Rent", value: $rent, format: .currency(code: "USD"))
                    .keyboardType(.decimalPad).focused($editingRent)
                TextField("Fee", value: $fee, format: .currency(code: "USD")).focused($editingFee)
                Text(rent + fee, format: .currency(code: "USD"))
                Button("Waive") { fee = 0 }
            }.toolbar {
                if editingRent { Button("Set rent") { editingRent = false } }
                if editingFee { Button("Set fee") { editingFee = false } }
            }
        }
    }
}
""", [
            ["absent", "Set rent"], ["tap", "Rent"], ["expect", "Set rent"], ["enter", "Rent", "32.1"],
            ["expect", "$33.10"], ["enter", "Rent", "9.x"], ["value", "Rent", "9.x"],
            ["expect", "$33.10"], ["enter", "Fee", "3"], ["absent", "Set rent"], ["expect", "Set fee"],
            ["value", "Rent", "$32.10"], ["expect", "$35.10"], ["tap", "Waive"], ["value", "Fee", "$0.00"],
            ["enter", "Fee", ""], ["tap", "Set fee"], ["absent", "Set fee"], ["value", "Fee", "$0.00"],
            ["expect", "$32.10"],
        ])
        self.assertIn("9.x", frames[3]["paint"])
        self.assertIn("$33.10", frames[3]["paint"])
        self.assertNotIn("9.x", frames[4]["paint"])

    def test_leaving_the_field_ends_editing(self):
        self.run_form(r"""
struct Root: View {
    @State private var cost = 4.0
    @State private var plan = 1
    @State private var locked = false
    @FocusState private var editing: Bool
    var body: some View {
        NavigationStack {
            Form {
                if !locked {
                    TextField("Cost", value: $cost, format: .currency(code: "USD")).focused($editing)
                }
                Toggle("Lock", isOn: $locked)
                Picker("Plan", selection: $plan) { ForEach(1..<4) { Text("Plan \($0)") } }
                    .pickerStyle(.navigationLink)
            }.toolbar { if editing { Button("Done") { editing = false } } }
        }
    }
}
""", [
            ["enter", "Cost", "7.x"], ["expect", "Done"], ["tap", "Plan"], ["tap", "Plan 3"],
            ["absent", "Done"], ["value", "Cost", "$4.00"], ["enter", "Cost", "6"], ["expect", "Done"],
            ["tap", "Lock"], ["absent", "Done"], ["tap", "Lock"], ["absent", "Done"], ["value", "Cost", "$6.00"],
        ])

    def test_one_focus_state_names_several_fields(self):
        self.run_form(r"""
enum Entry: Hashable { case name, note, extra }
struct NoteField: View {
    @Binding var note: String
    @FocusState.Binding var focus: Entry?
    var body: some View {
        TextField("Note", text: $note).focused($focus, equals: .note)
        if focus == .note { Text("Writing a note") }
        Button("To name") { focus = .name }
    }
}
struct NumberField: View {
    @Binding var text: String
    let focus: FocusState<Int?>.Binding
    let number: Int
    var body: some View { TextField("Number \(number)", text: $text).focused(focus, equals: number) }
}
struct Root: View {
    @State private var name = ""
    @State private var note = ""
    @State private var extra = ""
    @State private var numbers = ["", ""]
    @State private var hasExtra = false
    @State private var moves = 0
    @FocusState private var focus: Entry?
    @FocusState private var number: Int?
    var body: some View {
        VStack {
            TextField("Name", text: $name).focused($focus, equals: .name)
            NoteField(note: $note, focus: $focus)
            if hasExtra { TextField("Extra", text: $extra).focused($focus, equals: .extra) }
            ForEach(0..<2) { NumberField(text: $numbers[$0], focus: $number, number: $0) }
            Text("In \(focus.map { "\($0)" } ?? "none"), \(number ?? -1), moved \(moves)")
            Button("Next") { focus = focus == .name ? .note : .name }
            Button("Add") { hasExtra = true; focus = .extra }
            Button("Remove") { hasExtra = false }
            Button("Second number") { number = 1 }
            Button("Done") { focus = nil }
        }.onChange(of: focus) { moves += 1 }
    }
}
""", [
            ["expect", "In none, -1, moved 0"], ["tap", "Name"], ["expect", "In name, -1, moved 1"],
            ["enter", "Note", "a"], ["expect", "In note, -1, moved 2"], ["expect", "Writing a note"],
            ["tap", "To name"], ["absent", "Writing a note"], ["expect", "In name, -1, moved 3"],
            ["tap", "Next"], ["expect", "In note, -1, moved 4"], ["tap", "Second number"], ["expect", "In none, 1, moved 5"],
            ["tap", "Done"], ["expect", "In none, 1, moved 5"], ["enter", "Number 0", "7"], ["expect", "In none, 0, moved 5"],
            ["tap", "Add"], ["expect", "In extra, -1, moved 6"], ["tap", "Remove"], ["expect", "In none, -1, moved 7"],
            ["tap", "Name"], ["tap", "Done"], ["expect", "In none, -1, moved 9"], ["value", "Note", "a"], ["value", "Number 0", "7"],
        ])

    def test_return_submits_the_field(self):
        self.run_form(r"""
enum Entry { case name, code }
struct Root: View {
    @State private var name = ""
    @State private var code = ""
    @State private var chat = ""
    @State private var plain = ""
    @State private var cost = 1.0
    @State private var log = ""
    @FocusState private var focus: Entry?
    @FocusState private var chatting: Bool
    @FocusState private var pricing: Bool
    var body: some View {
        VStack {
            VStack {
                TextField("Name", text: $name).focused($focus, equals: .name).submitLabel(.next)
                SecureField("Code", text: $code).focused($focus, equals: .code)
            }.onSubmit {
                log += focus == .name ? "n" : "c"
                focus = focus == .name && !name.isEmpty ? .code : nil
            }
            TextField("Chat", text: $chat).focused($chatting).onSubmit { log += "<\(chat)>"; chat = ""; chatting = true }
            TextField("Plain", text: $plain).onSubmit { log += "i" }.onSubmit(of: .search) { log += "s" }.onSubmit { log += "o" }
            TextField("Cost", value: $cost, format: .currency(code: "USD")).focused($pricing).onSubmit { log += "$" }
            TextField("Grows", text: $plain, axis: .vertical).onSubmit { log += "never" }
            TextField("Off", text: $plain).onSubmit { log += "never" }.disabled(true)
            Text("Log \(log)")
            Text("Focus \(focus.map { "\($0)" } ?? "none") \(chatting) \(pricing)")
        }
    }
}
""", [
            ["submit", "Name"], ["expect", "Log n"], ["expect", "Focus none false false"],
            ["enter", "Name", "Mara"], ["submit", "Name"], ["expect", "Log nn"], ["expect", "Focus code false false"],
            ["submit", "Code"], ["expect", "Log nnc"], ["expect", "Focus none false false"],
            ["enter", "Chat", "hi"], ["submit", "Chat"], ["expect", "Log nnc<hi>"], ["value", "Chat", ""], ["expect", "Focus none true false"],
            ["submit", "Plain"], ["expect", "Log nnc<hi>io"],
            ["enter", "Cost", "2.5"], ["value", "Cost", "2.5"], ["submit", "Cost"], ["value", "Cost", "$2.50"], ["expect", "Log nnc<hi>io$"],
            ["expect", "Focus none false false"],
        ])
        for step, reason in (["submit", "Go"], "does not support submit"), (["submit", "Notes"], "Return adds a line to Notes"):
            with self.subTest(step=step):
                self.run_form("""
struct Root: View {
    @State private var notes = ""
    var body: some View { VStack { Button("Go") {}; TextField("Notes", text: $notes, axis: .vertical) } }
}
""", [step, ["expect", "Go"]], failure=reason)

    def test_picker_ids_and_navigation(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var yards = 1
    @State private var rate = 35
    var body: some View {
        NavigationStack {
            Form {
                Picker("Yards", selection: $yards) {
                    ForEach(6..<10) { Text("\($0) yd") }
                }
                Picker("Discount", selection: $rate) {
                    ForEach([35, 10, 25], id: \.self) { Text($0, format: .percent) }
                }.pickerStyle(.segmented)
                Picker("Discount", selection: $rate) {
                    ForEach(0..<40) { Text($0, format: .percent) }
                }.pickerStyle(.navigationLink)
                Text("Quote: \((yards + 6) * (100 - rate))")
            }.navigationTitle("Fabric")
        }
    }
}
""", [
            ["value", "Yards", "7 yd"], ["absent", "9 yd"], ["tap", "Yards"], ["tap", "9 yd"],
            ["value", "Yards", "9 yd"], ["tap", "10%"], ["value", "Discount", "10%"],
            ["expect", "Quote: 810"], ["tap", "Discount"], ["absent", "Fabric"], ["tap", "Back"],
            ["expect", "Quote: 810"], ["tap", "Discount"], ["tap", "21%"], ["value", "Discount", "21%"],
            ["expect", "Quote: 711"], ["absent", "Back"], ["tap", "25%"], ["expect", "Quote: 675"],
        ])
        self.assertIn("Quote: 675", frames[-1]["paint"])
        self.assertIn("21%", frames[-3]["paint"])

    def test_picker_requires_text_options(self):
        self.run_form(r"""
struct Root: View {
    @State private var index = 1
    var body: some View {
        Picker("Size", selection: $index) {
            ForEach(1..<4) { i in Button("Set") { index = i } }
        }
    }
}
""", [["tap", "Size"], ["expect", "Set"]], failure="Picker needs one Text")
