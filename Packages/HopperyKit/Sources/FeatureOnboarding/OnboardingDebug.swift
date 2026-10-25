//
//  OnboardingDebug.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

#if DEBUG
import Foundation

/// Launch arguments that show the permission pages in states a Debug build can't reach by itself (it registers no
/// helper and asks macOS nothing), together with `-onboardingStep 2…4`. Only what the pages show changes; nothing is
/// registered, allowed or stored.
///
/// - `-onboardingHelper approval|password|silent`: the password page as if the helper waited for the switch in System
///   Settings, was allowed and waits for the password, or was allowed and doesn't answer.
/// - `-onboardingAppData refused`: the app data page after a "Don't Allow" (Full Disk Access).
/// - `-onboardingGranted YES`: every permission page as granted (no auto-advance: nothing changes while it shows).
/// - `-onboardingScreenHeight 560`: the sheet and the window as on a screen with that many points between the menu
///   bar and the Dock.
/// - `-onboardingGlassAlwaysOn YES`: the glass keeps moving while its window is covered, where it would otherwise stop
///   at its first frame.
enum OnboardingDebug {
    static var helper: String? { UserDefaults.standard.string(forKey: "onboardingHelper") }
    static var appDataRefused: Bool { UserDefaults.standard.string(forKey: "onboardingAppData") == "refused" }
    static var granted: Bool { UserDefaults.standard.bool(forKey: "onboardingGranted") }
    static var glassAlwaysOn: Bool { UserDefaults.standard.bool(forKey: "onboardingGlassAlwaysOn") }
    static var screenHeight: CGFloat? {
        let height = UserDefaults.standard.double(forKey: "onboardingScreenHeight")
        return height > 0 ? height : nil
    }
}
#endif
