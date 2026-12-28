"""Turn a counted form such as `.frame(width:, height:)` into Swift that uses it."""

import re
from collections import Counter

# Sample arguments by (callee, label), then by label. `_` can be a list: first, second, ... unlabeled argument.
TEXT, COLOR, NUMBER, BINDING_BOOL, BINDING_TEXT = 'Text("b")', "Color.red", "4", "Binding.constant(true)", 'Binding.constant("b")'
SAMPLES = {
    "Text": {"_": '"b"', "verbatim": '"b"', "style": ".date", "format": ".number", "tableName": "nil", "comment": "nil"},
    "Button": {"_": '"b"', "action": "{}", "label": '{ Text("b") }', "role": ".cancel", "systemImage": '"star"', "intent": "hole()"},
    "Label": {"_": '"b"', "systemImage": '"star"', "title": '{ Text("b") }', "icon": '{ Image(systemName: "star") }'},
    "Toggle": {"_": '"b"', "isOn": BINDING_BOOL, "label": '{ Text("b") }'},
    "TextField": {"_": '"b"', "text": BINDING_TEXT, "prompt": "nil", "axis": ".vertical", "value": "Binding.constant(1)",
                  "format": ".number", "formatter": "NumberFormatter()", "onCommit": "{}", "onEditingChanged": "{ _ in }"},
    "SecureField": {"_": '"b"', "text": BINDING_TEXT, "onCommit": "{}"},
    "TextEditor": {"text": BINDING_TEXT},
    "Image": {"_": '"Dot"', "systemName": '"star"', "uiImage": "hole()"},
    "Color": {"_": '"b"', "red": "0.5", "green": "0.5", "blue": "0.5", "opacity": "0.5", "white": "0.5", "hue": "0.5",
              "saturation": "0.5", "brightness": "0.5"},
    "ForEach": {"_": "0..<2", "id": "\\.self", "content": '{ _ in Text("b") }'},
    "List": {"_": "0..<2", "id": "\\.self", "selection": "Binding<Int?>.constant(1)"},
    "Section": {"_": '"b"', "header": TEXT, "footer": TEXT},
    "Picker": {"_": '"b"', "selection": "Binding.constant(1)", "label": TEXT, "content": '{ Text("b").tag(1) }'},
    "DatePicker": {"_": '"b"', "selection": "Binding.constant(Date())", "displayedComponents": ".date", "in": "...Date()",
                   "label": '{ Text("b") }'},
    "ColorPicker": {"_": '"b"', "selection": "Binding.constant(Color.red)", "supportsOpacity": "false"},
    "Slider": {"value": "Binding.constant(0.5)", "in": "0...1", "step": "0.1", "onEditingChanged": "{ _ in }"},
    "Stepper": {"_": '"b"', "value": "Binding.constant(1)", "in": "0...9", "step": "1", "onIncrement": "{}", "onDecrement": "{}"},
    "ProgressView": {"_": '"b"', "value": "0.5", "total": "1.0"},
    "Gauge": {"value": "0.5", "in": "0...1"},
    "Menu": {"_": '"b"', "content": '{ Button("b") {} }', "label": '{ Text("b") }', "systemImage": '"star"'},
    "Link": {"_": '"b"', "destination": 'URL(string: "https://example.com")!'},
    "NavigationLink": {"_": '"b"', "destination": TEXT, "label": '{ Text("b") }', "value": "1", "isActive": BINDING_BOOL,
                       "tag": "1", "selection": "Binding<Int?>.constant(1)"},
    "NavigationStack": {"path": "Binding<[Int]>.constant([])"},
    "NavigationSplitView": {"columnVisibility": "Binding.constant(.all)", "preferredCompactColumn": "Binding.constant(.sidebar)"},
    "TabView": {"selection": "Binding.constant(1)"},
    "Tab": {"_": '"b"', "systemImage": '"star"', "value": "1", "role": ".search"},
    "ScrollView": {"_": ".vertical", "showsIndicators": "false", "content": '{ Text("b") }'},
    "GridItem": {"_": ".flexible()", "spacing": NUMBER, "alignment": ".center"},
    "LazyVGrid": {"columns": "[GridItem(.flexible())]", "alignment": ".leading", "spacing": NUMBER},
    "LazyHGrid": {"rows": "[GridItem(.flexible())]", "alignment": ".top", "spacing": NUMBER},
    "Grid": {"horizontalSpacing": NUMBER, "verticalSpacing": NUMBER},
    "ToolbarItem": {"placement": ".automatic", "id": '"b"', "content": '{ Text("b") }'}, "ToolbarItemGroup": {"placement": ".automatic"},
    "Alert": {"title": TEXT, "message": TEXT, "dismissButton": ".default(Text(\"b\"))", "primaryButton": ".cancel()",
              "secondaryButton": ".cancel()"},
    "ActionSheet": {"title": TEXT, "message": TEXT, "buttons": "[.cancel()]"},
    "Gradient": {"colors": "[Color.red, Color.blue]", "stops": "[.init(color: .red, location: 0)]"},
    "LinearGradient": {"colors": "[Color.red, Color.blue]", "gradient": "Gradient(colors: [.red, .blue])", "startPoint": ".top",
                       "endPoint": ".bottom", "stops": "[.init(color: .red, location: 0)]"},
    "RadialGradient": {"colors": "[Color.red, Color.blue]", "gradient": "Gradient(colors: [.red, .blue])", "center": ".center",
                       "startRadius": "0", "endRadius": "9"},
    "AngularGradient": {"colors": "[Color.red, Color.blue]", "gradient": "Gradient(colors: [.red, .blue])", "center": ".center"},
    "RoundedRectangle": {"cornerRadius": NUMBER, "cornerSize": "CGSize(width: 4, height: 4)", "style": ".continuous"},
    "Capsule": {"style": ".continuous"},
    "StrokeStyle": {"lineWidth": NUMBER, "lineCap": ".round", "lineJoin": ".round", "dash": "[4]", "dashPhase": "0", "miterLimit": "1"},
    "EdgeInsets": {"top": NUMBER, "leading": NUMBER, "bottom": NUMBER, "trailing": NUMBER},
    "Angle": {"degrees": "4", "radians": "4"}, "UnitPoint": {"x": "0.5", "y": "0.5"},
    "DragGesture": {"minimumDistance": "0", "coordinateSpace": ".local"}, "LongPressGesture": {"minimumDuration": "1"},
    "TapGesture": {"count": "2"},
    "State": {"initialValue": "1", "wrappedValue": "1"}, "StateObject": {"wrappedValue": "ProbeModel()"},
    "ObservedObject": {"wrappedValue": "ProbeModel()"}, "Published": {"initialValue": "1", "wrappedValue": "1"},
    "Binding": {"_": "Binding<Int>.constant(1)", "get": "{ 1 }", "set": "{ _ in }", "projectedValue": "Binding<Int>.constant(1)"},
    "AnyView": {"_": TEXT}, "UIHostingController": {"rootView": TEXT}, "Spacer": {"minLength": NUMBER},
    "VStack": {"alignment": ".leading", "spacing": NUMBER}, "HStack": {"alignment": ".center", "spacing": NUMBER},
    "ZStack": {"alignment": ".center"}, "LazyVStack": {"alignment": ".leading", "spacing": NUMBER},
    "LazyHStack": {"alignment": ".center", "spacing": NUMBER}, "WindowGroup": {"id": '"b"', "_": '"b"'},
    "AsyncImage": {"url": 'URL(string: "https://example.com")', "scale": "1", "transaction": "Transaction()"},
    "ShareLink": {"preview": 'SharePreview("b")', "item": '"b"', "_": '"b"', "subject": TEXT, "message": TEXT},
    "GroupBox": {"_": '"b"', "label": TEXT}, "DisclosureGroup": {"_": '"b"', "isExpanded": BINDING_BOOL},
    "LabeledContent": {"_": '"b"', "value": '"b"'},
    "ContentUnavailableView": {"_": '"b"', "systemImage": '"star"', "description": TEXT},
    "TimelineView": {"_": ".everyMinute"}, "Font": {"_": "Font.Weight.black"}, "withAnimation": {"_": ".default"},
    "system": {"size": "20", "weight": ".bold", "design": ".default", "_": ".body"},
    "custom": {"_": '"b"', "size": "20", "relativeTo": ".body", "fixedSize": "20"},
    "Animation": {"duration": "1", "response": "1", "dampingFraction": "1", "blendDuration": "0", "delay": "1", "stiffness": "1",
                  "damping": "1", "bounce": "0", "_": "1", "autoreverses": "true"},
    "AnyTransition": {"edge": ".bottom", "scale": "1", "insertion": ".opacity", "removal": ".opacity", "with": ".opacity",
                      "anchor": ".center", "x": "1", "y": "1", "_": ".opacity"},
    # Modifiers
    ".help": {"_": '"b"'}, ".sensoryFeedback": {"_": ".success", "trigger": "1", "condition": "{ _, _ in true }"},
    ".buttonBorderShape": {"_": ".capsule"}, ".colorMultiply": {"_": COLOR}, ".saturation": {"_": "0"}, ".brightness": {"_": "0.5"}, ".contrast": {"_": "2"},
    ".grayscale": {"_": "1"}, ".hueRotation": {"_": ".degrees(90)"}, ".persistentSystemOverlays": {"_": ".hidden"}, ".drawingGroup": {"opaque": "true", "colorMode": ".linear"},
    ".font": {"_": "Font.title"}, ".fontWeight": {"_": "Font.Weight.bold"},
    ".padding": {"_": [NUMBER, NUMBER]}, ".foregroundColor": {"_": COLOR}, ".foregroundStyle": {"_": COLOR}, ".tint": {"_": COLOR},
    ".accentColor": {"_": COLOR}, ".background": {"_": COLOR, "in": "RoundedRectangle(cornerRadius: 4)", "alignment": ".center"},
    ".overlay": {"_": 'Text("c")', "alignment": ".center"}, ".cornerRadius": {"_": NUMBER}, ".border": {"_": COLOR, "width": "2"},
    ".opacity": {"_": "0.5"}, ".shadow": {"color": COLOR, "radius": NUMBER, "x": NUMBER, "y": NUMBER},
    ".fill": {"_": COLOR}, ".stroke": {"_": COLOR, "lineWidth": "2", "style": "StrokeStyle(lineWidth: 2)"},
    ".strokeBorder": {"_": COLOR, "lineWidth": "2", "style": "StrokeStyle(lineWidth: 2)"},
    ".frame": {"alignment": ".leading", "width": "90", "height": "90", "maxWidth": "90", "maxHeight": "90", "minWidth": "90",
               "minHeight": "90", "idealWidth": "90", "idealHeight": "90", "in": ".global"},
    ".aspectRatio": {"_": "1", "contentMode": ".fit"}, ".clipShape": {"_": "Circle()"}, ".mask": {"_": "Circle()", "alignment": ".leading"},
    ".contentShape": {"_": "Rectangle()"}, ".lineLimit": {"_": "1", "reservesSpace": "true"}, ".multilineTextAlignment": {"_": ".center"},
    ".minimumScaleFactor": {"_": "0.5"}, ".lineSpacing": {"_": NUMBER}, ".offset": {"x": NUMBER, "y": NUMBER, "_": ".zero"},
    ".rotationEffect": {"_": ".degrees(90)", "anchor": ".center"}, ".scaleEffect": {"_": "2", "anchor": ".center", "x": "1", "y": "1"},
    ".rotation3DEffect": {"_": ".degrees(9)", "axis": "(x: 0, y: 1, z: 0)", "anchor": ".center", "anchorZ": "0", "perspective": "1"}, ".blur": {"radius": NUMBER, "opaque": "true"}, ".zIndex": {"_": "1"},
    ".position": {"x": NUMBER, "y": NUMBER, "_": ".zero"}, ".disabled": {"_": "true"}, ".tag": {"_": "1"}, ".id": {"_": "1"},
    ".buttonStyle": {"_": ".bordered"}, ".listStyle": {"_": ".plain"}, ".pickerStyle": {"_": ".segmented"},
    ".textFieldStyle": {"_": ".roundedBorder"}, ".toggleStyle": {"_": ".switch"}, ".labelStyle": {"_": ".iconOnly"},
    ".tabViewStyle": {"_": ".page"}, ".navigationViewStyle": {"_": ".stack"}, ".progressViewStyle": {"_": ".circular"},
    ".datePickerStyle": {"_": ".graphical"}, ".menuStyle": {"_": ".automatic"}, ".listRowSeparator": {"_": ".hidden", "edges": ".top"},
    ".navigationTitle": {"_": '"b"'}, ".navigationBarTitle": {"_": '"b"', "displayMode": ".inline"},
    ".navigationBarTitleDisplayMode": {"_": ".inline"}, ".navigationBarHidden": {"_": "true"},
    ".navigationBarBackButtonHidden": {"_": "true"}, ".navigationBarItems": {"leading": TEXT, "trailing": TEXT},
    ".navigationDestination": {"for": "Int.self", "isPresented": BINDING_BOOL, "destination": '{ Text("b") }',
                               "item": "Binding<Int?>.constant(1)"},
    ".keyboardType": {"_": ".decimalPad"}, ".autocapitalization": {"_": ".none"}, ".disableAutocorrection": {"_": "true"},
    ".autocorrectionDisabled": {"_": "true"}, ".textInputAutocapitalization": {"_": ".never"}, ".submitLabel": {"_": ".done"},
    ".textContentType": {"_": ".password"}, ".focused": {"_": "hole()", "equals": "hole()"},
    ".onAppear": {"perform": "{}"}, ".onDisappear": {"perform": "{}"}, ".onTapGesture": {"count": "2", "perform": "{}"},
    ".onLongPressGesture": {"minimumDuration": "1", "perform": "{}"}, ".onSubmit": {"_": "{}", "of": ".search"}, ".task": {"_": "{}", "id": "1", "priority": ".background"},
    ".onChange": {"of": "1", "perform": "{ _ in }", "initial": "true"}, ".onReceive": {"_": "Published(initialValue: 1).projectedValue", "perform": "{ _ in }"},
    ".onDelete": {"perform": "{ _ in }"}, ".onMove": {"perform": "{ _, _ in }"}, ".refreshable": {"action": "{}"},
    ".animation": {"_": ".default", "value": "1", "minimumInterval": "1", "paused": "false"}, ".transition": {"_": ".opacity"}, ".gesture": {"_": "TapGesture()"},
    ".simultaneousGesture": {"_": "TapGesture()"}, ".highPriorityGesture": {"_": "TapGesture()"},
    ".environmentObject": {"_": "ProbeModel()"}, ".environment": {"_": "ProbeStore()"},
    ".preferredColorScheme": {"_": ".dark"}, ".colorScheme": {"_": ".dark"}, ".listRowBackground": {"_": COLOR},
    ".contentMargins": {"_": [".horizontal", "9"], "for": ".scrollContent"},
    ".listRowInsets": {"_": "EdgeInsets()"}, ".edgesIgnoringSafeArea": {"_": ".all"}, ".ignoresSafeArea": {"_": ".all", "edges": ".all"},
    ".accessibilityLabel": {"_": '"b"'}, ".accessibilityHint": {"_": '"b"'}, ".accessibilityValue": {"_": '"b"'},
    ".accessibilityIdentifier": {"_": '"b"'}, ".accessibilityHidden": {"_": "true"}, ".accessibility": {"label": TEXT, "identifier": '"b"', "hidden": "true"},
    ".accessibilityElement": {"children": ".combine"}, ".accessibilityAddTraits": {"_": ".isButton"},
    ".searchable": {"text": BINDING_TEXT, "isPresented": BINDING_BOOL, "prompt": '"b"', "placement": ".automatic"}, ".matchedGeometryEffect": {"id": "1", "in": "Namespace().wrappedValue"},
    ".modifier": {"_": "ProbeModifier()"}, ".fixedSize": {"horizontal": "true", "vertical": "false"}, ".layoutPriority": {"_": "1"},
    ".symbolEffect": {"_": ".pulse", "options": ".repeating", "value": "1", "isActive": "true"},
    ".symbolRenderingMode": {"_": ".multicolor"}, ".renderingMode": {"_": ".template"}, ".imageScale": {"_": ".large"},
    ".presentationDetents": {"_": "[.medium]", "selection": ".constant(.medium)"}, ".height": {"_": "200"}, ".degrees": {"_": "30"}, ".fraction": {"_": "0.5"},
    ".presentationDragIndicator": {"_": ".visible"}, ".presentationCornerRadius": {"_": NUMBER}, ".presentationBackground": {"_": COLOR},
    ".interactiveDismissDisabled": {"_": "true"}, ".previewLayout": {"_": ".fixed(width: 9, height: 9)"}, ".previewDevice": {"_": '"iPhone 11"'}, ".previewDisplayName": {"_": '"b"'},
    ".previewInterfaceOrientation": {"_": ".portrait"}, ".onOpenURL": {"perform": "{ _ in }"}, ".statusBar": {"hidden": "true"},
    ".keyboardShortcut": {"_": ".defaultAction", "modifiers": ".command"}, ".trim": {"from": "0", "to": "1"},
    ".toolbar": {"content": '{ ToolbarItem { Text("b") } }', "_": ".hidden", "for": ".navigationBar"},
    ".tabItem": {"_": '{ Text("b") }'}, ".controlSize": {"_": ".large"}, ".allowsHitTesting": {"_": "false"},
    ".truncationMode": {"_": ".tail"}, ".tracking": {"_": "1"}, ".kerning": {"_": "1"}, ".textCase": {"_": ".uppercase"},
    ".fontDesign": {"_": ".rounded"}, ".bold": {"_": "true"}, ".italic": {"_": "true"}, ".underline": {"_": "true", "color": COLOR},
    ".hidden": {}, ".navigationSplitViewStyle": {"_": ".balanced"}, ".navigationSplitViewColumnWidth": {"_": "200", "min": "200", "ideal": "240", "max": "320"},
    ".textSelection": {"_": ".enabled"}, ".indexViewStyle": {"_": ".page"}, "Path": {"_": "CGRect.zero"},
    ".blendMode": {"_": ".multiply"}, ".badge": {"_": "1"}, ".scrollContentBackground": {"_": ".hidden"},
    ".move": {"to": "CGPoint.zero"}, ".addLine": {"to": "CGPoint.zero"}, ".addRect": {"_": "CGRect.zero"},
    ".addArc": {"center": ".zero", "radius": "1", "startAngle": ".zero", "endAngle": ".zero", "clockwise": "true"},
    ".scrollTo": {"_": "1", "anchor": ".top"},
    "withTransaction": {"_": "Transaction()"}, ".contentTransition": {"_": ".opacity"}, ".redacted": {"reason": ".placeholder"},
    ".scrollDismissesKeyboard": {"_": ".immediately"}, ".scrollIndicators": {"_": ".hidden"}, ".scrollDisabled": {"_": "true"},
    ".scrollBounceBehavior": {"_": ".basedOnSize"}, ".swipeActions": {"edge": ".leading", "allowsFullSwipe": "false"}, ".symbolVariant": {"_": ".fill"},
    ".accessibilityAction": {"_": [".escape", "{}"], "named": '"b"'}, ".accessibilityRemoveTraits": {"_": ".isButton"},
    ".strikethrough": {"_": "true", "color": COLOR}, ".statusBarHidden": {"_": "true"}, ".statusBar": {"hidden": "true"}, ".onOpenURL": {"perform": "{ _ in }"},
    ".keyboardShortcut": {"_": ".defaultAction", "modifiers": ".command"}, ".toolbarTitleDisplayMode": {"_": ".inline"},
    ".toolbarVisibility": {"_": ".hidden", "for": ".navigationBar"}, ".inset": {"by": NUMBER}, ".headerProminence": {"_": ".increased"},
    ".deleteDisabled": {"_": "true"}, ".contextMenu": {"menuItems": '{ Button("b") {} }'}, ".baselineOffset": {"_": NUMBER},
    ".allowsTightening": {"_": "true"},
    # Values written with a dot, such as `.rect(cornerRadius:)`
    ".rect": {"cornerRadius": NUMBER, "style": ".circular", "topLeadingRadius": NUMBER, "topTrailingRadius": NUMBER,
              "bottomLeadingRadius": NUMBER, "bottomTrailingRadius": NUMBER},
    ".linearGradient": {"colors": "[Color.red, Color.blue]", "startPoint": ".top", "endPoint": ".bottom"},
    ".angularGradient": {"colors": "[Color.red, Color.blue]", "center": ".center", "startAngle": ".zero", "endAngle": ".degrees(90)"},
    ".periodic": {"from": "Date()", "by": "1"}, ".page": {"indexDisplayMode": ".never", "backgroundDisplayMode": ".always"},
    ".navigationBarDrawer": {"displayMode": ".always"}, ".numericText": {"value": "1", "countsDown": "true"}, ".radians": {"_": "1"},
    ".impact": {"weight": ".heavy"}, ".speed": {"_": "2"},
}
ENVIRONMENT = {
    "editMode": ".constant(.active)", "locale": 'Locale(identifier: "de")', "dynamicTypeSize": ".accessibility1", "horizontalSizeClass": ".regular",
    "layoutDirection": ".rightToLeft", "openURL": "OpenURLAction { _ in .handled }",
    "_accessibilityReduceMotion": "true", "isScrollEnabled": "false", "multilineTextAlignment": ".center", "self": "EnvironmentValues()",
}
ACTIONS = {
    ".onTapGesture", ".onAppear", ".onDisappear", ".task", ".onChange", ".onReceive", ".onDelete", ".onMove", ".refreshable",
    ".onSubmit", ".onLongPressGesture", ".onEnded", ".onChanged", ".onOpenURL", ".onHover", ".swipeAction", "withAnimation",
    ".onPreferenceChange", ".updating", "EditButton", ".onDrag", ".onScrollGeometryChange", ".onGeometryChange",
    ".accessibilityAction", ".onContinueUserActivity", ".onKeyPress", "Path", "Canvas",
}
CONTENT = {
    ".toolbar": 'ToolbarItem { Text("b") }', "Picker": 'Text("b").tag(1)', "Menu": 'Button("b") {}',
    ".contextMenu": 'Button("b") {}',
    ".swipeActions": 'Button("b") {}', "WindowGroup": 'Text("b")', "TabView": 'Text("b").tabItem { Text("b") }', "Binding": "1",
}
STACKS = {"VStack", "HStack", "LazyVStack", "LazyHStack"}
RECEIVERS = {
    ".buttonStyle": 'Button("a") {}', ".disabled": 'Button("a") {}', ".controlSize": 'Button("a") {}',
    ".textFieldStyle": 'TextField("a", text: Binding.constant("b"))', ".keyboardType": 'TextField("a", text: Binding.constant("b"))',
    ".contentMargins": 'List { Text("a") }', ".cornerRadius": 'Text("a").background(Color.red)', ".tint": 'Button("a") {}.buttonStyle(.borderedProminent)',
    ".autocapitalization": 'TextField("a", text: Binding.constant("b"))', ".toggleStyle": 'Toggle("a", isOn: Binding.constant(true))',
}
INSIDE = {".navigationTitle", ".navigationBarTitle", ".navigationBarTitleDisplayMode", ".navigationBarItems", ".navigationBarHidden",
          ".toolbar", "ToolbarItem", "ToolbarItemGroup"}
