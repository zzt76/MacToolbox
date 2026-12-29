import AppKit
import IOKit.pwr_mgt
import Observation
import SwiftUI
import ToolKit

enum KeepAwakeLogic {
    /// Minutes; 0 means until it's turned off.
    static let durations = [15, 30, 60, 120, 240, 0]

    static func label(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Until turned off"
        case ..<60: return "\(minutes) minutes"
        case 60: return "1 hour"
        default: return "\(minutes / 60) hours"
        }
    }

    static func endDate(from start: Date, minutes: Int) -> Date? {
        minutes > 0 ? start.addingTimeInterval(TimeInterval(minutes * 60)) : nil
    }

    /// Keeping the display on also keeps the Mac awake.
    static func assertionType(displayOn: Bool) -> String {
        displayOn ? "PreventUserIdleDisplaySleep" : "PreventUserIdleSystemSleep"
    }
}

/// Stops the Mac sleeping for a while, like the `caffeinate` command.
@MainActor
@Observable
public final class KeepAwakeTool: SwitchableTool {
    public let id = "keep-awake"
    public let name = "Keep Awake"
    public let symbol = "cup.and.saucer"
    public let summary = "Stop the Mac from going to sleep for a while."
    public let color: Color = .orange

    /// Not saved: the Mac sleeps normally again after a restart.
    public var isOn = false { didSet { apply() } }
    var minutes: Int { didSet { defaults.set(minutes, "minutes"); if isOn { apply() } } }
    var displayOn: Bool { didSet { defaults.set(displayOn, "display"); if isOn { apply() } } }
    private(set) var endDate: Date?

    @ObservationIgnored private let defaults = ToolDefaults("keep-awake")
    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var timer: Timer?

    public init() {
        minutes = defaults.int("minutes", default: 60)
        displayOn = defaults.bool("display", default: true)
    }

    public func makeView() -> AnyView {
        AnyView(KeepAwakeView(tool: self))
    }

    private func apply() {
        release()
        guard isOn else { return }
        let type = KeepAwakeLogic.assertionType(displayOn: displayOn) as CFString
        let result = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "MacToolbox Keep Awake" as CFString, &assertion)
        guard result == kIOReturnSuccess else {
            isOn = false
            return
        }
        endDate = KeepAwakeLogic.endDate(from: Date(), minutes: minutes)
        if let endDate {
            timer = Timer.scheduledTimer(withTimeInterval: endDate.timeIntervalSinceNow, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.isOn = false }
            }
        }
    }

    private func release() {
        timer?.invalidate()
        timer = nil
        endDate = nil
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}

private struct KeepAwakeView: View {
    @Bindable var tool: KeepAwakeTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            Section {
                Picker("Keep awake for", selection: $tool.minutes) {
                    ForEach(KeepAwakeLogic.durations, id: \.self) { Text(KeepAwakeLogic.label($0)).tag($0) }
                }
                Toggle("Keep the display on", isOn: $tool.displayOn)
            } footer: {
                if let end = tool.endDate {
                    Footnote("Awake until \(end.formatted(date: .omitted, time: .shortened)).")
                } else if tool.isOn {
                    Footnote("Awake until you turn it off.")
                } else {
                    Footnote("Closing the lid still puts the Mac to sleep. You can also turn this on from the menu bar.")
                }
            }
        }
    }
}
