import Dependencies
import ChiakiModels
import ChiakiDiagnostics
import PlatformUI
import Foundation
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif
#if os(macOS)
    import IOKit.pwr_mgt
#endif

/// Keeps the display from sleeping while a stream is playing, and counts controller input as the person being
/// there, which neither macOS nor iOS does on its own, so menus driven by a controller do not dim and sleep.
enum DisplayAwakeAssertion {
    #if os(macOS)
        /// Takes an IOKit power assertion that prevents idle display sleep, logging a warning if it cannot be
        /// created.
        /// - Returns: A closure that releases the assertion; it does nothing when the assertion failed.
        @MainActor static func hold() -> @MainActor @Sendable () -> Void {
            var assertion = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "chiaki-ng is streaming" as CFString,
                &assertion
            )
            guard result == kIOReturnSuccess else {
                report(
                    "The display could not be kept awake during the stream (IOKit \(result))",
                    level: .warning
                )
                return {
                }
            }
            let held = assertion
            return {
                IOPMAssertionRelease(held)
            }
        }

        @MainActor private static var activity = ControllerActivity()
        @MainActor private static var activityAssertion = IOPMAssertionID(0)

        /// Tells macOS that the person is active, as a key press or mouse movement would, at most once every
        /// ``ControllerActivity/interval`` seconds.
        ///
        /// - Parameter now: The input's time.
        @MainActor static func controllerActivity(at now: TimeInterval) {
            guard activity.declares(at: now) else {
                return
            }
            var assertion = activityAssertion
            let result = IOPMAssertionDeclareUserActivity(
                "chiaki-ng controller input" as CFString,
                kIOPMUserActiveLocal,
                &assertion
            )
            if result == kIOReturnSuccess {
                activityAssertion = assertion
            }
        }

        private static func report(_ message: String, level: LogLevel) {
            @Dependency(\.logger) var logger
            logger.enqueue(.diagnostic(.playback, level, message))
        }
    #else
        @MainActor private static var holders = 0
        @MainActor private static var activity = ControllerActivity()
        @MainActor private static var controllerAwake = false
        @MainActor private static var controllerRest: Task<Void, Never>?

        /// Disables the idle timer, counting overlapping holders so the timer is re-enabled only when the
        /// last one releases.
        /// - Returns: A closure that releases this holder.
        @MainActor static func hold() -> @MainActor @Sendable () -> Void {
            holders += 1
            updateIdleTimer()
            return {
                holders -= 1
                updateIdleTimer()
            }
        }

        /// Keeps the screen awake for ``ControllerActivity/grace`` seconds after controller input, since iOS
        /// counts only touches; once the input stops, the screen locks after the device's own Auto-Lock time
        /// on top.
        ///
        /// - Parameter now: The input's time.
        @MainActor static func controllerActivity(at now: TimeInterval) {
            guard activity.declares(at: now) else {
                return
            }
            controllerAwake = true
            updateIdleTimer()
            controllerRest?.cancel()
            controllerRest = Task { @MainActor in
                try? await Task.sleep(for: .seconds(ControllerActivity.grace))
                guard !Task.isCancelled else {
                    return
                }
                controllerAwake = false
                updateIdleTimer()
            }
        }

        @MainActor private static func updateIdleTimer() {
            UIApplication.shared.isIdleTimerDisabled = holders > 0 || controllerAwake
        }
    #endif
}

/// How often controller input is passed on as the person being active.
struct ControllerActivity: Equatable {
    /// The least time between two declarations: controllers send input many times a second, and the system
    /// needs to hear of it only now and then.
    static let interval: TimeInterval = 5
    /// How long iOS keeps the screen awake after the last controller input before its own Auto-Lock starts.
    static let grace: TimeInterval = 30

    private var last: TimeInterval?

    /// Returns whether input at this time is passed on, noting it if so.
    ///
    /// - Parameter now: The input's time.
    /// - Returns: `true` for the first input and for input ``interval`` seconds or more after the last one
    ///     passed on.
    mutating func declares(at now: TimeInterval) -> Bool {
        if let last, now - last < Self.interval, now >= last {
            return false
        }
        last = now
        return true
    }
}