# These open a screen that covers the view they are used on.
OPENERS = {".sheet", ".fullScreenCover", ".popover", ".alert", ".confirmationDialog", ".actionSheet"}
# These change the sheet that they are used in.
ON_SHEETS = re.compile(r"\.presentation[A-Z]|\.interactiveDismissDisabled")
# Behavior that a drawing can't show: Swift for the whole view, then steps for swift-host/run.
TAP = 'struct P: View { @State var on = false; var body: some View { VStack { %s; Text(on ? "yes" : "no") } } }'
YES = [["expect", "no"], ["tap", "b"], ["expect", "yes"]]
MODEL = """final class M: ObservableObject { @Published var n = 0 }
struct P: View { @StateObject var m = M(); var body: some View { VStack { Button("b") { m.n = 1 }; Text(m.n == 1 ? "yes" : "no") } } }"""
RECEIVE = """final class M: ObservableObject { @Published var n = 0 }
struct P: View { @StateObject var m = M(); @State var on = false; var body: some View { VStack {
Button("b") { m.n = 1 }; Text(on ? "yes" : "no").onReceive(%s } } }"""
CHILD = """struct C: View { @Binding var v: Bool; var body: some View { Toggle("b", isOn: $v) } }
struct P: View { @State var on = false; var body: some View { VStack { C(v: $on); Text(on ? "yes" : "no") } } }"""
OBSERVED = """final class M: ObservableObject { @Published var n = 0; @Published var on = false }
struct C: View { @ObservedObject var v: M; var body: some View { %s; Text(v.n == 1 || v.on ? "yes" : "no") } }
struct P: View { @StateObject var m = M(); var body: some View { C(v: m) } }"""
OUTER = """final class M: ObservableObject { @Published var n = 0; @Published var on = false }
struct C: View { @EnvironmentObject var v: M; var body: some View { %s; Text(v.n == 1 || v.on ? "yes" : "no") } }
struct P: View { @StateObject var m = M(); var body: some View { VStack { C() }.environmentObject(m) } }"""
STORE = """@Observable final class M { var n = 0; var on = false }
struct C: View { @Environment(M.self) var v; var body: some View { Button("b") { v.n = 1 }; Text(v.n == 1 ? "yes" : "no") } }
struct P: View { @State var m = M(); var body: some View { VStack { C() }.environment(m) } }"""
READ = """struct C: View { @Environment(%s) var v; var body: some View { Text(%s ? "yes" : "no") } }
struct P: View { @State var on = false; var body: some View { VStack { Button("b") { on = true }; C()%s } } }"""
SCHEME = (READ % ("\\.colorScheme", "v == .dark", ".environment(\\.colorScheme, on ? .dark : .light)"), YES)
LEVEL = (READ % ("\\.level", "v == 2", ".environment(\\.level, on ? 2 : 1)"), YES)
CLOSE = """struct C: View { @Environment(\\.%s) var v; var body: some View { Button("b") { %s() } } }
struct P: View { var body: some View { NavigationStack { NavigationLink("open") { C() } } } }"""
CLOSED = [["tap", "open"], ["absent", "open"], ["tap", "b"], ["expect", "open"]]
TINTED = """struct C: ViewModifier { @State var on = false; func body(content: Content) -> some View { Button("b") { on = true }; if on { content } } }
struct P: View { var body: some View { VStack { Text("yes").modifier(C()) } } }"""
SHOWS = [["absent", "yes"], ["tap", "b"], ["expect", "yes"]]
BINDABLE = """@Observable final class M { var on = false }
struct C: View { @Bindable var v: M; var body: some View { Toggle("b", isOn: $v.on) } }
struct P: View { @State var m = M(); var body: some View { VStack { C(v: m); Text(m.on ? "yes" : "no") } } }"""
FIELD = """struct M { var on = false }
struct C: View { @Binding var v: M; var body: some View { Toggle("b", isOn: $v.on) } }
struct P: View { @State var m = M(); var body: some View { VStack { C(v: $m); Text(m.on ? "yes" : "no") } } }"""
FRESH = """struct C: View { @State var n = 0; var body: some View { Button("add") { n += 1 }; Text("n \\(n)") } }
struct P: View { @State var on = false; var body: some View { VStack { Button("b") { on = true }; VStack { C() }.id(on) } } }"""
SAVED = """struct C: View { @AppStorage("probe") var v = 1; var body: some View { Text(v == 2 ? "yes" : "no") } }
struct P: View { @AppStorage("probe") var v = 1; var body: some View { VStack { Button("b") { v += 1 }; C() } } }"""
WRITES = """struct P: View { @State var on = false; @State var seen = 0; var body: some View { VStack { Button("b") { on = true }
VStack { Text("a").preference(key: Total.self, value: 2); Text("c").preference(key: Total.self, value: on ? 3 : 1) }
.onPreferenceChange(Total.self%s; Text(seen == 5 ? "yes" : "no") } } }"""
WATCH = """struct P: View { @State var n = 0; @State var seen = 0; var body: some View { VStack { Button("b") { n = 1 }
Text(seen == 1 ? "yes" : "no")%s } } }"""
BEHAVIOR = {
    ".environmentObject(_:)": (OUTER % 'Button("b") { v.n = 1 }', YES), "@EnvironmentObject": (OUTER % 'Button("b") { v.n = 1 }', YES),
    "$EnvironmentObject.member": (OUTER % 'Toggle("b", isOn: $v.on)', YES),
    ".environment(_:)": (STORE, YES), "@Environment(_:)": (STORE, YES),
    ".environment(_: \\.colorScheme, _:)": SCHEME, "@Environment(\\.colorScheme)": SCHEME, ".environment(_ .dark)": SCHEME,
    ".environment(_: \\.custom, _:)": LEVEL, "@Environment(\\.custom)": LEVEL, ": EnvironmentKey": LEVEL,
    "@Environment(\\.isEnabled)": (READ % ("\\.isEnabled", "!v", ".disabled(on)"), YES),
    "@Environment(\\.dismiss)": (CLOSE % ("dismiss", "v"), CLOSED),
    "@Environment(\\.presentationMode)": (CLOSE % ("presentationMode", "v.wrappedValue.dismiss"), CLOSED),
    ".modifier(_:)": (TINTED, SHOWS), ": ViewModifier": (TINTED, SHOWS),
    "$Bindable.member": (BINDABLE, YES), "$Binding.member": (FIELD, YES), "$State.member": (FIELD, YES),
    ".id(_:)": (FRESH, [["tap", "add"], ["expect", "n 1"], ["tap", "b"], ["expect", "n 0"]]),
    "@AppStorage(_:)": (SAVED, YES),
    ".preference(key:, value:)": (WRITES % ") { seen = $0 }", YES), ".onPreferenceChange(_:) {1}": (WRITES % ") { seen = $0 }", YES),
    ".onPreferenceChange(_:, perform:)": (WRITES % ", perform: { seen = $0 })", YES), ": PreferenceKey": (WRITES % ") { seen = $0 }", YES),
    ".onChange(of:) {2}": (WATCH % ".onChange(of: n) { old, new in seen = new - old }", YES),
    ".onChange(of:) {1}": (WATCH % ".onChange(of: n) { new in seen = new }", YES),
    ".onChange(of:) {}": (WATCH % ".onChange(of: n) { seen = n }", YES),
    ".onChange(of:, perform: {1})": (WATCH % ".onChange(of: n, perform: { new in seen = new })", YES),
    ".onChange(of:, _: {2})": (WATCH % ".onChange(of: n, { old, new in seen = new - old })", YES),
    ".onChange(of:, initial:) {2}": (WATCH % ".onChange(of: n, initial: true) { old, new in seen = new }", YES),
    ".task {}": ('struct P: View { @State var on = false; var body: some View { Text(on ? "yes" : "no").task { on = true } } }', [["expect", "yes"]]),
    ".task(id:) {}": (WATCH % ".task(id: n) { seen = n }", YES),
    "@ObservedObject": (OBSERVED % 'Button("b") { v.n = 1 }', YES),
    "$ObservedObject.member": (OBSERVED % 'Toggle("b", isOn: $v.on)', YES),
    "$StateObject.member": (MODEL.replace("n = 0", "on = false").replace('Button("b") { m.n = 1 }', 'Toggle("b", isOn: $m.on)').replace("m.n == 1", "m.on"), YES),
    "Button(_:) {}": (TAP % 'Button("b") { on = true }', YES),
    "Button(_:, action:)": (TAP % 'Button("b", action: { on = true })', YES),
    "Button(action:) {}": (TAP % 'Button(action: { on = true }) { Text("b") }', YES),
    "Button {} label: {}": (TAP % 'Button { on = true } label: { Text("b") }', YES),
    "Button(action:, label:)": (TAP % 'Button(action: { on = true }, label: { Text("b") })', YES),
    ".onTapGesture {}": (TAP % 'Text("b").onTapGesture { on = true }', YES),
    ".onTapGesture(perform:)": (TAP % 'Text("b").onTapGesture(perform: { on = true })', YES),
    "Toggle(_:, isOn:)": (TAP % 'Toggle("b", isOn: $on)', YES),
    "Toggle(isOn:) {}": (TAP % 'Toggle(isOn: $on) { Text("b") }', YES),
    "$State": (TAP % 'Toggle("b", isOn: $on)', YES),
    "@State =": (TAP % 'Button("b") { on = true }', YES),
    "@Binding": (CHILD, YES), "$Binding": (CHILD, YES), "type Binding": (CHILD, YES),
    "@StateObject": (MODEL, YES), "@Published =": (MODEL, YES), ": ObservableObject": (MODEL, YES),
    ".onReceive(_:) {1}": (RECEIVE % "m.$n) { on = $0 == 1 }", YES),
    ".onReceive(_:, perform: {1})": (RECEIVE % "m.$n, perform: { on = $0 == 1 })", YES),
    "TextField(_:, text:)": (
        'struct P: View { @State var t = ""; var body: some View { VStack { TextField("b", text: $t); Text("got " + t) } } }',
        [["enter", "b", "x"], ["expect", "got x"]]),
    "Binding(get:, set: {1})": (TAP % 'Toggle("b", isOn: Binding(get: { on }, set: { on = $0 }))', YES),
    "NavigationLink(destination:) {}": (
        'struct P: View { var body: some View { NavigationView { NavigationLink(destination: Text("yes")) { Text("b") } } } }',
        [["absent", "yes"], ["tap", "b"], ["expect", "yes"]]),
    "NavigationLink(_:, destination:)": (
        'struct P: View { var body: some View { NavigationView { NavigationLink("b", destination: Text("yes")) } } }',
        [["absent", "yes"], ["tap", "b"], ["expect", "yes"]]),
    "NavigationLink {} label: {}": (
        'struct P: View { var body: some View { NavigationStack { NavigationLink { Text("yes") } label: { Text("b") } } } }',
        [["absent", "yes"], ["tap", "b"], ["expect", "yes"]]),
    ".accessibilityIdentifier(_:)": (TAP % 'Button("z") { on = true }.accessibilityIdentifier("b")', YES),
    ".focused(_:)": (
        'struct P: View { @State var t = ""; @FocusState var on: Bool; var body: some View '
        '{ VStack { TextField("b", text: $t).focused($on); if on { Text("yes") } } } }', [["absent", "yes"], ["enter", "b", "x"], ["expect", "yes"]]),
    "ForEach(_:) {1}": ('struct P: View { var body: some View { ForEach(0..<2) { Text("row \\($0)") } } }', [["expect", "row 1"]]),
    "ForEach(_:, id:) {1}": (
        'struct P: View { var body: some View { ForEach([5, 6], id: \\.self) { Text("row \\($0)") } } }', [["expect", "row 6"]]),
}
# Forms that pass their probe but differ from Apple's documented behavior in a way the probe can't see.
SCHEME_NOTE = "views can read it, but the drawing stays light"
# Four APIs were here because every view was redrawn. These show that only the views observing a model run now:
#   @StateObject, @ObservedObject, $ObservedObject.member, @Published =, : ObservableObject
#       ObservedModels in swiftui-reference, and test_objects_run_only_the_views_that_observe_them
#   $StateObject.member, $StateObject, $ObservedObject, @Published without a value or with an optional one
#       test_objects_run_only_the_views_that_observe_them in tests/test_vphone_dswift_redraws.py
NOTES = {
    "Image": "draws the symbol's name, not its artwork", "List": "draws a plain column: no scrolling, separators or styles",
    "Text(style: .relative)": "worded as in Apple's documentation, and does not count on",
    "NavigationView": "one column, no split view or deep links",
    "@Environment(\\.editMode)": "always nil", "@Environment(\\.dynamicTypeSize)": "text keeps its size",
    ".environment(_: \\.colorScheme, _:)": SCHEME_NOTE, ".environment(_ .dark)": SCHEME_NOTE,
    **{name: "jumps to the final screen, with nothing in between" for name in (
        "Animation", "AnyTransition", "Transaction", "withAnimation", "withTransaction", ".animation", ".transition", ".contentTransition",
        "type Animation", "type AnyTransition", "type Transaction")},
    ".symbolEffect": "the symbol draws at rest and does not move",
    **{f"Font.custom({labels})": "uses bundled files, not iOS fonts or fonts registered at run time"
       for labels in ("_:, size:", "_:, size:, relativeTo:", "_:, fixedSize:")},
}
# Forms whose receiver or place the general probe can't guess, each in the place where apps write it.
ANIMATED = 'Toggle("b", isOn: Binding.constant(true).animation())'
USES = {
    ".animation()": ANIMATED, "Animation.none": 'Text("b").animation(.none, value: 1)', "Font.Weight.none": 'Text("b").fontWeight(.none)',
    ".isDetailLink(_:)": 'NavigationLink("b", destination: Text("c")).isDetailLink(false)',
    ".cancel(_:)": "[Alert.Button.cancel(Text(\"b\"))]", ".cancel(_:) {}": "[Alert.Button.cancel(Text(\"b\")) {}]",
    ".cancel(_:, action:)": "[Alert.Button.cancel(Text(\"b\"), action: {})]",
    ".custom(relativeTo: .largeTitle)": 'Font.custom("b", size: 20, relativeTo: .largeTitle)',
    ".environment(.constant(_:))": 'Text("b").environment(\\.editMode, .constant(.active))',
    ".environment(_: \\.defaultMinListRowHeight, _:)": 'List { Text("b") }.environment(\\.defaultMinListRowHeight, 90)',
    ".environment(_ .center)": 'Text("b").environment(\\.multilineTextAlignment, .center)',
    ".environment(_ .leftToRight)": 'Text("b").environment(\\.layoutDirection, .leftToRight)',
    ".environment(_ .rightToLeft)": 'Text("b").environment(\\.layoutDirection, .rightToLeft)',
    ".init(animation: .bouncy(duration:))": "Transaction(animation: .bouncy(duration: 1))",
    ".init(buttons: .cancel())": 'ActionSheet(title: Text("b"), buttons: [.cancel()])',
    ".init(buttons: .destructive(_:, action:))": 'ActionSheet(title: Text("b"), buttons: [.destructive(Text("c"), action: {})])',
    ".background(.shadow(_:))": 'Text("b").background(.shadow(.drop(radius: 4)))',
    "withTransaction(_:, _:)": "withTransaction(Transaction(), {})",
    ".onContinueUserActivity(_:) {1}": 'Text("b").onContinueUserActivity("c") { _ in }',
    ".onContinueUserActivity(_:, perform:)": 'Text("b").onContinueUserActivity("c", perform: { _ in })',
}
# Values that are written inside another call, with the arguments around them.
INSIDE_CALLS = {
    ".linearGradient": ("Rectangle().fill(.linearGradient(%s))", {"colors": "[.red, .blue]", "startPoint": ".top", "endPoint": ".bottom"}),
    ".navigationBarDrawer": ('Text("b").searchable(text: Binding.constant(""), placement: .navigationBarDrawer(%s))', {"displayMode": ".always"}),
}
PAGES = {"indexDisplayMode": 'TabView { Text("b") }.tabViewStyle(.page(%s))', "backgroundDisplayMode": 'TabView { Text("b") }.indexViewStyle(.page(%s))'}
# When the general probe fails, a narrower spelling that the host does accept makes the form partial.
NARROW = {
    ".resizable()": ('_ = Image(systemName: "star").resizable().frame(width: 9, height: 9)', "only when followed by .frame(width:height:)"),
    ".toolbar {}": ('_ = Text("a").toolbar { ToolbarItemGroup(placement: .navigationBarLeading) { Text("b") } }',
                    "only leading and trailing ToolbarItemGroup"),
    "Picker(_:, selection:) {}": (
        '_ = Picker("a", selection: Binding.constant(1)) { ForEach(0..<2) { Text("\\($0)") } }', "only ForEach options"),
    "Picker(_:, selection:, content:)": (
        '_ = Picker("a", selection: Binding.constant(1)) { ForEach(0..<2) { Text("\\($0)") } }', "only ForEach options"),
    ".pickerStyle(_:)": (
        '_ = Picker("a", selection: Binding.constant(1)) { ForEach(0..<2) { Text("\\($0)") } }.pickerStyle(.segmented)', "only on a Picker with ForEach options"),
    ".pickerStyle(.segmented)": (
        '_ = Picker("a", selection: Binding.constant(1)) { ForEach(0..<2) { Text("\\($0)") } }.pickerStyle(.segmented)', "only on a Picker with ForEach options"),
    ".pickerStyle(.navigationLink)": (
        '_ = Picker("a", selection: Binding.constant(1)) { ForEach(0..<2) { Text("\\($0)") } }.pickerStyle(.navigationLink)', "only on a Picker with ForEach options"),
    "ToolbarItemGroup(placement:) {}": (
        '_ = Text("a").toolbar { ToolbarItemGroup(placement: .navigationBarTrailing) { Text("b") } }', "only navigationBarLeading and navigationBarTrailing"),
    "Text(_:, format:)": (
        '_ = Text(1.0, format: .currency(code: "USD"))', "only currency and whole percent"),
    "TextField(_:, value:, format:)": (
        '_ = TextField("a", value: Binding.constant(1.0), format: .currency(code: "USD"))', "only currency"),
    ".edgesIgnoringSafeArea(_:)": ("_ = Color.red.edgesIgnoringSafeArea(.all)", "only .all, on Color and LinearGradient"),
    ".edgesIgnoringSafeArea(.all)": ("_ = Color.red.edgesIgnoringSafeArea(.all)", "only on Color and LinearGradient"),
    ".shadow(radius:)": ('_ = Text("a").background(Color.red.cornerRadius(4).shadow(radius: 4))', "only on a rounded background color"),
    ".symbolRenderingMode(.multicolor)": (
        '_ = Image(systemName: "star").resizable().frame(width: 9, height: 9).symbolRenderingMode(.multicolor)', "only on a sized image"),
    ".symbolRenderingMode(_:)": (
        '_ = Image(systemName: "star").resizable().frame(width: 9, height: 9).symbolRenderingMode(.multicolor)', "only on a sized image"),
}
IMAGE = {"resizable", "renderingMode", "interpolation", "antialiased"}
SHAPE = {"fill", "stroke", "strokeBorder", "trim", "inset", "path"}
GESTURE = {"onEnded", "onChanged", "updating", "sequenced", "simultaneously"}
PATH = {"move", "addLine", "addArc", "addCurve", "addQuadCurve", "addRect", "addEllipse", "addPath", "addRoundedRect", "addLines", "closeSubpath"}
ROWS = {"onDelete", "onMove", "onInsert", "deleteDisabled", "moveDisabled"}
NAMED = {"Color": "Color.red", "Font": "Font.body", "Animation": "Animation.default", "AnyTransition": "AnyTransition.opacity"}
# The color and image that the probes name, as an app's asset catalog has them.
ASSETS = {
    "Brand.colorset/Contents.json": """{"colors": [{"idiom": "universal", "color": {"color-space": "srgb",
        "components": {"red": "0.2", "green": "0.4", "blue": "0.6", "alpha": "1"}}}], "info": {"author": "xcode", "version": 1}}""",
    "Dot.imageset/Contents.json": """{"images": [{"idiom": "universal", "filename": "dot.svg"}], "info": {"author": "xcode", "version": 1}}""",
    "Dot.imageset/dot.svg": """<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"><rect width="30" height="20"/></svg>""",
}
# Where to use a value so that a drawing shows it, and other values to compare it with.
SHOWN = {
    "Color": ('Text("a").foregroundColor({})', ("Color.red", "Color.blue")),
    "Font": ('Text("a").font({})', ("Font.largeTitle", "Font.caption")),
    "Font.Weight": ('Text("a").font(.system(size: 20, weight: {}))', ("Font.Weight.regular", "Font.Weight.bold")),
    "Font.Design": ('Text("a").font(.system(size: 20, design: {}))', ("Font.Design.default",)),
    "Font.TextStyle": ('Text("a").font(.system({}))', ("Font.TextStyle.largeTitle", "Font.TextStyle.caption")),
}
FILLS = {"Color": "Color.red", "RoundedRectangle": "RoundedRectangle(cornerRadius: 4)",
         "LinearGradient": "LinearGradient(gradient: Gradient(colors: [.red, .blue]), startPoint: .top, endPoint: .bottom)",
         "RadialGradient": "RadialGradient(gradient: Gradient(colors: [.red, .blue]), center: .center, startRadius: 0, endRadius: 9)",
         "AngularGradient": "AngularGradient(gradient: Gradient(colors: [.red, .blue]), center: .center)",
         "UnevenRoundedRectangle": "UnevenRoundedRectangle(topLeadingRadius: 4)"}
