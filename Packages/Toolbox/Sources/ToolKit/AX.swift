import ApplicationServices
import CoreGraphics

/// Small helpers for reading other apps' windows through the Accessibility API.
/// All of them return nil or empty without the Accessibility permission.
public enum AX {
    public static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    public static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    public static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        value(element, attribute) as? Bool
    }

    public static func url(_ element: AXUIElement, _ attribute: String) -> URL? {
        guard let value = value(element, attribute), CFGetTypeID(value) == CFURLGetTypeID() else { return nil }
        return (value as! CFURL) as URL
    }

    public static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        elements(in: value(element, attribute))
    }

    /// Several attributes in one request, which is much faster than one at a
    /// time. Attributes the element doesn't have are left out.
    public static func values(_ element: AXUIElement, _ attributes: [String]) -> [String: CFTypeRef] {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &values) == .success,
              let array = values as? [AnyObject], array.count == attributes.count
        else { return [:] }
        var result: [String: CFTypeRef] = [:]
        for (name, value) in zip(attributes, array) {
            // A missing attribute comes back as an error value.
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { continue }
            result[name] = value
        }
        return result
    }

    /// The elements in an attribute value, such as `kAXChildrenAttribute`'s.
    public static func elements(in value: CFTypeRef?) -> [AXUIElement] {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        return (value as? [AnyObject] ?? []).compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? (item as! AXUIElement) : nil
        }
    }

    /// Position and size, in screen points with the origin at the top left
    /// of the main display (not AppKit's bottom left).
    public static func frame(_ element: AXUIElement) -> CGRect? {
        frame(position: value(element, kAXPositionAttribute), size: value(element, kAXSizeAttribute))
    }

    /// A frame from position and size values read with `values(_:_:)`.
    public static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    /// The longest any request to another app waits for an answer, for this
    /// whole process. These requests run on the main thread, so an app that
    /// isn't responding would otherwise freeze MacToolbox, menu bar icon and
    /// all, for 6 seconds per request.
    public static func limitWaiting(seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    public static func set(_ element: AXUIElement, _ attribute: String, _ value: Bool) {
        AXUIElementSetAttributeValue(element, attribute as CFString, value as CFBoolean)
    }

    /// The window server's number for a window, to match it with
    /// CGWindowList and ScreenCaptureKit.
    public static func windowID(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success ? id : nil
    }

    /// Converts a frame from the Accessibility API's top-left origin to
    /// AppKit's bottom-left origin. `mainScreenHeight` is the height of the
    /// screen with the menu bar.
    public static func appKitFrame(_ frame: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: mainScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

// Not in the public headers, but stable for many years and used by most
// window tools. Apple offers no other way to match the two kinds of window.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
