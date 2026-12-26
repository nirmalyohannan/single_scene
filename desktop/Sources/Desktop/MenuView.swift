import SwiftUI

/// Opens from the menu bar: what is going on now.
struct MenuView: View {
    var runner: BridgeRunner
    var open: (MainView.Page) -> Void
    var quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                StatusLine(runner: runner)
                Spacer()
            }
            ProblemText(state: runner.state)
            ForEach(runner.jobs, id: \.id) { job in
                Card { JobRow(job: job) { if let id = job.id { runner.stopJob(id) } } }
            }
            if runner.state == .running, let status = runner.status {
                Card {
                    if runner.connected.isEmpty {
                        Text(status.devices.isEmpty ? "No phone is paired yet" : "No phone is connected. Open Single Scene on your phone")
                            .foregroundStyle(Look.muted).font(.callout)
                        if status.devices.isEmpty {
                            Button("Connect a phone") { open(.phones) }.buttonStyle(Pill(strong: true))
                        }
                    } else {
                        ForEach(runner.connected) { DeviceRow(device: $0) }
                    }
                }
                if let limits = status.limits["claude"] {
                    Card {
                        Text("Claude plan").font(.callout.weight(.semibold))
                        LimitBars(limits: limits)
                    }
                }
                // One AI is enough, so a missing second one is no problem.
                let noAI = !status.tools.contains(where: \.installed)
                ForEach(status.tools.filter { noAI || $0.installed && $0.problem != nil }) { tool in
                    Card { ToolRow(tool: tool) }
                }
            }
            HStack {
                Button("Open") { open(.overview) }.buttonStyle(Pill(strong: true))
                Spacer()
                Button("Quit", action: quit).buttonStyle(Pill())
            }
        }
        .padding(16)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .background(Look.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}
