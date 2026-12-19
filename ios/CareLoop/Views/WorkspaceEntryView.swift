import SwiftUI

/// Debug preview of private entry. No personal information is captured here.
struct WorkspaceEntryView: View {
    let route: WorkspaceRoute
    let onSolo: () -> Void
    let onCircles: () -> Void

    private var isPrivate: Bool { route == .solo }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                CareLoopBrandView(style: .lockup, iconSize: 40)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("CareLoop")

                Text(isPrivate ? "Private workspace" : "How would you like to start?")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(isPrivate ? "workspace.privateTitle" : "workspace.chooseTitle")

                VStack(alignment: .leading, spacing: 12) {
                    Label(isPrivate ? "Private preview" : "Start on your own", systemImage: "lock.fill")
                        .font(.headline)
                    Text(isPrivate
                         ? "You can open this space offline. This preview remembers your choice on this device. Notes and reminders are not available yet."
                         : "Explore a private space on this device without signing in or inviting anyone.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(Color.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))

                if !isPrivate {
                    Button(action: onSolo) {
                        Text("Start privately").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("workspace.startPrivate")
                }

                Button(action: onCircles) {
                    Text(isPrivate ? "Switch to care circles" : "Sign in or join a circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("workspace.openCircles")
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}
