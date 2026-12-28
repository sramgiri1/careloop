import SwiftUI
import CryptoKit
import LocalAuthentication
import UniformTypeIdentifiers

/// Device-only addendum to an authorized receiver. Contains no copy of a task or circle.
/// The caller verifies membership before load and locks on logout, loss of access or background.
@MainActor
final class CallJournal: ObservableObject {
    struct Question: Identifiable, Codable, Equatable {
        let id: UUID
        let text: String
        let createdAt: Date
    }

    private struct Record: Codable {
        var version = 1
        var checkpoint: Date?
        var questions: [Question] = []
    }

    enum Failure: Error { case locked, invalid, unavailable, superseded }
    private let directory: URL?
    private var file: URL?
    @Published private var record = Record()
    @Published private(set) var session = UUID()
    @Published private(set) var isLoaded = false

    var checkpoint: Date? { record.checkpoint }
    var questions: [Question] { record.questions }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first?.appendingPathComponent("CallQuestions", isDirectory: true)
    }

    func lock() {
        isLoaded = false
        session = UUID()
        record = Record()
        file = nil
    }

    private static func ownerPrefix(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + "-"
    }

    // Older releases used only a combined digest. Migrate a file once its
    // owner is known. Never guess ownership on a shared device.
    func eraseAccount(_ id: String) throws {
        lock()
        guard let directory, !id.isEmpty else { throw Failure.invalid }
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for url in files where url.lastPathComponent.hasPrefix(Self.ownerPrefix(id)) && url.pathExtension == "json" {
            try fm.removeItem(at: url)
        }
    }

    func load(userID: String, circleID: String, receiverID: String) throws {
        lock()
        let ids = [userID, circleID, receiverID]
        guard let directory, ids.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw Failure.invalid }
        let digest = SHA256.hash(data: try JSONEncoder().encode(ids))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        let legacy = directory.appendingPathComponent(name).appendingPathExtension("json")
        let url = directory.appendingPathComponent(Self.ownerPrefix(userID) + name).appendingPathExtension("json")
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        try protect(directory)
        if fm.fileExists(atPath: legacy.path), !fm.fileExists(atPath: url.path) {
            try fm.moveItem(at: legacy, to: url)
        }
        do {
            let data = try Data(contentsOf: url)
            try protect(url)
            let saved = try JSONDecoder().decode(Record.self, from: data)
            guard saved.version == 1 else { throw Failure.invalid }
            record = saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A missing file is the only supported fresh start.
        }
        file = url
        isLoaded = true
    }

    private func protect(_ source: URL) throws {
        var url = source
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                              ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    private func save(_ next: Record) throws {
        guard isLoaded, let file else { throw Failure.locked }
        try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        do { try protect(file) }
        catch {
            // A replacement already took place. Never overwrite it from stale memory.
            lock()
            throw error
        }
        record = next
    }

    func add(_ input: String) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 2000 else { throw Failure.invalid }
        var next = record
        next.questions.append(Question(id: UUID(), text: text, createdAt: Date()))
        try save(next)
    }

    func markCall(at instant: Date) throws {
        guard checkpoint.map({ instant >= $0 }) ?? true else { throw Failure.superseded }
        var next = record
        next.checkpoint = instant
        try save(next)
    }

    private func authenticate(_ reason: String) async throws {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw Failure.unavailable
        }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        else { throw Failure.locked }
    }

    private func verifiedQuestion(_ id: UUID, reason: String) async throws -> Question {
        guard isLoaded else { throw Failure.locked }
        let authorizedSession = session
        try await authenticate(reason)
        guard isLoaded, session == authorizedSession,
              let question = questions.first(where: { $0.id == id }) else { throw Failure.locked }
        return question
    }

    func exportQuestion(_ id: UUID) async throws -> Data {
        let current = session
        let question = try await verifiedQuestion(id, reason: "Export this private question.")
        guard isLoaded, session == current else { throw Failure.locked }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(question)
    }

    func deleteQuestion(_ id: UUID) async throws {
        let current = session
        let question = try await verifiedQuestion(id, reason: "Delete this private question.")
        guard isLoaded, session == current else { throw Failure.locked }
        var next = record
        next.questions.removeAll { $0.id == question.id }
        try save(next)
    }
}

private struct QuestionFile: FileDocument {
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

struct PrivateQuestionsSection: View {
    @ObservedObject var journal: CallJournal
    let onConvert: () -> Void
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if journal.isLoaded {
            PrivateQuestionsContent(journal: journal, onConvert: onConvert)
                .id(journal.session)
                .privacySensitive()
                .opacity(phase == .active ? 1 : 0)
                .accessibilityHidden(phase != .active)
        }
    }
}

private struct PrivateQuestionsContent: View {
    @ObservedObject var journal: CallJournal
    let onConvert: () -> Void
    @State private var draft = ""
    @State private var deleteID: UUID?
    @State private var exportID: UUID?
    @State private var output: QuestionFile?
    @State private var exporting = false
    @State private var failed = false
    @State private var busy = false

    var body: some View {
        Section {
            ForEach(journal.questions) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: item.text)
                    Menu("Question actions") {
                        Button("Start a blank circle task", action: onConvert)
                        Button("Export private copy") { exportID = item.id }
                        Button("Delete", role: .destructive) { deleteID = item.id }
                    }
                    .frame(minHeight: 44)
                    .disabled(busy)
                }
            }
            TextField("Question for the next call", text: $draft, axis: .vertical)
                .lineLimit(2...6)
                .autocorrectionDisabled()
                .accessibilityIdentifier("call.privateQuestion")
            if draft.count > 2000 {
                Text("Shorten the question to 2,000 characters.").font(.footnote)
            }
            Button("Save privately") {
                do {
                    try journal.add(draft)
                    draft = ""
                } catch { failed = true }
            }
            .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 2000)
            .frame(minHeight: 44)
        } header: {
            Text("Private questions · Only me")
        } footer: {
            Text("Saved on this device only. Save before leaving. Starting a task never copies your question.")
        }
        .alert("Delete this private question?", isPresented: Binding(
            get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }
        ), presenting: deleteID) { id in
            Button("Delete", role: .destructive) { perform(id, deleting: true) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Export a copy outside CareLoop?", isPresented: Binding(
            get: { exportID != nil }, set: { if !$0 { exportID = nil } }
        ), presenting: exportID) { id in
            Button("Export") { perform(id, deleting: false) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The selected location controls who can read the copy. Deleting the question here will not delete that file.")
        }
        .fileExporter(isPresented: $exporting, document: output, contentType: .json,
                      defaultFilename: "Private question") { result in
            output = nil
            if case .failure = result { failed = true }
        }
        .alert("Action unavailable", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check device authentication and available storage, then try again.")
        }
    }

    private func perform(_ id: UUID, deleting: Bool) {
        let session = journal.session
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if deleting {
                    try await journal.deleteQuestion(id)
                } else {
                    let data = try await journal.exportQuestion(id)
                    guard session == journal.session, journal.isLoaded else { return }
                    output = QuestionFile(data: data)
                    exporting = true
                }
            } catch {
                if session == journal.session { failed = true }
            }
        }
    }
}
