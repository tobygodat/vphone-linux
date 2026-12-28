import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct AlignCorners: View {
    @State private var page = 0
    private let all: [(String, Alignment)] = [("topLeading", .topLeading), ("top", .top), ("topTrailing", .topTrailing), ("leading", .leading), ("center", .center), ("trailing", .trailing), ("bottomLeading", .bottomLeading), ("bottom", .bottom), ("bottomTrailing", .bottomTrailing)]
    private let columns = Array(repeating: GridItem(.fixed(100), spacing: 10), count: 3)

    var body: some View {
        VStack(spacing: 10) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(all, id: \.0) { name, side in
                        ZStack(alignment: side) { Box("z \(name)").frame(width: 100, height: 60); Box("in \(name)").frame(width: 30, height: 20) }
                    }
                    ForEach(all, id: \.0) { name, side in
                        Box("o \(name)").frame(width: 60, height: 40).overlay(alignment: side) { Box("over \(name)").frame(width: 80, height: 10) }
                    }
                }
            case 1:
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(all, id: \.0) { name, side in
                        Box("b \(name)").frame(width: 20, height: 10).background(alignment: side) { Box("behind \(name)").frame(width: 60, height: 30) }.frame(height: 40)
                    }
                    ForEach(all, id: \.0) { name, side in
                        Box("f \(name)").frame(width: 30, height: 20).frame(maxWidth: .infinity, minHeight: 50, alignment: side).background(Box("around \(name)"))
                    }
                }
            case 2:
                ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) { Text("Big").font(.largeTitle).background(Box("big")); Text("small\nlines").font(.caption).background(Box("small")) }.background(Box("first"))
                ZStack(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) { Text("Big").font(.largeTitle).background(Box("big 2")); Text("small\nlines").font(.caption).background(Box("small 2")) }.background(Box("last"))
                ZStack(alignment: .centerFirstTextBaseline) { Text("Big").font(.largeTitle).background(Box("big 3")); Box("no text").frame(width: 20, height: 20) }.background(Box("mixed"))
                ZStack(alignment: .leading) { Box("wide").frame(width: 200, height: 10); VStack(alignment: .trailing, spacing: 2) { Box("short").frame(width: 20, height: 10); Box("long").frame(width: 50, height: 10) } }.background(Box("nested"))
                HStack(alignment: .firstTextBaseline) { Text("Big").font(.largeTitle).background(Box("big 4")); Text("small\nlines").font(.caption).background(Box("small 4")); Box("plain").frame(width: 20, height: 20) }.background(Box("row"))
            default:
                LazyVGrid(columns: [GridItem(.fixed(80), alignment: .top), GridItem(.fixed(80), alignment: .bottomTrailing), GridItem(.fixed(80))], alignment: .leading, spacing: 6) {
                    Box("t1").frame(width: 20, height: 20); Box("t2").frame(width: 20, height: 20); Box("t3").frame(width: 20, height: 60)
                    Box("t4").frame(width: 80, height: 10)
                }.background(Box("grid leading"))
                LazyVGrid(columns: [GridItem(.fixed(60)), GridItem(.fixed(60))], alignment: .center) { Box("c1").frame(height: 20); Box("c2").frame(height: 20); Box("c3").frame(height: 20) }.background(Box("grid center"))
                LazyVGrid(columns: [GridItem(.fixed(60)), GridItem(.fixed(60))], alignment: .trailing) { Box("r1").frame(height: 20); Box("r2").frame(height: 20); Box("r3").frame(height: 20) }.background(Box("grid trailing"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70, maximum: 90), spacing: 4)], spacing: 4) { ForEach(0..<6, id: \.self) { Box("a\($0)").frame(height: 14) } }.background(Box("grid adaptive"))
                LazyVGrid(columns: [GridItem(.flexible(minimum: 40, maximum: 90)), GridItem(.flexible(minimum: 150)), GridItem(.fixed(50))]) { Box("m1").frame(height: 14); Box("m2").frame(height: 14); Box("m3").frame(height: 14) }.background(Box("grid mixed"))
                LazyHGrid(rows: [GridItem(.fixed(20), alignment: .leading), GridItem(.fixed(30), alignment: .trailing)], alignment: .bottom, spacing: 5) { Box("h1").frame(width: 20, height: 10); Box("h2").frame(width: 60, height: 10); Box("h3").frame(width: 30, height: 10) }.frame(height: 90).background(Box("grid across"))
            }
        }
    }
}