KINDS = {"view": 'Text("c")', "shape": "RoundedRectangle(cornerRadius: 4)", "gradient": FILLS["LinearGradient"]}
CONFORMANCES = {
    "View": 'struct P: View { var body: some View { Text("b") } }',
    "App": 'struct R: View { var body: some View { Text("b") } }\n    struct P: App { var body: some Scene { WindowGroup { R() } } }',
    "PreviewProvider": 'struct P: PreviewProvider { static var previews: some View { Text("b") } }',
    "ObservableObject": "class P: ObservableObject {}",
    "ViewModifier": "struct P: ViewModifier { func body(content: Content) -> some View { content.padding() } }",
    "ButtonStyle": "struct P: ButtonStyle { func makeBody(configuration: Configuration) -> some View "
                   "{ configuration.label.opacity(configuration.isPressed ? 0.5 : 1) } }",
    "Shape": "struct P: Shape { func path(in rect: CGRect) -> Path { Path() } }",
    "PreferenceKey": "struct P: PreferenceKey { static let defaultValue = 0; static func reduce(value: inout Int, nextValue: () -> Int) {} }",
    "EnvironmentKey": "struct P: EnvironmentKey { static let defaultValue = 0 }",
}
WRAPPERS = {
    "@State =": "@State var v = 1", "@State ?": "@State var v: Int?", "@State": "@State var v: Int\n    init(v: Int) { _v = State(initialValue: v) }",
    "@Binding": "@Binding var v: Int", "@StateObject": "@StateObject var v = ProbeModel()",
    "@ObservedObject": "@ObservedObject var v: ProbeModel", "@EnvironmentObject": "@EnvironmentObject var v: ProbeModel",
    "@Bindable": "@Bindable var v: ProbeStore", "@FocusState": "@FocusState var v: Bool", "@Namespace": "@Namespace var v",
    "@ViewBuilder": '@ViewBuilder var v: some View { Text("b") }', "@AppStorage(_:)": '@AppStorage("b") var v = 1',
    "@SceneStorage(_:)": '@SceneStorage("b") var v = 1', "@GestureState": "@GestureState var v = 1", "@ScaledMetric": "@ScaledMetric var v = 1.0",
    "@Environment(_:)": "@Environment(ProbeStore.self) var v",
}
PRELUDE = """import Foundation
import Observation
import SwiftUI

func hole<T>() -> T { fatalError() }
struct ProbeItem: Identifiable { let id: Int }
struct ProbeError: LocalizedError { var errorDescription: String? { "yes" } }
class ProbeModel: ObservableObject { var text = "b" }
@Observable final class ProbeStore { var text = "b" }
"""
MODIFIER = "import SwiftUI\nstruct ProbeModifier: ViewModifier { func body(content: Content) -> some View { content } }\n"
KEYS = """struct Level: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues { var level: Int { get { self[Level.self] } set { self[Level.self] = newValue } } }
struct Total: PreferenceKey { static let defaultValue = 0; static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() } }
"""
CUSTOM_KEY = "import SwiftUI\nextension EnvironmentValues { var custom: Int { get { 1 } set {} } }\n"


