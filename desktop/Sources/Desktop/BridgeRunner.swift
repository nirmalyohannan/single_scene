import AppKit
import Observation

/// Runs scene_bridge inside the app and knows what it reports.
@MainActor @Observable
final class BridgeRunner {
    enum State: Equatable {
        case starting
        case running
        /// Another copy runs, for example in Terminal.
        case inUse
        case failed(String)
    }

    private(set) var state = State.starting
    private(set) var status: Status?

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var ending = false
    @ObservationIgnored private let program: URL

    init(program: URL) {
        self.program = program
    }

    /// For previews and tests.
    init(state: State, status: Status?) {
        program = URL(fileURLWithPath: "/usr/bin/false")
        self.state = state
        self.status = status
    }

    var jobs: [Job] { state == .running ? status?.jobs ?? [] : [] }
    var connected: [Device] { state == .running ? status?.devices.filter(\.connected) ?? [] : [] }

    var headline: String {
        switch state {
        case .starting: "Starting…"
        case .inUse: "Already running somewhere else"
        case .failed: "Not running"
        case .running where !jobs.isEmpty: jobs.count == 1 ? "AI is working" : "\(jobs.count) AI jobs are working"
        case .running where connected.isEmpty: "Waiting for your phone"
        case .running: "Ready"
        }
    }

    func start() {
        Task {
            let path = await Self.searchPath()
            launch(path: path)
        }
    }

    private func launch(path: String) {
        guard !ending else { return }
        let process = Process()
        process.executableURL = program
        process.arguments = ["app"]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        process.environment = environment
        let output = Pipe(), input = Pipe()
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.ended(path: path) }
        }
        do {
            try process.run()
        } catch {
            state = .failed(error.localizedDescription)
            return onChange()
        }
        self.process = process
        self.input = input.fileHandleForWriting
        Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines { receive(line) }
            } catch {
                // It ended; see terminationHandler.
            }
        }
    }

    private func receive(_ line: String) {
        switch try? Report(line: line) {
        case .status(let status):
            state = .running
            self.status = status
        case .failed(let inUse, let message):
            state = inUse ? .inUse : .failed(message)
        case nil:
            return
        }
        stayAwake()
        onChange()
    }

    /// The Mac must not fall asleep while an AI works.
    private func stayAwake() {
        if jobs.isEmpty {
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
        } else if awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(
                options: .idleSystemSleepDisabled, reason: "An AI is editing",
            )
        }
    }

    private func ended(path: String) {
        process = nil
        input = nil
        guard !ending else { return }
        if state == .running || state == .starting { state = .failed("It stopped unexpectedly") }
        stayAwake()
        onChange()
        Task {
            try? await Task.sleep(for: .seconds(5))
            launch(path: path)
        }
    }

    /// Closing its input ends it, also its running jobs.
    func stop() {
        ending = true
        try? input?.close()
        guard let process, process.isRunning else { return }
        let limit = Date(timeIntervalSinceNow: 6)
        while process.isRunning, Date() < limit { usleep(50_000) }
        if process.isRunning { process.terminate() }
    }

    private func send(_ command: [String: String]) {
        guard let input, let data = try? JSONEncoder().encode(command) else { return }
        try? input.write(contentsOf: data + Data("\n".utf8))
    }

    func stopJob(_ id: String) { send(["do": "stop", "job": id]) }
    func refreshTools() { send(["do": "refresh"]) }
    func renewPairing() { send(["do": "renew"]) }

    /// Apps do not get the search path of Terminal, where claude and agy are.
    nonisolated static func searchPath() async -> String {
        let environment = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let mark = "scene-path:"
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: environment["SHELL"] ?? "/bin/zsh")
        shell.arguments = ["-ilc", "echo; echo \(mark)\"$PATH\""]
        let output = Pipe()
        shell.standardOutput = output
        shell.standardInput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        guard (try? shell.run()) != nil else { return usual.joined(separator: ":") }
        // Some shell settings wait for an answer that never comes.
        let limit = Task {
            try await Task.sleep(for: .seconds(8))
            shell.terminate()
        }
        var found: [String] = []
        do {
            for try await line in output.fileHandleForReading.bytes.lines where line.hasPrefix(mark) {
                found = line.dropFirst(mark.count).split(separator: ":").map(String.init)
                break
            }
        } catch {
            // The usual places have to do.
        }
        limit.cancel()
        if shell.isRunning { shell.terminate() }
        return (found + usual.filter { !found.contains($0) }).joined(separator: ":")
    }
}
