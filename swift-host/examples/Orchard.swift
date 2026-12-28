import Charts
import SwiftUI

struct Harvest: Identifiable {
    let day: Int
    let fruit: String
    let crates: Int
    var id: String { "\(day) \(fruit)" }
    var name: String { ["Mon", "Tue", "Wed", "Thu", "Fri"][day] }
}

@main struct OrchardApp: App {
    var body: some Scene { WindowGroup { Orchard() } }
}

/// What an orchard picked in a week: crates by day, the running total and each fruit's share.
struct Orchard: View {
    @State private var harvests = [
        Harvest(day: 0, fruit: "Apples", crates: 14), Harvest(day: 0, fruit: "Pears", crates: 6),
        Harvest(day: 1, fruit: "Apples", crates: 18), Harvest(day: 1, fruit: "Pears", crates: 9),
        Harvest(day: 2, fruit: "Apples", crates: 11), Harvest(day: 2, fruit: "Pears", crates: 12),
        Harvest(day: 3, fruit: "Apples", crates: 21), Harvest(day: 3, fruit: "Pears", crates: 7),
    ]
    @State private var goal = 25

    private var totals: [(day: String, crates: Int)] {
        var sum = 0
        return Dictionary(grouping: harvests, by: \.day).sorted { $0.key < $1.key }.map { _, crates in
            sum += crates.reduce(0) { $0 + $1.crates }
            return (crates[0].name, sum)
        }
    }
    private var shares: [(fruit: String, crates: Int)] {
        ["Apples", "Pears"].map { fruit in (fruit, harvests.filter { $0.fruit == fruit }.reduce(0) { $0 + $1.crates }) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("\(totals.last?.crates ?? 0) crates").font(.title2.bold())
                Spacer()
                Button("Add Friday") {
                    harvests += [Harvest(day: 4, fruit: "Apples", crates: 26), Harvest(day: 4, fruit: "Pears", crates: 8)]
                }
                .disabled(harvests.contains { $0.day == 4 })
            }

            Chart {
                ForEach(harvests) { harvest in
                    BarMark(x: .value("Day", harvest.name), y: .value("Crates", harvest.crates))
                        .foregroundStyle(by: .value("Fruit", harvest.fruit))
                        .accessibilityLabel("\(harvest.name) \(harvest.fruit)")
                        .accessibilityValue("\(harvest.crates) crates")
                }
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) { Text("Goal \(goal)").font(.caption) }
            }
            .chartForegroundStyleScale(["Apples": Color.red, "Pears": Color.green])
            .frame(height: 220)
            Stepper("Goal", value: $goal, in: 5...40, step: 5)

            Chart(totals, id: \.day) { total in
                AreaMark(x: .value("Day", total.day), y: .value("Total", total.crates))
                    .foregroundStyle(.linearGradient(colors: [.orange.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Day", total.day), y: .value("Total", total.crates))
                    .foregroundStyle(.orange)
                    .interpolationMethod(.monotone)
                    .symbol(.circle)
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 150)

            Chart(shares, id: \.fruit) { share in
                SectorMark(angle: .value("Crates", share.crates), innerRadius: .ratio(0.6), angularInset: 1.5)
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("Fruit", share.fruit))
            }
            .chartForegroundStyleScale(["Apples": Color.red, "Pears": Color.green])
            .chartLegend(position: .trailing)
            .frame(height: 120)
        }
        .padding()
    }
}