class Form:
    """A parsed form: callee, arguments as (label, value) and trailing closures as (label, parameters)."""

    def __init__(self, text):
        self.text, self.pos = text, 0
        self.name = re.match(r"\.?\w+(?:\(\)\.\w+|\.\w+)*", text)[0]
        self.pos = len(self.name)
        self.arguments = self.parenthesized() if text.startswith("(", self.pos) else None
        self.closures = []
        for match in re.finditer(r" (?:(\w+): )?\{([0-9$]?)\}", text[self.pos:]):
            self.closures.append((match[1], match[2]))

    def parenthesized(self):
        start, depth = self.pos + 1, 0
        parts, current = [], ""
        for self.pos in range(self.pos, len(self.text)):
            char = self.text[self.pos]
            depth += char in "({"
            depth -= char in ")}"
            if depth == 0:
                break
            if depth == 1 and char == ",":
                parts.append(current)
                current = ""
            elif self.pos >= start:
                current += char
        self.pos += 1
        result = []
        for part in [p.strip() for p in [*parts, current] if p.strip()]:
            if part.startswith("."):
                result.append(("_", part))
            elif part.startswith("_ "):
                count = len(re.match(r"(?:_ )+", part)[0]) // 2
                result.append(("_" * (count + 1), part[2 * count:]))
            else:
                label, _, value = part.partition(":")
                result.append((label, value.strip()))
        return result

    @property
    def labels(self):
        return [label for label, _ in self.arguments or []]


