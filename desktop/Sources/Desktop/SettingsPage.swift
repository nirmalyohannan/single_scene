import ServiceManagement
import SwiftUI

struct SettingsPage: View {
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    private var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/SingleSceneBridge")
    }

    var body: some View {
        Card {
            Toggle("Start when I log in", isOn: $atLogin)
                .toggleStyle(.switch).tint(Look.good)
                .onChange(of: atLogin) { _, on in change(on) }
            Text("It then waits in the menu bar, so your phone can always reach it while the Mac is awake.").foregroundStyle(Look.muted)
            if let problem { Text(problem).foregroundStyle(Look.warning) }
        }
        Card {
            Text("Sleep").font(.headline)
            Text("The Mac stays awake while an AI works. At other times it sleeps as usual, and your phone cannot reach it then.")
                .foregroundStyle(Look.muted)
        }
        Card {
            Text("Stored on this Mac").font(.headline)
            Text("Pairing keys, a list of requests of the last 30 days without their words, and a log. AI chats are deleted when you delete them on the phone, or 30 days after their last use.")
                .foregroundStyle(Look.muted)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }.buttonStyle(Pill())
        }
    }

    private func change(_ on: Bool) {
        let service = SMAppService.mainApp
        guard on != (service.status == .enabled) else { return }
        problem = nil
        do {
            if on { try service.register() } else { try service.unregister() }
            if on, service.status == .requiresApproval {
                problem = "Allow it in System Settings, General, Login Items."
            }
        } catch {
            problem = error.localizedDescription
            atLogin = service.status == .enabled
        }
    }
}
