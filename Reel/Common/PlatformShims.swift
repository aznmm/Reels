import SwiftUI

/// Siri Remote modifiers that don't exist on iPhone: the real thing on tvOS, nothing on iOS,
/// so the shared views compile for both. Phone screens live in Reel/Phone.
extension View {
    /// The lifting focus card on tvOS; a plain tap target on iPhone.
    @ViewBuilder func tvCardStyle() -> some View {
        #if os(tvOS)
        buttonStyle(.card)
        #else
        buttonStyle(.plain)
        #endif
    }

    @ViewBuilder func tvFocusSection() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        self
        #endif
    }

    @ViewBuilder func tvExitCommand(perform action: (() -> Void)?) -> some View {
        #if os(tvOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }

    @ViewBuilder func tvPlayPauseCommand(perform action: (() -> Void)?) -> some View {
        #if os(tvOS)
        onPlayPauseCommand(perform: action)
        #else
        self
        #endif
    }
}

#if os(tvOS)
extension View {
    func tvMoveCommand(perform action: ((MoveCommandDirection) -> Void)?) -> some View {
        onMoveCommand(perform: action)
    }

}
#endif

/// True on iPhone: shared screens (title page, person page) pick phone sizes from it.
#if os(iOS)
let isPhoneUI = true
#else
let isPhoneUI = false
#endif

extension View {
    /// iPhone: a dark navigation bar while `shown` (a title page scrolled past its top); nothing on tvOS.
    @ViewBuilder func phoneBarBackground(_ shown: Bool) -> some View {
        #if os(iOS)
        self.toolbarBackground(Color.black.opacity(0.92), for: .navigationBar)
            .toolbarBackgroundVisibility(shown ? .visible : .hidden, for: .navigationBar)
            .animation(.easeInOut(duration: 0.2), value: shown)
        #else
        self
        #endif
    }
}
