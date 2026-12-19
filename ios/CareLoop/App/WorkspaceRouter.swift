// Keep launch routing independent of session restoration and network clients.
enum WorkspaceRoute: Equatable {
    case choose
    case solo
    case circles

    static func initial(
        enabled: Bool,
        hasSession: Bool,
        prefersSolo: Bool,
        isFixture: Bool
    ) -> Self {
        guard enabled, !isFixture else { return .circles }
        if prefersSolo { return .solo }
        return hasSession ? .circles : .choose
    }
}
