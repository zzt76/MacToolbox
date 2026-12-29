import AppKit
import Observation
import SwiftUI
import ToolKit

/// Reverses and smooths a mouse wheel, and leaves the trackpad alone. macOS
/// has a single Natural Scrolling setting for both, and moves a wheel in jumps.
@MainActor
@Observable
public final class ScrollReverseTool: SwitchableTool {
    public let id = "scroll-reverse"
    public let name = "Mouse Scrolling"
    public let symbol = "computermouse"
    public let summary = "Reverse and smooth the mouse wheel without changing the trackpad."
    public let color: Color = .indigo

    public var isOn: Bool { didSet { save() } }
    var vertical: Bool { didSet { save() } }
    var horizontal: Bool { didSet { save() } }
    var smooth: Bool { didSet { save() } }
    /// How far one notch scrolls when smooth, in lines. macOS scrolls 1.
    var distance: Double { didSet { save() } }
    /// Seconds a smooth scroll takes to come to rest.
    var glide: Double { didSet { save() } }
    /// Scroll further when the wheel spins fast, as macOS does.
    var accelerate: Bool { didSet { save() } }
    /// On, with permission, but macOS still refused.
    private(set) var failed = false

    @ObservationIgnored private let defaults = ToolDefaults("scroll-reverse")
    @ObservationIgnored private let tap = ScrollTap()
    @ObservationIgnored private var observer: NSObjectProtocol?

    public init() {
        isOn = defaults.bool("on", default: false)
        vertical = defaults.bool("vertical", default: true)
        horizontal = defaults.bool("horizontal", default: true)
        smooth = defaults.bool("smooth", default: true)
        distance = defaults.double("distance", default: 3)
        glide = defaults.double("glide", default: 0.12)
        accelerate = defaults.bool("accelerate", default: false)
    }

    public func start() {
        observer = NotificationCenter.default.addObserver(forName: Permissions.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    public func makeView() -> AnyView {
        AnyView(ScrollReverseView(tool: self))
    }

    private func save() {
        defaults.set(isOn, "on")
        defaults.set(vertical, "vertical")
        defaults.set(horizontal, "horizontal")
        defaults.set(smooth, "smooth")
        defaults.set(distance, "distance")
        defaults.set(glide, "glide")
        defaults.set(accelerate, "accelerate")
        update()
    }

    private func update() {
        tap.settings = ScrollSettings(vertical: vertical, horizontal: horizontal, smooth: smooth, distance: distance, glide: glide, accelerate: accelerate)
        if isOn && Permissions.shared.has(.accessibility) {
            failed = !tap.start()
        } else {
            tap.stop()
            failed = false
        }
    }

    nonisolated static func lines(_ value: Double) -> String {
        let number = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        return value == 1 ? "1 line" : "\(number) lines"
    }

    /// macOS's own setting, shared by mouse and trackpad. On by default.
    var naturalScrolling: Bool {
        CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication) as? Bool ?? true
    }
}

private struct ScrollReverseView: View {
    @Bindable var tool: ScrollReverseTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            Section {
                Toggle("Reverse up and down", isOn: $tool.vertical)
                Toggle("Reverse left and right", isOn: $tool.horizontal)
            } footer: {
                Footnote(tool.naturalScrolling
                     ? "Natural scrolling is on in System Settings, so the trackpad keeps it and the mouse scrolls the other way."
                     : "Natural scrolling is off in System Settings, so the mouse will scroll naturally and the trackpad won’t.")
            }

            Section {
                Toggle("Smooth scrolling", isOn: $tool.smooth)
                Group {
                    LabeledContent("Distance per notch") {
                        HStack {
                            Slider(value: Binding(get: { tool.distance },
                                                  set: { tool.distance = ($0 * 2).rounded() / 2 }),
                                   in: 1...6)
                                .labelsHidden()
                                .frame(maxWidth: 200)
                            Text(ScrollReverseTool.lines(tool.distance))
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                    }
                    Toggle("Go further when spinning fast", isOn: $tool.accelerate)
                    LabeledContent("Glide") {
                        HStack {
                            Slider(value: Binding(get: { tool.glide },
                                                  set: { tool.glide = ($0 * 50).rounded() / 50 }),
                                   in: 0.04...0.4)
                                .labelsHidden()
                                .frame(maxWidth: 200)
                            Text("\(tool.glide, specifier: "%.2f") s")
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                    }
                }
                .disabled(!tool.smooth)
            } footer: {
                Footnote("Distance per notch is how far one click of the wheel scrolls. macOS scrolls 1 line, Windows 3. Going further when spinning fast is what macOS does; without it every click moves the same distance, as on Windows. Glide is how long the page takes to come to rest: shorter feels quicker, longer feels smoother.")
            }

            Section {
                PermissionRow(.accessibility, reason: "Needed to change scroll events.")
                if tool.failed {
                    Warning("macOS didn’t allow it. Turn MacToolbox off and on again in Accessibility settings.")
                }
            } header: {
                Text("Permissions")
            } footer: {
                Footnote("A Magic Mouse counts as a trackpad, since it scrolls with a touch surface.")
            }
        }
    }
}
