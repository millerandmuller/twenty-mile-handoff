import HandoffCore
import SwiftUI
import UIKit

/// Text colours that keep at least 4.5:1 contrast in light and dark mode (the same values as the web board in
/// light mode). The system red, green and orange are too light on white for body text.
extension Color {
    private static func adaptive(light: UInt32, dark: UIColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : UIColor(
                red: CGFloat((light >> 16) & 0xFF) / 255, green: CGFloat((light >> 8) & 0xFF) / 255,
                blue: CGFloat(light & 0xFF) / 255, alpha: 1)
        })
    }

    static let flagRed = adaptive(light: 0xB00020, dark: .systemRed)
    static let okGreen = adaptive(light: 0x1D6B3A, dark: .systemGreen)
    static let warnOrange = adaptive(light: 0x8A5A00, dark: .systemOrange)
    static let cloudBlue = adaptive(light: 0x0B4FA8, dark: .systemBlue)
    /// The marking of her words that reached the alert: light yellow under dark text, dark olive under light text.
    static let usedMark = adaptive(light: 0xFFF1A8, dark: UIColor(red: 0x5A / 255, green: 0x4B / 255, blue: 0, alpha: 1))
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let error = app.loadError {
                Text(error).padding()
            } else if let uid = app.session.uid, let composer = app.composer {
                ComposerView(composer: composer)
                    .onAppear { app.store.watch(unitUid: uid) }
            } else {
                SignInView()
                    .onAppear { app.store.stop() }
            }
        }
    }
}

/// "On device, Apple", "Cloud, Gemini" or "Typed by medic", from the source the SDK reported.
struct SourceBadge: View {
    let source: AlertWriter.Source

    var body: some View {
        Text(label)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .overlay(Capsule().stroke(color, lineWidth: 1.5))
            .foregroundStyle(color)
            .accessibilityLabel("Written by: \(label)")
    }

    private var label: String {
        ModelTrace.modelLabel(source: source.rawValue, platform: "ios")
    }

    private var color: Color {
        switch source {
        case .onDevice: .okGreen
        case .inCloud: .cloudBlue
        case .manual: .secondary
        }
    }
}
