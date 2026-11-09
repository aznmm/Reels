import SwiftUI
import ReelCore

/// Builds every service once; injected with .environment.
@Observable @MainActor
final class AppEnvironment {
    let log = AppLog.shared
}
