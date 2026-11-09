import SwiftUI

enum ErrorAction: Hashable { case retry, openSettings, chooseSource, back }

struct ErrorView: View {
    let message: String
    let actions: [ErrorAction]
    var onAction: (ErrorAction) -> Void = { _ in }
    @FocusState private var focused: ErrorAction?

    var body: some View {
        VStack(spacing: 40) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 80)).foregroundStyle(.secondary)
            Text(message).font(.title3).multilineTextAlignment(.center).frame(maxWidth: 1200)
            HStack(spacing: 30) {
                ForEach(actions, id: \.self) { a in
                    Button(title(a)) { onAction(a) }.focused($focused, equals: a)
                }
            }
        }
        .padding(80)
        .defaultFocus($focused, actions.first)
        .onAppear { focused = actions.first }
    }

    func title(_ a: ErrorAction) -> String {
        switch a { case .retry: "Retry"; case .openSettings: "Open Settings"; case .chooseSource: "Choose Source"; case .back: "Back" }
    }
}
