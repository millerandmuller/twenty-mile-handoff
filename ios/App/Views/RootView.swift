import HandoffCore
import SwiftUI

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
        case .onDevice: .green
        case .inCloud: .blue
        case .manual: .secondary
        }
    }
}