def unit(form):
    """The API a form belongs to, the granularity a person implements at."""
    if form.startswith((": ", "type ")):
        return form.split()[-1]
    if form.startswith("@"):
        name = re.match(r"@\w+", form)[0]
        return form if name == "@Environment" else name
    if form.startswith("$"):
        return "@" + re.match(r"\$(\w+)", form)[1]
    if form in ("Text + Text", "#Preview") or form.startswith("Foundation"):
        return form
    if form.endswith(" as a view"):
        return form.split()[0]
    name = re.match(r"\.?\w+(?:\(\)(?=\.))?(?:\.\w+)*", form)[0]
    if name.startswith((".", "withAnimation")):
        return name
    if match := re.match(r"(Animation|AnyTransition|Font|Color|Image|Text)\(\)(\.\w+)", name):
        return match[1] + match[2]
    parts = name.split(".")
    return ".".join(parts[:2]) if len(parts) > 2 else parts[0]


def key(name):
    return name.rpartition(".")[2] if name.startswith(("Font.", "Font().")) else name.partition(".")[0].partition("(")[0] or name


def sample(name, label, index):
    table = SAMPLES.get(name) or SAMPLES.get(key(name)) or {}
    value = table.get("_" if set(label) == {"_"} else label, "hole()")
    return value[min(index, len(value) - 1)] if isinstance(value, list) else value


