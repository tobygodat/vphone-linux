import SwiftUI

@main struct Rally: App {
    var body: some Scene {
        WindowGroup { Court() }
    }
}

struct Court: View {
    @State private var moss = 0
    @State private var bay = 0
    @State private var server = ""
    @State private var court = Color.indigo

    var body: some View {
        ZStack {
            court.edgesIgnoringSafeArea(.all)
            VStack(spacing: 32) {
                Scoreboard(moss: $moss, bay: $bay, server: $server)
                    .foregroundStyle(.white)
                VStack(spacing: 14) {
                    Text("Award a point").font(.headline)
                    Point(team: "Moss", color: .green, score: $moss, server: $server, court: $court)
                    Point(team: "Bay", color: .blue, score: $bay, server: $server, court: $court)
                }
                .padding(20)
                .background(.white)
                .cornerRadius(22)
            }
            .padding(24)
        }
    }
}

struct Scoreboard: View {
    @Binding var moss: Int
    @Binding var bay: Int
    @Binding var server: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("COURT 03    /    SINGLES").font(.caption).bold()
            Text("Moss \(moss) : \(bay) Bay").font(.largeTitle).bold()
            Text(server.isEmpty ? "Warm-up" : "\(server) to serve")
        }
    }
}

struct Point: View {
    let team: String
    let color: Color
    @Binding var score: Int
    @Binding var server: String
    @Binding var court: Color

    var body: some View {
        Button(action: {
            score += 1
            server = team
            court = color
        }) {
            Text("\(team) +1")
                .foregroundColor(server == team ? .white : .primary)
                .padding(14)
                .background((server == team ? court : Color.mint).cornerRadius(14).shadow(radius: 6))
        }
    }
}
