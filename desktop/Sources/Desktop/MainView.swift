import SwiftUI

struct MainView: View {
    enum Page: String, CaseIterable, Identifiable {
        case overview = "Overview", phones = "Phones", usage = "AI usage", apps = "Other AI apps", settings = "Settings"
        var id: Self { self }
        var icon: String {
            switch self {
            case .overview: "sparkles"
            case .phones: "iphone.gen2"
            case .usage: "chart.bar.fill"
            case .apps: "macwindow"
            case .settings: "gearshape.fill"
            }
        }
    }

    @Observable final class Place {
        var page = Page.overview
    }

    var runner: BridgeRunner
    @Bindable var place: Place

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Page.allCases) { page in
                    Button { place.page = page } label: {
                        Label(page.rawValue, systemImage: page.icon)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(place.page == page ? Look.raised : .clear, in: .rect(cornerRadius: 10))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(place.page == page ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).padding(.top, 28)
            .frame(width: 180)
            .background(Look.card)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(place.page.rawValue).font(.title.weight(.bold))
                    if runner.state != .running, place.page != .settings {
                        Card {
                            StatusLine(runner: runner)
                            ProblemText(state: runner.state)
                        }
                    }
                    if place.page == .settings {
                        SettingsPage()
                    } else if let status = runner.status, runner.state == .running {
                        switch place.page {
                        case .overview: OverviewPage(runner: runner, status: status, place: place)
                        case .phones: PhonesPage(runner: runner, status: status)
                        case .usage: UsagePage(status: status)
                        case .apps: AppsPage(command: status.command)
                        case .settings: EmptyView()
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .background(Look.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

private struct OverviewPage: View {
    var runner: BridgeRunner
    var status: Status
    var place: MainView.Place

    var body: some View {
        Card {
            StatusLine(runner: runner)
            if runner.jobs.isEmpty {
                Text("No AI job is running. Ask for one in Auto Edit on your phone.").foregroundStyle(Look.muted)
            }
        }
        ForEach(runner.jobs, id: \.id) { job in
            Card { JobRow(job: job) { if let id = job.id { runner.stopJob(id) } } }
        }
        Card {
            Text("Phones").font(.headline)
            if status.devices.isEmpty {
                Button("Connect a phone") { place.page = .phones }.buttonStyle(Pill(strong: true))
            }
            ForEach(status.devices) { DeviceRow(device: $0) }
        }
        Card {
            HStack {
                Text("AI on this Mac").font(.headline)
                Spacer()
                Button("Check again", action: runner.refreshTools).buttonStyle(Pill())
            }
            ForEach(status.tools) { ToolRow(tool: $0) }
        }
    }
}

private struct PhonesPage: View {
    var runner: BridgeRunner
    var status: Status
    @State private var asks = false
    @State private var copied = false

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 20) {
                if let code = QRCode.image(status.pairing) {
                    Image(nsImage: code).interpolation(.none).resizable().frame(width: 200, height: 200)
                        .padding(8).background(.white, in: .rect(cornerRadius: 12))
                        .accessibilityLabel("Pairing code")
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Connect a phone").font(.headline)
                    Text("Scan this with your phone's camera and press “Allow and connect”. You need to do this only once for each phone.")
                    Text("The phone must be on the same Wi-Fi. To use it anywhere, install Tailscale on both, then scan this code again.").foregroundStyle(Look.muted)
                    Button(copied ? "Copied" : "Copy the code as text") {
                        Clipboard.copy(status.pairing, secret: true)
                        copied = true
                    }
                    .buttonStyle(Pill())
                    Text("Anyone with this code can use your AI tools. Keep it private.").font(.callout).foregroundStyle(Look.warning)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !status.devices.isEmpty {
            Card {
                Text("Your phones").font(.headline)
                ForEach(status.devices) { DeviceRow(device: $0) }
            }
        }
        Card {
            Text("New code").font(.headline)
            Text("If a phone was lost or the code was seen by someone, make a new one. It disconnects every phone, and each has to scan again.")
                .foregroundStyle(Look.muted)
            Button("Make a new code…") { asks = true }.buttonStyle(Pill())
        }
        .confirmationDialog("Disconnect every phone and make a new code?", isPresented: $asks) {
            Button("Make a new code", role: .destructive) {
                runner.renewPairing()
                copied = false
            }
        }
        Text("This Mac: \(status.addresses.joined(separator: ", ")), port \(String(status.port))")
            .font(.caption).foregroundStyle(Look.muted).textSelection(.enabled)
    }
}

private struct UsagePage: View {
    var status: Status
    @State private var days = 7

    var body: some View {
        Card {
            Text("Claude plan").font(.headline)
            if let limits = status.limits["claude"] {
                LimitBars(limits: limits)
                Text("All use of your plan, not only by Single Scene. Read \(limits.read, format: .relative(presentation: .named)), at the last request.")
                    .font(.caption).foregroundStyle(Look.muted)
            } else {
                Text("Shown after the next request to Claude Code.").foregroundStyle(Look.muted)
            }
        }
        Card {
            HStack {
                Text("Used by Single Scene").font(.headline)
                Spacer()
                Picker("Time", selection: $days) {
                    Text("Today").tag(0)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            let usage = Usage.of(status.history, since: since)
            if usage.isEmpty {
                Text("Nothing yet").foregroundStyle(Look.muted)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("AI").gridColumnAlignment(.leading)
                        Text("Requests")
                        Text("Time")
                        Text("Tokens read")
                        Text("Tokens written")
                    }
                    .font(.caption).foregroundStyle(Look.muted)
                    ForEach(usage) { one in
                        GridRow {
                            Text(one.label)
                            Text(one.jobs, format: .number)
                            Text(one.seconds == 0 ? "–" : duration(one.seconds))
                            Text(tokens(one.read))
                            Text(tokens(one.written))
                        }
                        .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Tokens are the pieces of text and pictures that an AI works with. Requests that were stopped may lack them.")
                    .font(.caption).foregroundStyle(Look.muted)
            }
        }
        if !status.history.isEmpty {
            Card {
                Text("Last requests").font(.headline)
                ForEach(Array(status.history.prefix(20).enumerated()), id: \.offset) { _, job in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.project ?? "A project")
                            Text(job.ai).font(.caption).foregroundStyle(Look.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(result(job)).foregroundStyle(job.ended == "failed" ? Look.warning : .white)
                            Text(job.started, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(Look.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var since: Date {
        let today = Calendar.current.startOfDay(for: .now)
        return days == 0 ? today : Calendar.current.date(byAdding: .day, value: -days, to: today)!
    }

    private func result(_ job: Job) -> String {
        let time = duration(job.seconds ?? 0)
        return switch job.ended {
        case "stopped" where job.provider != "desktop": "Stopped after \(time)"
        case "failed": "Failed after \(time)"
        default: "Done in \(time)"
        }
    }

    private func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }

    private func tokens(_ count: Int) -> String {
        count == 0 ? "–" : count.formatted(.number.notation(.compactName))
    }
}

private struct AppsPage: View {
    var command: [String]
    @State private var copied = ""

    var body: some View {
        Text("AI apps on this Mac can edit the project that is open on your phone. Add Single Scene to them once.")
            .foregroundStyle(Look.muted)
        Card {
            Text("Claude Code").font(.headline)
            Text("Run this in Terminal.").foregroundStyle(Look.muted)
            snippet("claude mcp add --scope user single-scene -- " + command.map(Self.quoted).joined(separator: " "), name: "code")
        }
        Card {
            Text("Claude Desktop, Antigravity, Cursor and others").font(.headline)
            Text("Add this to their MCP settings file.").foregroundStyle(Look.muted)
            snippet(Self.config(command), name: "config")
        }
        Card {
            Text("Then").font(.headline)
            Text("On your phone, open the project and Auto Edit. Choose “Desktop apps” in its settings and press “Let desktop apps edit”.")
        }
    }

    private func snippet(_ text: String, name: String) -> some View {
        HStack(alignment: .top) {
            Text(text).font(.callout.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == name ? "Copied" : "Copy") {
                Clipboard.copy(text)
                copied = name
            }
            .buttonStyle(Pill())
        }
        .padding(10).background(Look.background, in: .rect(cornerRadius: 10))
    }

    static func quoted(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func config(_ command: [String]) -> String {
        struct Server: Encodable { var command: String; var args: [String] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        let servers = ["mcpServers": ["single-scene": Server(command: command.first ?? "", args: Array(command.dropFirst()))]]
        return (try? encoder.encode(servers)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