def closure(name, label, count, first, labels):
    action = name in ACTIONS or label in ("action", "perform", "onDismiss") \
        or name == "Button" and first and "action" not in labels
    default = 'Text("b"); Text("much longer")' if name in STACKS else 'Text("b")'
    content = CONTENT.get(name, default) if not action else ""
    if label in ("label", "header", "footer", "message", "placeholder", "title", "currentValueLabel"):
        content = 'Text("b")'
    if name == "Binding":
        content = "" if label == "set" else "1"
    heads = {"": "", "1": "_ in ", "2": "_, _ in ", "$": "$x in "}
    head = heads.get(count) if count in heads else ", ".join("_" * int(count)) + " in "
    if name == "ForEach" and count == "$":
        head = "$x in "
    return f"{{ {head}{content} }}"


def special(form, label):
    """Arguments whose type depends on the rest of the call."""
    counts = [count for _, count in form.closures]
    if form.name == "Color" and form.labels == ["_"]:
        return '"Brand"'
    if form.name == "Color" and label == "_":
        return ".sRGB"
    if form.name == "Text" and label == "_":
        return "Date()" if "style" in form.labels else "1" if "format" in form.labels else None
    if form.name in ("ForEach", "List") and label in ("_", "id"):
        if "2" in counts:
            return "Array([5, 6].enumerated())" if label == "_" else "\\.offset"
        if "$" in counts and label == "_":
            return "Binding.constant([ProbeItem(id: 1)])"
        if "$" in counts:
            return "\\.id"
    if form.name == ".environment" and len(form.labels) == 2:
        return ENVIRONMENT.get(form.arguments[0][1].removeprefix("\\."), "hole()")
    return None


