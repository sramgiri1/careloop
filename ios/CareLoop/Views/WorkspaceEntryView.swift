import SwiftUI

/// Entry for the opt-in solo pilot.
struct WorkspaceEntryView: View {
    let onSolo: () -> Void
    let onCircles: () -> Void


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                CareLoopBrandView(style: .lockup, iconSize: 40)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("CareLoop")

                Text("How would you like to start?")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("workspace.chooseTitle")

                VStack(alignment: .leading, spacing: 12) {
                    Label("Start on your own", systemImage: "lock.fill")
                        .font(.headline)
                    Text("Keep notes and reminders on this device without signing in. Private records are excluded from backups. Losing this device will lose your records unless you export a copy.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(Color.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))

                    Button(action: onSolo) {
                        Text("Start privately").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("workspace.startPrivate")

                Button(action: onCircles) {
                    Text("Sign in or join a circle")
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
