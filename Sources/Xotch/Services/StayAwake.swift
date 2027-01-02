import Foundation
import IOKit.pwr_mgt
import Observation
import SwiftUI

/// Keeps the Mac and its screen on until it's switched off or Xotch quits.
/// Closing the lid still puts a MacBook to sleep.
@MainActor
@Observable
final class StayAwake {
    static let shared = StayAwake()

    private(set) var isOn = false
    @ObservationIgnored private var assertion = IOPMAssertionID(0)

    func toggle() {
        if isOn {
            IOPMAssertionRelease(assertion)
            isOn = false
        } else {
            isOn = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                               IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                               "Stay awake is on in Xotch" as CFString, &assertion) == kIOReturnSuccess
        }
        ActivityCenter.shared.showHUD(LiveActivity(moduleID: "awake", symbol: isOn ? "cup.and.saucer.fill" : "moon.zzz.fill",
                                                   content: .text(isOn ? "Awake" : "Can sleep"), tint: isOn ? Theme.accent : Theme.secondaryInk))
        Haptics.tick()
    }

    #if DEBUG
    func withSample(_ body: () -> Void) {
        let before = isOn
        isOn = true
        body()
        isOn = before
    }
    #endif
}
