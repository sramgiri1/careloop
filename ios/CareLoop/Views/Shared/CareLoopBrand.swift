import SwiftUI
import UIKit

enum CareTheme {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    // Filled controls with white labels keep the same contrast in both appearances.
    static let fill = Color(red: 0, green: 0.39, blue: 0.36)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.42, green: 0.89, blue: 0.80, alpha: 1)
            : UIColor(red: 0, green: 0.39, blue: 0.36, alpha: 1)
    })
    static let warning = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.58, blue: 0.55, alpha: 1)
            : UIColor(red: 0.69, green: 0.14, blue: 0.13, alpha: 1)
    })
}

enum CareLoopBrandSurface {
    case light
    case dark
}

enum CareLoopBrandStyle {
    case icon
    case wordmark
    case lockup
}

struct CareLoopBrandView: View {
    let style: CareLoopBrandStyle
    var surface: CareLoopBrandSurface = .light
    var iconSize: CGFloat = 28
    var wordmarkHeight: CGFloat = 22
    var spacing: CGFloat = 10

    var body: some View {
        switch style {
        case .icon:
            icon
        case .wordmark:
            wordmark
        case .lockup:
            HStack(spacing: spacing) {
                icon
                wordmark
            }
        }
    }

    private var icon: some View {
        Image("CareLoopIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: iconSize, height: iconSize)
    }

    private var wordmark: some View {
        Image(surface == .dark ? "CareLoopWordmarkDark" : "CareLoopWordmarkLight")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: wordmarkHeight)
            .fixedSize()
    }
}

private struct CareLoopBrandToolbarModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .principal) {
                CareLoopBrandView(style: .wordmark, surface: scheme == .dark ? .dark : .light, wordmarkHeight: 20)
            }
        }
    }
}

extension View {
    func careLoopBrandBanner() -> some View {
        modifier(CareLoopBrandToolbarModifier())
    }
}
