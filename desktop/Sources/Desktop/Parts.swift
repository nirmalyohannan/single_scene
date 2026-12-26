import SwiftUI

struct StatusLine: View {
    var runner: BridgeRunner
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(colour).frame(width: 9, height: 9)
            Text(runner.headline).font(.headline)
        }
        .accessibilityElement(children: .combine)
    }

    private var colour: Color {
        switch runner.state {
        case .running: runner.connected.isEmpty && runner.jobs.isEmpty ? Look.muted : Look.good
        case .starting: Look.muted
        case .inUse, .failed: Look.warning
        }
    }
}

/// What to do if the bridge does not run.
struct ProblemText: View {
    var state: BridgeRunner.State
    var body: some View {
        switch state {
        case .inUse:
            Text("scene_bridge is running in a Terminal window. Stop it there with Control-C, and this app takes over by itself.")
                .foregroundStyle(Look.muted).font(.callout)
        case .failed(let why):
            Text("\(why). The app tries again every few seconds.").foregroundStyle(Look.muted).font(.callout)
        case .starting, .running:
            EmptyView()
        }
    }
}

struct JobRow: View {
    var job: Job
    var stop: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.project ?? "A project").font(.body.weight(.semibold))
                    Text(job.ai).foregroundStyle(Look.muted).font(.callout)
                }
                Spacer()
                Button("Stop", action: stop).buttonStyle(Pill())
            }
            Capsule().fill(Look.working).frame(height: 3)
            HStack {
                Text(job.provider == "desktop" ? "Open for AI apps on this Mac" : job.doing)
                Spacer()
                Text(job.started, style: .timer).monospacedDigit()
            }
            .font(.callout)
            HStack {
                Text(job.device)
                Spacer()
                Text(job.steps == 1 ? "1 step" : "\(job.steps) steps")
            }
            .font(.caption).foregroundStyle(Look.muted)
        }
    }
}

struct DeviceRow: View {
    var device: Device
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "iphone.gen2").foregroundStyle(device.connected ? .white : Look.muted)
            Text(device.name)
            Spacer()
            Group {
                if device.connected {
                    Text("Connected").foregroundStyle(Look.good)
                } else {
                    Text("Seen \(device.seen, format: .relative(presentation: .named))").foregroundStyle(Look.muted)
                }
            }
            .font(.callout)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LimitBars: View {
    var limits: Limits
    var now = Date()
    var body: some View {
        ForEach(limits.windows, id: \.label) { window in
            let over = window.isOver(at: now)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(window.label)
                    Spacer()
                    Text(over ? "Began anew" : window.used.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                }
                .font(.callout)
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Look.raised)
                        Capsule()
                            .fill(window.used > 0.85 ? Look.warning : .white)
                            .frame(width: over ? 0 : space.size.width * min(1, max(0, window.used)))
                    }
                }
                .frame(height: 5)
                if let resets = window.resets, !over {
                    Text("Resets \(resets, format: .dateTime.weekday().hour().minute())")
                        .font(.caption).foregroundStyle(Look.muted)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct ToolRow: View {
    var tool: Tool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(colour).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.label)
                Text(detail).font(.callout).foregroundStyle(Look.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var works: Bool { tool.installed && tool.ready && tool.problem == nil }
    private var icon: String { works ? "checkmark.circle.fill" : tool.installed && !tool.ready ? "clock" : "exclamationmark.circle" }
    private var colour: Color { works ? Look.good : tool.installed && !tool.ready ? Look.muted : Look.warning }
    private var detail: String {
        if !tool.installed { return "Not installed on this Mac" }
        if let problem = tool.problem { return problem }
        if !tool.ready { return "Checking…" }
        return tool.models.isEmpty ? "Ready" : tool.models.map(\.label).joined(separator: ", ")
    }
}
