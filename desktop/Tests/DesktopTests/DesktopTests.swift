import AppKit
import SwiftUI
import Testing

@testable import Desktop

let line = #"""
{"t":"status","port":47800,"devices":[{"id":"a","name":"Test phone","seen":"2026-12-26T16:30:24.803185Z","connected":true},{"id":"b","name":"Old phone","seen":"2026-12-20T10:00:00.000Z","connected":false}],"jobs":[{"id":"t1","provider":"claude","label":"Claude Code","model":"Opus","effort":"xhigh","project":"Beach film","device":"Test phone","started":"2026-12-26T16:30:23.439294Z","steps":3,"step":"contact_sheet"}],"tools":[{"id":"claude","label":"Claude Code","models":[{"id":"opus","label":"Opus"}],"ready":true,"installed":true},{"id":"agy","label":"Antigravity","models":[],"ready":false,"installed":false}],"history":[{"provider":"claude","label":"Claude Code","device":"Test phone","started":"2026-12-26T15:00:00.000Z","steps":4,"seconds":75,"read":120000,"written":900},{"provider":"claude","label":"Claude Code","device":"Test phone","started":"2026-12-26T14:00:00.000Z","steps":0,"seconds":5,"ended":"failed"},{"provider":"desktop","label":"Desktop apps","device":"Test phone","started":"2026-12-26T13:00:00.000Z","steps":2,"seconds":900,"ended":"stopped"},{"provider":"claude","label":"Claude Code","device":"Test phone","started":"2026-11-30T13:00:00.000Z","steps":2,"seconds":10}],"limits":{"claude":{"read":"2026-12-26T16:00:00.000Z","windows":[{"label":"5 hours","used":0.13,"resets":"2026-12-26T18:30:00.000Z"},{"label":"Week","used":0.9}]}},"addresses":["192.168.1.2"],"pairing":"example","command":["/a b/scene_bridge","mcp"]}
"""#

func sample() throws -> Status {
    guard case .status(let status) = try Report(line: line) else { throw CancellationError() }
    return status
}

@Test func readsWhatTheBridgeReports() throws {
    let status = try sample()
    #expect(status.devices.map(\.connected) == [true, false])
    #expect(status.jobs[0].ai == "Claude Code · Opus · Very high")
    #expect(status.jobs[0].doing == "Looking at the footage")
    #expect(status.history[1].ended == "failed")
    #expect(try Report(line: #"{"t":"error","inUse":true,"message":"x"}"#) == .failed(inUse: true, message: "x"))
    #expect(throws: (any Error).self) { try Report(line: "not json") }
}

@Test func addsUpTheUse() throws {
    let since = try Date("2026-12-26T00:00:00Z", strategy: .iso8601)
    let usage = Usage.of(try sample().history, since: since)
    #expect(usage.map(\.label) == ["Claude Code", "Desktop apps"])
    #expect(usage[0].jobs == 2 && usage[0].seconds == 80 && usage[0].read == 120_000 && usage[0].written == 900)
    #expect(usage[1].seconds == 0, "being open is not working")
}

@Test func limitsEndWithTheirWindow() throws {
    let windows = try #require(try sample().limits["claude"]).windows
    let resets = try #require(windows[0].resets)
    #expect(!windows[0].isOver(at: resets.addingTimeInterval(-1)))
    #expect(windows[0].isOver(at: resets.addingTimeInterval(1)))
    #expect(!windows[1].isOver(at: .distantFuture))
}

@Test func findsToolsOutsideTheUsualPlaces() async {
    let path = await BridgeRunner.searchPath().split(separator: ":")
    #expect(path.contains("/usr/bin") && path.contains("/opt/homebrew/bin"))
}

/// Draws the screens to look at: SHOTS=<folder> swift test
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SHOTS"] != nil))
func drawsTheScreens() throws {
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]!)
    func shot(_ view: some View, _ name: String, _ size: NSSize?) throws {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(size ?? host.fittingSize)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "\(name).png"))
    }
    var empty = try sample()
    empty.devices = []; empty.jobs = []; empty.history = []; empty.limits = [:]
    let busy = BridgeRunner(state: .running, status: try sample())
    try shot(MenuView(runner: busy, open: { _ in }, quit: {}), "menu-busy", nil)
    try shot(MenuView(runner: BridgeRunner(state: .running, status: empty), open: { _ in }, quit: {}), "menu-new", nil)
    try shot(MenuView(runner: BridgeRunner(state: .inUse, status: nil), open: { _ in }, quit: {}), "menu-inuse", nil)
    for page in MainView.Page.allCases {
        let place = MainView.Place()
        place.page = page
        try shot(MainView(runner: busy, place: place), "main-\(page)", NSSize(width: 780, height: 700))
    }
    let icon = NSImage(size: NSSize(width: 168, height: 128), flipped: false) { rect in
        NSColor.white.setFill(); rect.fill()
        MenuIcon.image(filled: 1, strength: 1).draw(in: rect)
        return true
    }
    try NSBitmapImageRep(data: icon.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        .write(to: folder.appending(path: "icon.png"))
}
