/// What few views have. A node keeps it outside itself, so that copies of the others stay small.
struct NodeExtras {
    /// A gradient as JSON, in the form that the drawing of older screens reads.
    var gradient: String?
    /// Any other style as JSON, for `layout.py`.
    var paint: String?
    var labelBackground: Color?
    var radius: Double?
    var border: (color: Color, width: Double)?
    var shadowRadius: Double = 0
    var navigationTitle: String?
    var titleDisplayMode: NavigationBarItem.TitleDisplayMode?
    var navigationBar: NavigationBarItem.TitleDisplayMode?
    var keyboardType: UIKeyboardType?
    /// Whether a text field has a border. Naming the style here would bring its file into every app.
    var hasBorder: Bool?
    var autocapitalization: UITextAutocapitalizationType?
    var maxWidth: Double?
    var maxHeight: Double?
    var frameWidth: Double?
    var frameHeight: Double?
    var edgePadding: [String: Double]?
    var number: (() -> Double)?
    var shape: Outline?
    var scrollAxes: Axis.Set?
    /// How far this list or scroll view is scrolled.
    var spot: ScrollSpot?
    /// The natural size of a resizable image that has no frame of its own.
    var stretch: (width: Double, height: Double)?
    var role: ButtonRole?
    var tag: AnyHashable?
    var badge: Badge?
    /// How to draw a picker: `menu`, `link`, `segmented`, `wheel`, or `row` for a choice in a form.
    var picker: String?
    /// The page style of a `TabView`. It shows one page, and this turns it by a `swipe` or `drag` step. Returns why it can't,
    /// or nil if the step is another one.
    var turnPage: (([String]) -> String??)?
    var fieldForm: FieldForm?
    /// Where a group of items goes in its bar.
    var slot: String?
    var hiddenBars: Set<ToolbarPlacement> = []
    var sheetOptions: SheetOptions?
    var presentation: Presentation?
    /// The label and the value label of a progress view, or one list with the parts of a joined text.
    var parts: [[Node]]?
    /// What Lists.swift knows about a list and its rows.
    var row: Note?
    var list: Note?
    /// Runs what the app does when Return is pressed in this field.
    var submit: (() -> Void)?
    /// How a check changes the value of a slider, stepper or picker.
    var adjust: Note?
    #if VPHONE_EVENTUALLY
    /// For Motion.swift: who this is among views that come and go, how it does, and the animations around it.
    var place: [Int]?
    var transit: Transit?
    var scopes: [Scope] = []
    /// How the digits of a text change. Empty if they fade.
    var roll: String?
    #endif
}

final class NodeExtrasBox {
    var values: NodeExtras
    init(_ values: NodeExtras) { self.values = values }
}

extension Node {
    private mutating func change(_ change: (inout NodeExtras) -> Void) {
        if extras == nil {
            extras = NodeExtrasBox(NodeExtras())
        } else if !isKnownUniquelyReferenced(&extras) {
            extras = NodeExtrasBox(extras!.values)
        }
        change(&extras!.values)
    }

