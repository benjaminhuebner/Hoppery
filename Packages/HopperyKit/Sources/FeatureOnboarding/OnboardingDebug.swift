//
//  OnboardingDebug.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

#if DEBUG
import Foundation

/// Debug launch arguments (with `-onboardingStep 2…4`) that change only what the permission pages show:
/// - `-onboardingHelper approval|password|silent`: the helper awaits approval, the password, or doesn't answer.
/// - `-onboardingAppData refused`: Full Disk Access was refused.
/// - `-onboardingGranted YES`: every permission granted, without auto-advance.
/// - `-onboardingScreenHeight 560`: points between the menu bar and the Dock.
/// - `-onboardingGlassAlwaysOn YES`: the glass keeps moving while its window is covered.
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
