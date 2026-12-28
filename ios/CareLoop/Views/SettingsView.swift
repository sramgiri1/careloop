import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var showCircleSwitcher = false
    @State private var showInsights = false
    @State private var showDeleteAlert = false
    @State private var showLeaveAlert = false
    @State private var showPeopleAccess = false
    @State private var showRecipientManagement = false
    @State private var showCircleSettings = false
    @State private var dangerLoading = false
    @State private var error: String?
    @State private var preview = "private"
    @State private var widgetDetails = false
    @State private var notifAssignments = true
    @State private var notifEscalations = true
    @State private var notifDigest = true
    @State private var savingPrefs = false
    @State private var prefsLoaded = false
    @State private var saveTask: Task<Void, Never>? = nil

    private var role: MemberRole { appState.userRole }
    private var isAdmin: Bool { role == .admin }
    private var activeCircle: CareCircle? { appState.activeCircle }

    var body: some View {
        NavigationStack {
            List {
                // MARK: Account
                if let user = appState.currentUser {
                    Section("Account") {
                        LabeledContent("Name",  value: user.name)
                        LabeledContent("Email", value: user.email)
                        NavigationLink("Privacy & Account") { AccountPrivacyView(user: user) }
                            .accessibilityIdentifier("account-privacy")
                    }
                }

                // MARK: Care Circle (read-only info)
                if let circle = activeCircle {
                    Section("Care Circle") {
                        LabeledContent("Active circle", value: circle.name)
                        if !circle.recipientDisplaySummary.isEmpty {
                            LabeledContent("Care receivers", value: circle.recipientDisplaySummary)
                        }
                        LabeledContent("Archive completed tasks",
                                       value: "\(circle.archiveAfterDays) day\(circle.archiveAfterDays == 1 ? "" : "s")")
                        if isAdmin || role == .member {
                            Button(isAdmin ? "People & Access" : "Support Team") {
                                showPeopleAccess = true
                            }
                        }
                        if isAdmin {
                            Button("Care Receiver Management") { showRecipientManagement = true }
                            Button("Care Circle Settings") { showCircleSettings = true }
                            Button("Completion Insights") { showInsights = true }
                            LabeledContent("Care Circle code", value: circle.id)
                                .font(.caption)
                            ShareLink("Share Care Circle code", item: circle.id)
                        }
                    }
                }

                // MARK: Your Circles
                if !appState.circleMemberships.isEmpty {
                    Section("Your Care Circles") {
                        ForEach(appState.circleMemberships) { membership in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(membership.circle?.name ?? "Care Circle")
                                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                                    Text(membership.circle?.recipientDisplaySummary ?? "")
                                        .font(.system(size: 13, weight: .medium, design: .rounded))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(membership.role.displayLabel)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(membership.circleId == activeCircle?.id
                                                     ? Color(red: 0.12, green: 0.68, blue: 0.49)
                                                     : .secondary)
                            }
                        }
                        Button("Manage Care Circles") { showCircleSwitcher = true }
                    }
                }

                // MARK: Danger Zone
                if let circle = activeCircle, isAdmin || role == .member {
                    Section {
                        if isAdmin {
                            Button(role: .destructive) {
                                showDeleteAlert = true
                            } label: {
                                HStack {
                                    if dangerLoading {
                                        ProgressView().tint(.red)
                                    } else {
                                        Label("Delete \"\(circle.name)\"", systemImage: "trash.fill")
                                    }
                                }
                            }
                            .disabled(dangerLoading)
                        } else if role == .member {
                            Button(role: .destructive) {
                                showLeaveAlert = true
                            } label: {
                                HStack {
                                    if dangerLoading {
                                        ProgressView().tint(.red)
                                    } else {
                                        Label("Leave \"\(circle.name)\"", systemImage: "rectangle.portrait.and.arrow.right")
                                    }
                                }
                            }
                            .disabled(dangerLoading)
                        }
                    } header: {
                        Text("Danger Zone")
                    } footer: {
                        if isAdmin {
                            Text("Permanently deletes this circle, all tasks, and removes all members. This cannot be undone.")
                        } else {
                            Text("You'll be removed from this circle. Admins can re-invite you if needed.")
                        }
                    }
                }

                // MARK: Notifications
                if let user = appState.currentUser {
                    Section("Notifications") {
                        Picker("Push previews", selection: $preview) {
                            Text("Private").tag("private")
                            Text("Update type only").tag("balanced")
                            Text("Task details and actions").tag("detailed")
                        }
                        .onChange(of: preview) { _ in
                            guard prefsLoaded else { return }
                            saveNotifPrefs(userId: user.id)
                        }
                        Text("Detailed alerts may show names and task titles on the Lock Screen. Your iPhone preview settings also apply.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Toggle("Show planner details on widgets", isOn: $widgetDetails)
                            .onChange(of: widgetDetails) { value in
                                guard prefsLoaded, let circle = activeCircle else { return }
                                UserDefaults.standard.set(value, forKey: "widgets.details." + user.id)
                                PlannerActions.clear()
                                Task { await PlannerActions.refresh(user.id, circle.id, role) }
                            }
                        Text("Widgets show activity summaries by default. Turn on to show task and visit titles, people and task actions on this device.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Toggle("Task assignments", isOn: $notifAssignments)
                            .onChange(of: notifAssignments) { _ in guard prefsLoaded else { return }; saveNotifPrefs(userId: user.id) }
                            .accessibilityIdentifier("settings-notif-assignments")
                        Toggle("Escalation alerts", isOn: $notifEscalations)
                            .onChange(of: notifEscalations) { _ in guard prefsLoaded else { return }; saveNotifPrefs(userId: user.id) }
                            .accessibilityIdentifier("settings-notif-escalations")
                        Toggle("Daily digest", isOn: $notifDigest)
                            .onChange(of: notifDigest) { _ in guard prefsLoaded else { return }; saveNotifPrefs(userId: user.id) }
                            .accessibilityIdentifier("settings-notif-digest")
                        if savingPrefs {
                            HStack {
                                Spacer()
                                ProgressView().scaleEffect(0.8)
                                Spacer()
                            }
                        }
                    }
                }

                // MARK: Sign Out
                if let err = error {
                    Section {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Join or Create Another Care Circle") { showCircleSwitcher = true }
                    Button("Sign Out", role: .destructive) { appState.signOut() }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                if let user = appState.currentUser {
                    preview = user.notificationPreview ?? "private"
                    widgetDetails = UserDefaults.standard.bool(forKey: "widgets.details." + user.id)
                    notifAssignments = user.notifAssignments ?? true
                    notifEscalations = user.notifEscalations ?? true
                    notifDigest      = user.notifDigest      ?? true
                }
                // Set prefsLoaded after onChange handlers have processed the initial state mutations
                Task { @MainActor in prefsLoaded = true }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        appState.clearActiveCircleSelection()
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                }
            }
            // Delete alert — admin only
            .alert("Delete \"\(activeCircle?.name ?? "this circle")\"?",
                   isPresented: $showDeleteAlert) {
                Button("Delete", role: .destructive) { Task { await deleteCircle() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete the circle, all tasks, and remove every member. This cannot be undone.")
            }
            // Leave alert — member + recipient
            .alert("Leave \"\(activeCircle?.name ?? "this circle")\"?",
                   isPresented: $showLeaveAlert) {
                Button("Leave", role: .destructive) { Task { await leaveCircle() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You'll be removed from this circle. Admins can re-invite you if you change your mind.")
            }
            .sheet(isPresented: $showCircleSwitcher) {
                CircleSwitcherView().environmentObject(appState)
            }
            .sheet(isPresented: $showPeopleAccess) {
                MemberListView().environmentObject(appState)
            }
            .sheet(isPresented: $showRecipientManagement) {
                RecipientManagementView().environmentObject(appState)
            }
            .sheet(isPresented: $showCircleSettings) {
                if let circle = activeCircle {
                    CircleSettingsView(circle: circle).environmentObject(appState)
                }
            }
            .sheet(isPresented: $showInsights) {
                NavigationStack {
                    AdminInsightsView().environmentObject(appState)
                }
            }
        }
        .careLoopBrandBanner()
    }

    // MARK: – Actions

    private func saveNotifPrefs(userId: String) {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            savingPrefs = true
            do {
                let updated: CareUser
                if UITestScenario.current != nil, var localUser = appState.currentUser {
                    localUser.notifAssignments = notifAssignments
                    localUser.notifEscalations = notifEscalations
                    localUser.notifDigest = notifDigest
                    localUser.notificationPreview = preview
                    updated = localUser
                } else {
                    updated = try await APIClient.shared.updateNotificationPreferences(
                        userId: userId,
                        notifAssignments: notifAssignments,
                        notifEscalations: notifEscalations,
                        notifDigest: notifDigest, notificationPreview: preview
                    )
                }
                if appState.currentUser?.id == userId && !Task.isCancelled {
                    appState.currentUser?.notificationPreview = updated.notificationPreview
                    appState.currentUser?.notifAssignments = updated.notifAssignments
                    appState.currentUser?.notifEscalations = updated.notifEscalations
                    appState.currentUser?.notifDigest = updated.notifDigest
                }
            } catch {
                self.error = error.localizedDescription
            }
            savingPrefs = false
        }
    }

    private func deleteCircle() async {
        guard let circleId = activeCircle?.id else { return }
        dangerLoading = true; error = nil
        do {
            try await APIClient.shared.deleteCircle(id: circleId)
            appState.clearActiveCircleSelection()
            try await appState.refreshMemberships()
        } catch {
            self.error = error.localizedDescription
            dangerLoading = false
        }
    }

    private func leaveCircle() async {
        guard let circleId = activeCircle?.id else { return }
        dangerLoading = true; error = nil
        do {
            try await APIClient.shared.leaveCircle(circleId: circleId)
            appState.clearActiveCircleSelection()
            try await appState.refreshMemberships()
        } catch {
            self.error = error.localizedDescription
            dangerLoading = false
        }
    }
}

private struct ProfileFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct AccountPrivacyView: View {
    let user: CareUser
    @EnvironmentObject private var appState: AppState
    @State private var sharing: [Sharing] = []
    @State private var change: Sharing?
    private struct Sharing: Decodable, Identifiable {
        let id, circle: String
        let paused: Bool
        let caregivers: [String]
    }
    private struct SharingResult: Decodable { let paused: Bool }
    @State private var history: [Receipt] = []
    @State private var loaded = false
    @State private var reviewing = false
    @State private var confirming = false
    @State private var exporting = false
    @State private var file: ProfileFile?
    @State private var busy = false
    @State private var message: String?

    private struct Receipt: Decodable {
        let version: String
        let acceptedAt: Date
    }
    private struct Acceptance: Decodable { let acceptedAt: Date }
    private struct Submission: Decodable { let receipt: String }
    private struct Export: Codable {
        struct Circle: Codable { let id, name: String }
        struct Membership: Codable {
            let role, joinedAt: String
            let circle: Circle?
        }
        struct Agreement: Codable { let version, digest, method, acceptedAt: String }
        struct Account: Codable {
            let name, email, createdAt, notificationPreview: String
            let phone, timezone: String?
            let notifAssignments, notifEscalations, notifDigest: Bool
            let receipts: [Agreement]
        }
        let exportedAt: String
        let account: Account
        let memberships: [Membership]
    }

    var body: some View {
        List {
            ForEach(sharing) { entry in
                Section {
                    Text(entry.circle).font(.headline)
                    Text(entry.caregivers.isEmpty ? "No active caregiver grants" : entry.caregivers.joined(separator: ", "))
                    Button(entry.paused ? "Allow new caregiver grants" : "Pause caregiver access") {
                        change = entry
                    }
                } header: {
                    Text("Access to my care profile")
                } footer: {
                    Text("Pausing removes current caregiver grants and blocks new ones. Organizers keep access. Allowing grants again does not restore anyone’s access.")
                }
            }
            Section("Agreements") {
                Button("Review Terms & Conditions") { reviewing = true }
                ForEach(history, id: \.version) { receipt in
                    VStack(alignment: .leading) {
                        Text(receipt.version)
                        Text("Accepted \(receipt.acceptedAt.formatted())").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if loaded && history.isEmpty {
                    Text("No versioned receipt on file. You can review and accept the current terms.")
                        .font(.footnote)
                }
            }
            Section {
                Button("Export account data") { Task { await exportProfile() } }
                    .accessibilityIdentifier("account-export")
                Link("Manage App Store subscriptions", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
            } footer: {
                Text("The JSON file includes your profile, preferences, agreement receipts and membership roles. It excludes shared care records and private questions. Keep the file somewhere safe.")
            }
            Section {
                Button("Delete account", role: .destructive) { confirming = true }
                    .accessibilityIdentifier("delete-account")
            } footer: {
                Text("Sign in within five minutes of exporting or requesting deletion. Deletion signs you out everywhere. Shared care may require review. App Store subscriptions must be canceled separately.")
            }
            if busy { ProgressView() }
            if let message { Text(message).foregroundStyle(.red) }
        }
        .disabled(busy)
        .navigationTitle("Privacy & Account")
        .task { await refresh() }
        .sheet(isPresented: $reviewing) {
            LegalTermsView(showsAcceptanceAction: loaded && !history.contains { $0.version == CareLoopLegalDocument.termsVersion }) {
                Task { await accept() }
            }
        }
        .confirmationDialog("Change caregiver access?", isPresented: Binding(
            get: { change != nil }, set: { if !$0 { change = nil } }
        ), presenting: change) { entry in
            Button(entry.paused ? "Allow new grants" : "Remove caregiver grants") {
                Task { await updateSharing(entry) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("This applies to \(entry.circle). Organizer access stays unchanged.")
        }
        .alert("Delete your CareLoop account?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Request deletion", role: .destructive) { Task { await requestDeletion() } }
        } message: {
            Text("This requests permanent deletion for \(user.email). Your access stops immediately. Save your data first. Other people’s independent records remain. Exported copies and older device files may need separate removal.")
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: .json,
                      defaultFilename: "CareLoop-Account") { result in
            file = nil
            if case .failure = result { message = "The file could not be saved." }
        }
    }

    @MainActor private func refresh() async {
        do {
            history = try await APIClient.shared.get("/privacy/agreements")
            loaded = true
            sharing = try await APIClient.shared.get("/privacy/sharing")
        } catch APIError.httpError(401, _) {
            message = "Sign in again to manage your account."
        } catch { message = error.localizedDescription }
    }

    @MainActor private func updateSharing(_ entry: Sharing) async {
        guard !busy, appState.currentUser?.id == user.id else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let _: SharingResult = try await APIClient.shared.postAny("/privacy/sharing", body: [
                "recipientId": entry.id, "paused": !entry.paused
            ])
            await refresh()
        } catch APIError.httpError(401, _) {
            message = "Sign in again to manage your account."
        } catch { message = error.localizedDescription }
    }

    @MainActor private func accept() async {
        guard !busy, appState.currentUser?.id == user.id else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let _: Acceptance = try await APIClient.shared.postAny("/privacy/agreements", body: [
                "acceptedTerms": true, "termsVersion": CareLoopLegalDocument.termsVersion
            ])
            await refresh()
        } catch APIError.httpError(401, _) {
            message = "Sign in again to manage your account."
        } catch { message = error.localizedDescription }
    }

    @MainActor private func exportProfile() async {
        guard !busy, appState.currentUser?.id == user.id else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let profile: Export = try await APIClient.shared.postAny("/privacy/export", body: [:])
            guard appState.currentUser?.id == user.id else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            file = ProfileFile(data: try encoder.encode(profile))
            exporting = true
        } catch APIError.httpError(401, _) {
            message = "Sign in again to manage your account."
        } catch { message = error.localizedDescription }
    }

    @MainActor private func requestDeletion() async {
        guard !busy, appState.currentUser?.id == user.id else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let result: Submission = try await APIClient.shared.postAny("/privacy/delete-account", body: [
                "confirmation": "DELETE", "accountId": user.id
            ])
            UserDefaults.standard.removeObject(forKey: "widgets.details." + user.id)
            var notice = "Your account is disabled. Save this receipt for follow-up.\n\n\(result.receipt)\n\nShared records, service providers and backups may still need review. Check older devices and any files you exported."
            do { try CallJournal().eraseAccount(user.id) }
            catch { notice += "\nSome local questions could not be removed." }
            guard appState.currentUser?.id == user.id else { return }
            appState.deletionNotice = notice
            appState.signOut()
        } catch APIError.httpError(401, _) {
            message = "Sign in again to manage your account."
        } catch { message = error.localizedDescription }
    }
}