    var gradient: String? {
        get { extras?.values.gradient }
        set { if extras != nil || newValue != nil { change { $0.gradient = newValue } } }
    }
    var paint: String? {
        get { extras?.values.paint }
        set { if extras != nil || newValue != nil { change { $0.paint = newValue } } }
    }
    var labelBackground: Color? {
        get { extras?.values.labelBackground }
        set { if extras != nil || newValue != nil { change { $0.labelBackground = newValue } } }
    }
    var radius: Double? {
        get { extras?.values.radius }
        set { if extras != nil || newValue != nil { change { $0.radius = newValue } } }
    }
    var border: (color: Color, width: Double)? {
        get { extras?.values.border }
        set { if extras != nil || newValue != nil { change { $0.border = newValue } } }
    }
    var shadowRadius: Double {
        get { extras?.values.shadowRadius ?? 0 }
        set { change { $0.shadowRadius = newValue } }
    }
    var navigationTitle: String? {
        get { extras?.values.navigationTitle }
        set { if extras != nil || newValue != nil { change { $0.navigationTitle = newValue } } }
    }
    var titleDisplayMode: NavigationBarItem.TitleDisplayMode? {
        get { extras?.values.titleDisplayMode }
        set { if extras != nil || newValue != nil { change { $0.titleDisplayMode = newValue } } }
    }
    var navigationBar: NavigationBarItem.TitleDisplayMode? {
        get { extras?.values.navigationBar }
        set { if extras != nil || newValue != nil { change { $0.navigationBar = newValue } } }
    }
    var keyboardType: UIKeyboardType? {
        get { extras?.values.keyboardType }
        set { if extras != nil || newValue != nil { change { $0.keyboardType = newValue } } }
    }
    var hasBorder: Bool? {
        get { extras?.values.hasBorder }
        set { if extras != nil || newValue != nil { change { $0.hasBorder = newValue } } }
    }
    var autocapitalization: UITextAutocapitalizationType? {
        get { extras?.values.autocapitalization }
        set { if extras != nil || newValue != nil { change { $0.autocapitalization = newValue } } }
    }
    var maxWidth: Double? {
        get { extras?.values.maxWidth }
        set { if extras != nil || newValue != nil { change { $0.maxWidth = newValue } } }
    }
    var maxHeight: Double? {
        get { extras?.values.maxHeight }
        set { if extras != nil || newValue != nil { change { $0.maxHeight = newValue } } }
    }
    var frameWidth: Double? {
        get { extras?.values.frameWidth }
        set { if extras != nil || newValue != nil { change { $0.frameWidth = newValue } } }
    }
    var frameHeight: Double? {
        get { extras?.values.frameHeight }
        set { if extras != nil || newValue != nil { change { $0.frameHeight = newValue } } }
    }
    var edgePadding: [String: Double]? {
        get { extras?.values.edgePadding }
        set { if extras != nil || newValue != nil { change { $0.edgePadding = newValue } } }
    }
    var number: (() -> Double)? {
        get { extras?.values.number }
        set { if extras != nil || newValue != nil { change { $0.number = newValue } } }
    }
    var shape: Outline? {
        get { extras?.values.shape }
        set { if extras != nil || newValue != nil { change { $0.shape = newValue } } }
    }
    var scrollAxes: Axis.Set? {
        get { extras?.values.scrollAxes }
        set { if extras != nil || newValue != nil { change { $0.scrollAxes = newValue } } }
    }
    var spot: ScrollSpot? {
        get { extras?.values.spot }
        set { if extras != nil || newValue != nil { change { $0.spot = newValue } } }
    }
    var stretch: (width: Double, height: Double)? {
        get { extras?.values.stretch }
        set { if extras != nil || newValue != nil { change { $0.stretch = newValue } } }
    }
    var role: ButtonRole? {
        get { extras?.values.role }
        set { if extras != nil || newValue != nil { change { $0.role = newValue } } }
    }
    var tag: AnyHashable? {
        get { extras?.values.tag }
        set { if extras != nil || newValue != nil { change { $0.tag = newValue } } }
    }
    var badge: Badge? {
        get { extras?.values.badge }
        set { if extras != nil || newValue != nil { change { $0.badge = newValue } } }
    }
    var picker: String? {
        get { extras?.values.picker }
        set { if extras != nil || newValue != nil { change { $0.picker = newValue } } }
    }
    var turnPage: (([String]) -> String??)? {
        get { extras?.values.turnPage }
        set { if extras != nil || newValue != nil { change { $0.turnPage = newValue } } }
    }
    var fieldForm: FieldForm? {
        get { extras?.values.fieldForm }
        set { if extras != nil || newValue != nil { change { $0.fieldForm = newValue } } }
    }
    var slot: String? {
        get { extras?.values.slot }
        set { if extras != nil || newValue != nil { change { $0.slot = newValue } } }
    }
    var hiddenBars: Set<ToolbarPlacement> {
        get { extras?.values.hiddenBars ?? [] }
        set { change { $0.hiddenBars = newValue } }
    }
    var sheetOptions: SheetOptions? {
        get { extras?.values.sheetOptions }
        set { if extras != nil || newValue != nil { change { $0.sheetOptions = newValue } } }
    }
    var presentation: Presentation? {
        get { extras?.values.presentation }
        set { if extras != nil || newValue != nil { change { $0.presentation = newValue } } }
    }
    var parts: [[Node]]? {
        get { extras?.values.parts }
        set { if extras != nil || newValue != nil { change { $0.parts = newValue } } }
    }
    var row: Note? {
        get { extras?.values.row }
        set { if extras != nil || newValue != nil { change { $0.row = newValue } } }
    }
    var list: Note? {
        get { extras?.values.list }
        set { if extras != nil || newValue != nil { change { $0.list = newValue } } }
    }
    var submit: (() -> Void)? {
        get { extras?.values.submit }
        set { if extras != nil || newValue != nil { change { $0.submit = newValue } } }
    }
    var adjust: Note? {
        get { extras?.values.adjust }
        set { if extras != nil || newValue != nil { change { $0.adjust = newValue } } }
    }
    #if VPHONE_EVENTUALLY
    var place: [Int]? {
        get { extras?.values.place }
        set { if extras != nil || newValue != nil { change { $0.place = newValue } } }
    }
    var transit: Transit? {
        get { extras?.values.transit }
        set { if extras != nil || newValue != nil { change { $0.transit = newValue } } }
    }
    var scopes: [Scope] {
        get { extras?.values.scopes ?? [] }
        set { change { $0.scopes = newValue } }
    }
    var roll: String? {
        get { extras?.values.roll }
        set { if extras != nil || newValue != nil { change { $0.roll = newValue } } }
    }
    #endif
}
