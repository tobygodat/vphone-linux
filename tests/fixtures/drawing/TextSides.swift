import SwiftUI

let names = ["alone", "leading", "center", "trailing", "trailing in a wide frame", "center in a wide frame", "inner wins", "stack",
             "stack alignment", "wrapped", "wrapped trailing"]

struct Sample: View {
    let name: String
    let text = "MMMMMMMM\nMM\nMMMM"
    var body: some View {
        switch name {
        case "alone": Text(text)
        case "leading": Text(text).multilineTextAlignment(.leading)
        case "center": Text(text).multilineTextAlignment(.center)
        case "trailing": Text(text).multilineTextAlignment(.trailing)
        case "trailing in a wide frame": Text(text).multilineTextAlignment(.trailing).frame(width: 190)
        case "center in a wide frame": Text(text).frame(width: 190, alignment: .leading).multilineTextAlignment(.center)
        case "inner wins": Text(text).multilineTextAlignment(.trailing).multilineTextAlignment(.center)
        case "stack": VStack { Text(text) }.multilineTextAlignment(.trailing)
        case "stack alignment": VStack(alignment: .trailing) { Text(text); Text("M") }
        case "wrapped": Text("MMMM MM MMMMMM MM").frame(width: 90)
        case "wrapped trailing": Text("MMMM MM MMMMMM MM").multilineTextAlignment(.trailing).frame(width: 90)
        default: Color.clear
        }
    }
}
