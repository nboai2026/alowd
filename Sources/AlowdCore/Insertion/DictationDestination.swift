import Foundation
#if os(macOS)
import AppKit
import ApplicationServices
#endif

public struct DictationDestination: @unchecked Sendable {
    public let processIdentifier: Int32
    public let appBundleIdentifier: String?
    #if os(macOS)
    fileprivate var field: AXUIElement?
    #endif

    public init(processIdentifier: Int32, appBundleIdentifier: String?) {
        self.processIdentifier = processIdentifier
        self.appBundleIdentifier = appBundleIdentifier
    }
}

@MainActor
public protocol DictationDestinationChecking: AnyObject {
    func capture() -> DictationDestination?
    func isCurrent(_ destination: DictationDestination) -> Bool
}

/// Retains the original field identity, never its text. Unreadable fields can
/// still be guarded at the process level; no app is activated automatically.
@MainActor
public final class FocusedDictationDestination: DictationDestinationChecking {
    public init() {}

    public func capture() -> DictationDestination? {
        #if os(macOS)
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        var result = DictationDestination(processIdentifier: app.processIdentifier, appBundleIdentifier: app.bundleIdentifier)
        result.field = Self.focusedField()
        return result
        #else
        return nil
        #endif
    }

    public func isCurrent(_ destination: DictationDestination) -> Bool {
        #if os(macOS)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier else { return false }
        if let expected = destination.field {
            guard let current = Self.focusedField() else { return false }
            return CFEqual(expected, current)
        }
        return true
        #else
        return false
        #endif
    }

    #if os(macOS)
    private static func focusedField() -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    #endif
}
