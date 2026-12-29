import CoreGraphics
import Foundation

/// Window pictures straight from the window server, without ScreenCaptureKit.
///
/// Not in public headers. Other window switchers use it. It needs the
/// Screen Recording permission and, on macOS 27, turns on the screen
/// recording indicator like ScreenCaptureKit does; it's kept because it's
/// fast and works for covered and minimized windows. Apple can change or
/// remove it in any update, so callers fall back to ScreenCaptureKit when
/// it returns nothing.
enum PrivateCapture {
    /// Options for CGSHWCaptureWindowList.
    private static let ignoreGlobalClipShape: UInt32 = 1 << 11
    /// One pixel per point; enough for a small picture, and a quarter of
    /// the memory of a Retina picture.
    private static let nominalResolution: UInt32 = 1 << 9
    private static let bestResolution: UInt32 = 1 << 8

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CaptureList = @convention(c) (Int32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        // RTLD_DEFAULT: CoreGraphics brings these in from SkyLight.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    static var isAvailable: Bool {
        symbol("CGSMainConnectionID") != nil && symbol("CGSHWCaptureWindowList") != nil
    }

    /// A picture of one window, at full Retina resolution if `sharp`.
    /// Works for windows that are covered, minimized or on another desktop.
    static func image(of id: CGWindowID, sharp: Bool = true) -> CGImage? {
        guard let connection = symbol("CGSMainConnectionID"), let capture = symbol("CGSHWCaptureWindowList")
        else { return nil }
        let cid = unsafeBitCast(connection, to: MainConnection.self)()
        var window = id
        let options = ignoreGlobalClipShape | (sharp ? bestResolution : nominalResolution)
        guard let list = unsafeBitCast(capture, to: CaptureList.self)(cid, &window, 1, options)?.takeRetainedValue(),
              let image = (list as? [CGImage])?.first
        else { return nil }
        return image.width > 1 && image.height > 1 ? image : nil
    }

    /// Shrinks a picture to fit a size in pixels, so it takes little memory.
    static func scaled(_ image: CGImage, toFit size: CGSize) -> CGImage? {
        let factor = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height), 1)
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))
        guard factor < 1 else { return image }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Whether a picture is all one color, as pictures taken without
    /// permission are.
    static func isBlank(_ image: CGImage) -> Bool {
        let side = 16
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data
        else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        let first = (bytes[0], bytes[1], bytes[2])
        for pixel in 1..<(side * side) {
            let offset = pixel * 4
            if abs(Int(bytes[offset]) - Int(first.0)) > 8 || abs(Int(bytes[offset + 1]) - Int(first.1)) > 8
                || abs(Int(bytes[offset + 2]) - Int(first.2)) > 8 { return false }
        }
        return true
    }
}
