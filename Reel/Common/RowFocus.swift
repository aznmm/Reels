import SwiftUI
#if os(tvOS)
import UIKit
#endif

/// Which stacked row holds focus on a screen, so Down into the row below can land on its first card.
@Observable @MainActor final class RowFocusTracker {
    var activeRow = -1
}

extension View {
    /// Remote Down into this row lands on its first card, wherever focus was in the row above.
    /// Up and sideways keep the spot tvOS picks. `row` is the row's place on a screen with a
    /// RowFocusTracker (lets tvOS go straight to the first card); without it, focus is moved after landing.
    func startsAtFirstCard(_ first: AnyHashable?, focus: FocusState<AnyHashable?>.Binding, row: Int? = nil) -> some View {
        modifier(StartsAtFirstCard(first: first, focus: focus, row: row))
    }
}

private struct StartsAtFirstCard: ViewModifier {
    let first: AnyHashable?
    let focus: FocusState<AnyHashable?>.Binding
    let row: Int?
    @Environment(RowFocusTracker.self) private var tracker: RowFocusTracker?

    /// Focus sits in a row above this one, so the next move into this row is a Down.
    private var enteringFromAbove: Bool {
        guard let row, let tracker, first != nil else { return false }
        return tracker.activeRow < row
    }

    func body(content: Content) -> some View {
        #if os(tvOS)
        ScrollViewReader { proxy in
            content
                .defaultFocus(focus, first, priority: enteringFromAbove ? .userInitiated : .automatic)
                .onChange(of: focus.wrappedValue) { old, new in
                    guard let new else { return }
                    if let row { tracker?.activeRow = row }
                    guard old == nil, let first, new != first else { return }
                    // Backup for when tvOS picked a card itself: once UIKit has finished the move its
                    // heading is known; a Down gets moved to the first card.
                    Task { @MainActor in
                        guard FocusHeading.lastWasDown, focus.wrappedValue == new else { return }
                        proxy.scrollTo(first)
                        focus.wrappedValue = first
                    }
                }
        }
        .onAppear { FocusHeading.start() }
        #else
        content
        #endif
    }
}

#if os(tvOS)
/// The direction of the last focus move on the TV, from UIKit's focus engine.
@MainActor enum FocusHeading {
    private(set) static var lastWasDown = false
    private static var observer: NSObjectProtocol?

    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main) { note in
            let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
            let down = context?.focusHeading.contains(.down) ?? false
            MainActor.assumeIsolated { lastWasDown = down }
        }
    }
}
#endif