def call(form):
    seen, written = 0, []
    pair = form.name == ".padding" and len(form.arguments or []) == 2
    for label, value in form.arguments or []:
        unlabeled = set(label) == {"_"}
        if value in KINDS:
            value = KINDS[value]
        elif value.startswith("{"):
            value = closure(form.name, label, value.strip("{}"), False, form.labels)
        elif value.startswith("."):
            value = nested(value)
        elif value == '"specifier:"':
            value = '"\\(1.5, specifier: "%.1f")"'
        elif value == '"format:"':
            value = '"\\(1.5, format: .number)"'
        elif value == '"formatter:"':
            value = '"\\(1 as NSNumber, formatter: NumberFormatter())"'
        elif value.startswith('"'):
            value = f'"\\(1, {value[1:-1]} hole())"'
        elif not value.startswith("\\"):
            value = ".horizontal" if pair and seen == 0 else special(form, label) or sample(form.name, label, seen)
        seen += unlabeled
        written.append(value if unlabeled else f"{label}: {value}")
    text = f"({', '.join(written)})" if form.arguments is not None else ""
    for index, (label, count) in enumerate(form.closures):
        name = f" {label}:" if label else ""
        text += name + " " + closure(form.name, label, count, index == 0, form.labels)
    return text


def nested(value):
    """Fill `.easeInOut(duration:)` used as an argument."""
    if "(" not in value:
        return value
    inner = Form(value)
    inner.name = {"system": "system", "custom": "custom"}.get(inner.name[1:], "Animation" if "duration" in inner.labels else inner.name)
    return value[: value.index("(")] + call(inner)


def witnesses(form, forms, limit=6):
    """Complete `.frame(alignment: .leading)` with the arguments apps most often write around it."""
    label, value = form.arguments[0]
    plain = "_" if set(label) == {"_"} else label
    found = []
    for other, count in forms.items():
        if other.startswith(form.name) and other[len(form.name):len(form.name) + 1] == "(":
            candidate = Form(other)
            if candidate.name == form.name and plain in candidate.labels and not any(v.startswith(".") for _, v in candidate.arguments):
                if plain != "_" or candidate.labels.count("_") >= len(label):
                    found.append((-count, other, candidate))
    for _, _, whole in sorted(found, key=lambda item: item[:2])[:limit]:
        skip = len(label) - 1 if plain == "_" else 0
        arguments = []
        for name, old in whole.arguments:
            if name == plain and skip >= 0:
                if skip == 0:
                    old = value
                skip -= 1
            arguments.append((name, old))
        whole.arguments = arguments
    return [whole for _, _, whole in sorted(found, key=lambda item: item[:2])[:limit]] or [form]


def variants(text, forms):
    """How many ways to write a form's probe. One that compiles is enough."""
    if text[0] in ":@$#" or text.endswith("as a view") or text.startswith(("type ", "Text +", "Foundation")):
        return 1
    form = Form(text)
    return len(witnesses(form, forms)) if value_only(form) else 1


def value_only(form):
    return bool(form.arguments) and len(form.arguments) == 1 and form.arguments[0][1].startswith(".") and not form.closures


def receiver(name):
    if "." + name in RECEIVERS:
        return RECEIVERS["." + name]
    if name in IMAGE:
        return 'Image(systemName: "star")'
    if name in SHAPE:
        return "RoundedRectangle(cornerRadius: 4)"
    if name in ROWS:
        return 'ForEach([1], id: \\.self) { _ in Text("a") }'
    return 'Text("a")'


