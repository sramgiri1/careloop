import SwiftUI
import LocalAuthentication
import UniformTypeIdentifiers

@MainActor
final class SoloWorkspace: ObservableObject {
    @Published private(set) var snapshot = SoloSnapshot()
    @Published private(set) var inAppOnly = Set<UUID>()
    @Published private(set) var ready = false
    @Published var errorMessage: String?
    private var store: SoloStore?
    private var revision = 0
    private static let requiresUnlock = "careloop.solo.requiresUnlock"

    private var fixtureDirectory: URL? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-careloop-ui-solo-fixture") {
            return FileManager.default.temporaryDirectory.appendingPathComponent("CareLoopUITest")
        }
        #endif
        return nil
    }

    func open() async {
        guard !ready else { return }
        do {
            if fixtureDirectory == nil, UserDefaults.standard.bool(forKey: Self.requiresUnlock) {
                try await authenticate("Open your private CareLoop workspace")
            }
            let database = try SoloStore(directory: fixtureDirectory)
            #if DEBUG
            if fixtureDirectory != nil && ProcessInfo.processInfo.arguments.contains("-careloop-ui-reset-session") {
                try database.erase()
            }
            #endif
            let saved = try database.load()
            store = database
            snapshot = saved
            ready = true
            refresh()
        } catch {
            errorMessage = "Unable to open private records. Unlock this device and try again. No records were reset."
        }
    }

    func leave() {
        if fixtureDirectory == nil {
            UserDefaults.standard.set(true, forKey: Self.requiresUnlock)
        }
        ready = false
        snapshot = SoloSnapshot()
        store = nil
    }

    private func authenticate(_ reason: String) async throws {
        guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        else { throw CocoaError(.userCancelled) }
    }

    func exportData() async throws -> Data {
        try await authenticate("Export a copy of private CareLoop records")
        guard ready else { throw CocoaError(.fileReadNoPermission) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    func erase() async {
        guard let store else { return }
        do {
            try await authenticate("Erase all private CareLoop records on this device")
            guard ready else { return }
            try store.erase()
            snapshot = SoloSnapshot()
            reconcile()
        } catch { errorMessage = "Could not erase private data. Please try again." }
    }

    @discardableResult
    func update(_ edit: (inout SoloSnapshot) throws -> Void) -> Bool {
        guard let store else { return false }
        do {
            var next = snapshot
            try edit(&next)
            SoloSchedule.refresh(&next)
            if next != snapshot {
                try store.save(next)
                snapshot = next
            }
            reconcile()
            return true
        } catch {
            errorMessage = "Changes were not saved. Check available storage and try again."
            return false
        }
    }

    func refresh() { update { _ in } }

    private func reconcile() {
        revision += 1
        guard fixtureDirectory == nil else { return }
        let generation = revision
        let items = snapshot.items
        Task {
            guard generation == revision else { return }
            let report = await SoloReminders.shared.reconcile(items)
            if generation == revision { inAppOnly = report.inAppOnly }
        }
    }
}

private struct SoloExport: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SoloRoot: View {
    @StateObject private var workspace = SoloWorkspace()
    @State private var settings = false
    @Environment(\.scenePhase) private var phase
    let openCircles: () -> Void

    var body: some View {
        Group {
            if workspace.ready {
                SoloHomeView { settings = true }
                    .sheet(isPresented: $settings) {
                        SoloSettings {
                            settings = false
                            workspace.leave()
                            openCircles()
                        }
                    }
            } else {
                VStack(spacing: 20) {
                    Label("Private workspace", systemImage: "lock.fill").font(.title2)
                    Button("Unlock") { Task { await workspace.open() } }
                    Button("Return to care circles", action: openCircles)
                }
            }
        }
        .environmentObject(workspace)
        .task { await workspace.open() }
        .onChange(of: phase) { if $0 == .active && workspace.ready { workspace.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            workspace.refresh()
        }
        .overlay {
            if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
        .alert("Private workspace", isPresented: Binding(
            get: { workspace.errorMessage != nil && !settings },
            set: { if !$0 { workspace.errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(workspace.errorMessage ?? "") }
    }
}

private struct SoloSettings: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var confirmErase = false
    @State private var confirmSwitch = false
    @State private var exporting = false
    @State private var document: SoloExport?
    @State private var status = ""
    let openCircles: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Reminders") {
                    Button("Enable notifications") {
                        Task {
                            let enabled = try? await SoloReminders.shared.requestPermission()
                            status = enabled == true ? "Notifications enabled." : "Check notification permissions in Settings."
                            workspace.refresh()
                        }
                    }
                    if !workspace.inAppOnly.isEmpty {
                        Text("\(workspace.inAppOnly.count) reminders are in app only.")
                    }
                    if !status.isEmpty { Text(status) }
                }
                Section("On this device") {
                    Text("Private records are excluded from backups. Exported copies may contain sensitive details and remain wherever you save them.")
                    Button("Export JSON") {
                        Task {
                            do {
                                document = SoloExport(data: try await workspace.exportData())
                                exporting = true
                            } catch { workspace.errorMessage = "Export unavailable. Verify your identity and try again." }
                        }
                    }
                    Button("Erase all private records", role: .destructive) { confirmErase = true }
                    if let error = workspace.errorMessage { Text(error).foregroundColor(.red) }
                }
                Button("Switch to care circles") { confirmSwitch = true }
                    .accessibilityIdentifier("workspace.openCircles")
            }
            .navigationTitle("Private settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Erase private records and reminders?", isPresented: $confirmErase) {
                Button("Cancel", role: .cancel) {}
                Button("Erase", role: .destructive) { Task { await workspace.erase() } }
            } message: { Text("This action cannot be undone. Care circles and exported copies are unaffected.") }
            .alert("Switch to care circles?", isPresented: $confirmSwitch) {
                Button("Cancel", role: .cancel) {}
                Button("Switch", action: openCircles).accessibilityIdentifier("workspace.confirmSwitch")
            } message: { Text("Private notes stay on this device. Returning to them requires device authentication.") }
            .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                          defaultFilename: "CareLoop-private") { result in
                document = nil
                if case .failure = result { workspace.errorMessage = "The export could not be saved." }
            }
        }
    }
}