def expression(text, forms, variant=0):
    """Return (Swift expression, control expression or None, whether it must be a view)."""
    if text in USES:
        code, base = USES[text], 'Text("b")'
        shows = text.startswith(".") and code.startswith(base + ".")
        return code, base if shows else None, shows
    form = Form(text)
    if value_only(form) and (form.name in INSIDE_CALLS or form.name == ".page"):
        label, value = form.arguments[0]
        code, arguments = INSIDE_CALLS.get(form.name) or (PAGES[label], {})
        arguments = {**arguments, label: f"[{value}]" if label == "colors" else value}
        return code % ", ".join(f"{name}: {value}" for name, value in arguments.items()), None, False
    if value_only(form):
        form = witnesses(form, forms)[variant]
    name = form.name
    if name.startswith("."):
        short = name[1:]
        if short in GESTURE:
            base = "DragGesture()" if short != "onEnded" else "TapGesture()"
            return base + name + call(form), None, False
        if short == "scrollTo":
            return "(hole() as ScrollViewProxy)" + name + call(form), None, False
        if short in ("sizeThatFits", "place"):
            return "(hole() as LayoutSubview)" + name + call(form), None, False
        if short == "frame" and form.labels == ["in"]:
            return "(hole() as GeometryProxy)" + name + call(form), None, False
        if short in PATH:
            return "{ (p: inout Path) in p" + name + call(form) + " }", None, False
        if ON_SHEETS.match(name):
            # A sheet is tall without detents, and shows its indicator with more than one.
            base = 'Text("b")' + ".presentationDetents([.medium, .large])" * (".hidden" in text)
            other = base + ".presentationDetents([.medium])" * (".large" in text)
            use = call(form)
            if short == "presentationDetents" and form.arguments[0][1].startswith("."):
                use = re.sub(r"\((\.\w+(?:\([^)]*\))?)", r"([\1]", use, count=1)
            return tuple(f'Text("a").sheet(isPresented: .constant(true)) {{ {view} }}' for view in (base + name + use, other)) + (True,)
        base = receiver(short)
        return base + name + call(form), base, True
    if match := re.match(r"(Color|Font|Animation|AnyTransition)\(\)(\.\w+)$", name):
        form.name = ".opacity" if name == "Color().opacity" else match[1]
        return NAMED[match[1]] + match[2] + call(form), None, False
    if name == "ZStack" and text.endswith("over a fill"):
        return "ZStack" + (call(form).partition(" {")[0] if form.arguments else "") + ' { Color.red; Text("b") }', None, True
    if name == "ZStack" and form.closures and form.closures[0][1] == "":
        return "ZStack" + (call(form)[: call(form).index(" {")] if form.arguments else "") + ' { Text("b"); Text("c") }', None, True
    if name == "WindowGroup":
        return "", None, False
    if name in ("ToolbarItem", "ToolbarItemGroup"):
        return f'Text("a").toolbar {{ {name}{call(form)} }}', 'Text("a")', True
    return name + call(form), None, bool(form.closures) and name not in ("withAnimation", "Binding", "Path")


def opened(text, forms, variant=0):
    """A view whose button "b" opens a screen, and the steps that open it, read it and close it."""
    form = Form(text)
    if value_only(form):
        form = witnesses(form, forms)[variant]
    name, labels = form.name, form.labels
    closures = [label for label, _ in form.closures]
    is_sheet = name in (".sheet", ".fullScreenCover", ".popover")
    is_value = name == ".actionSheet" or name == ".alert" and "_" not in labels and "error" not in labels
    has_message = "message" in [*labels, *closures]
    title = '"title"' if has_message else '"yes"'

    def content(label, count, first=False):
        if label == "onDismiss" or first and len(closures) > 1 and is_sheet:
            return "{ gone = true }"
        inside = "C()" if is_sheet else 'Text("yes")' if label == "message" else 'Button("close") {}'
        if is_value:
            button = '.default(Text("close"))'
            inside = f'ActionSheet(title: Text("yes"), buttons: [{button}])' if name == ".actionSheet" \
                else f'Alert(title: Text("yes"), dismissButton: {button})'
        head = "_ in " if count == "1" or label and ("presenting" in labels or "item" in labels) else ""
        return f"{{ {head}{inside} }}"

    values = {"_": title, "isPresented": "$on", "item": "$item", "presenting": "1 as Int?", "error": "ProbeError()",
              "titleVisibility": ".visible", "arrowEdge": ".bottom", "attachmentAnchor": ".point(.center)"}
    stays = False
    written = []
    for label, value in form.arguments:
        stays = stays or value.startswith(".constant(")
        value = ".constant(true)" if value.startswith(".constant(") else value if value.startswith(".") \
            else values.get(label) or content(label, value.strip("{}"))
        written.append(value if label == "_" else f"{label}: {value}")
    code = f"{name}({', '.join(written)})"
    for index, (label, count) in enumerate(form.closures):
        code += (f" {label}: " if label else " ") + content(label, count, index == 0)
    seen = "yes" if is_sheet or is_value or name == ".alert" or has_message or "titleVisibility" in labels else "close"
    view = f"""struct C: View {{ @Environment(\\.dismiss) var d; var body: some View {{ VStack {{ Text("yes"); Button("close") {{ d() }} }} }} }}
struct P: View {{ @State var on = false; @State var item: ProbeItem?; @State var gone = false; var body: some View {{ VStack {{
Button("b") {{ {"item = ProbeItem(id: 1)" if "item" in labels else "on = true"} }}{code}; Text(gone ? "gone" : "here") }} }} }}"""
    if stays:
        return view, [["expect", seen], ["absent", "b"]]
    back = "gone" if "onDismiss" in labels or is_sheet and len(closures) > 1 else "here"
    return view, [["absent", seen], ["tap", "b"], ["expect", seen], ["absent", "b"], ["tap", "close"], ["absent", seen], ["expect", back]]


def shown(text, forms):
    """Draw a color or font value. Return (Swift view, control view) or None for other forms."""
    if text in USES or text.endswith(" as a view") or not re.match(r"(Color|Font)\b", text):
        return None
    value = expression(text, forms)[0]
    name = re.match(r"\w+(?:\.[A-Z]\w+)*", text)[0]
    view, others = SHOWN[name]
    changed = re.match(r"(?:Color|Font)\(\)", text)
    return view.format(value), view.format(NAMED[name] if changed else next(o for o in others if o != value))


def source(text, forms=None, variant=0):
    """Swift for one form, inside its own function so probes can't see each other."""
    forms = forms or Counter()
    if text.startswith(": "):
        name = text[2:]
        return CONFORMANCES.get(name) or f"func f<T: {name}>(_ value: T) {{}}"
    if text.startswith("type "):
        return f"typealias P = {text[5:]}"
    if text.endswith(" as a view"):
        name = text.split()[0]
        return f"@ViewBuilder var body: some View {{ {FILLS.get(name, name + '()')} }}"
    if text.startswith("@"):
        if text == "@Observable":
            return "@Observable class P { var v = 1 }"
        if text == "@ObservationIgnored":
            return "@Observable class P { @ObservationIgnored var v = 1 }"
        if text.startswith("@Published"):
            return "class P: ObservableObject { " + {
                "@Published =": "@Published var v = 1 }", "@Published ?": "@Published var v: Int? }",
            }.get(text, "@Published var v: Int; init(v: Int) { self.v = v } }")
        if text.startswith("@Environment(\\"):
            return f"struct P: View {{ {text} var v; var body: some View {{ Text(\"b\") }} }}"
        declaration = WRAPPERS.get(text) or f"{text.replace('(_:)', '(hole())').replace(':)', ': hole())')} var v: Int"
        return f"struct P: View {{ {declaration}\n    var body: some View {{ Text(\"b\") }} }}"
    if text.startswith("$"):
        name, _, member = text[1:].partition(".")
        kind = {"State": "@State var v = ProbeStore()" if member else "@State var v = true", "Binding": "@Binding var v: Bool",
                "StateObject": "@StateObject var v = ProbeModel()", "ObservedObject": "@ObservedObject var v: ProbeModel",
                "EnvironmentObject": "@EnvironmentObject var v: ProbeModel", "Bindable": "@Bindable var v: ProbeStore"}[name]
        if name == "Binding" and member:
            kind = "@Binding var v: ProbeStore"
        use = "TextField(\"b\", text: $v.text)" if member else "Toggle(\"b\", isOn: $v)" if name in ("State", "Binding") else "_v2($v)"
        extra = "" if member or name in ("State", "Binding") else "\n    func _v2<T>(_ value: T) -> Text { Text(\"b\") }"
        return f"struct P: View {{ {kind}\n    var body: some View {{ {use} }}{extra} }}"
    if text == "Text + Text":
        return 'var body: some View { Text("b") + Text("c") }'
    if text == "#Preview":
        return '#Preview { Text("b") }'
    if text.startswith("Foundation"):
        return "func f() { _ = UUID(); _ = Date(); _ = CGFloat(1) }"
    if unit(text) in OPENERS:
        return opened(text, forms, variant)[0]
    code, _, view = expression(text, forms, variant)
    if text.startswith("WindowGroup"):
        closing = Form(text)
        return ('struct R: View { var body: some View { Text("b") } }\n    struct P: App { var body: some Scene { WindowGroup'
                + (call(closing)[: call(closing).rindex(" {")] if closing.arguments else "") + " { R() } } }")
    if view:
        return f"@ViewBuilder var body: some View {{ {code} }}"
    return f"func f() {{ _ = {code} }}" if not text.startswith("withAnimation") else f"func f() {{ {code} }}"
