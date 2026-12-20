// SPDX-License-Identifier: GPL-3.0-only
//
//  SpringBoard.swift
//  Catalog of SpringBoard / global-domain preference switches and the model
//  that reads, toggles and applies them.
//
//  Key names and target domains are taken from leminlimez/Nugget's tweak_loader
//  (GPL-3.0). Nugget delivers them through the Managed Preferences domain via a
//  backup restore; Facet writes the matching user-domain preference file through
//  hotd0g instead. These are private keys: a project using one does not mean it
//  is honored on every iOS version or device.
//

import Foundation
import SwiftUI

/// One boolean preference switch. "On" means the key is present and true; "off"
/// means the key is removed.
struct SBTweak: Identifiable {
    let key: String
    let domain: PlistDomain
    let group: String
    let titleKey: String
    let detailKey: String
    /// Bound with BSDefaultDomainOptionInternalOnly (0x4) in iOS 27 SpringBoardFoundation;
    /// ignored on customer builds unless internal UI is enabled.
    var internalOnly: Bool = false
    /// Optional non-boolean value to write when toggled on (nil writes `true`).
    var onValue: Any? = nil
    /// Companion boolean keys in the same domain toggled alongside `key`.
    var companionKeys: [String] = []
    /// Additional domains that receive the same `key` / `onValue` alongside `domain`.
    var companionDomains: [PlistDomain] = []
    /// Minimum iOS major version required to show this tweak.
    var minOSMajor: Int? = nil
    /// Hide on newer iPhone hardware majors that already ship this feature natively
    /// (e.g. `16` shows on iPhone16,* and older, hides on iPhone17,* / 16 series and newer).
    var maxIPhoneMajor: Int? = nil

    var id: String { key }
}

private enum DeviceFilter {
    static let osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    /// Parses `iPhone18,2` -> `18`; returns `nil` on non-iPhone devices.
    static let iPhoneMajor: Int? = {
        var sys = utsname()
        uname(&sys)
        let id = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        guard id.hasPrefix("iPhone") else { return nil }
        let rest = id.dropFirst("iPhone".count)
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }()

    static func matches(_ tweak: SBTweak) -> Bool {
        if let minOS = tweak.minOSMajor, osMajor < minOS { return false }
        if let maxHW = tweak.maxIPhoneMajor, let hw = iPhoneMajor, hw > maxHW { return false }
        return true
    }
}

enum SBCatalog {
    static let groups: [String] = [
        "Status Bar", "Notifications", "Home Screen",
        "Dynamic Island", "Lock Screen", "Power", "Date & Time",
        "Display", "Safari", "Clipboard", "Accessibility",
        "Camera", "Camera Features",
        "Developer",
    ]

    static let tweaks: [SBTweak] = [
        // Dynamic Island
        SBTweak(key: "SBAlwaysShowSystemApertureInSnapshots", domain: .springboard, group: "Dynamic Island",
                titleKey: "Show Dynamic Island in screenshots",
                detailKey: "On a device with a Dynamic Island, screenshots keep showing it even with no Live Activity.",
                internalOnly: true),
        SBTweak(key: "SBSuppressDynamicIslandCompletely", domain: .springboard, group: "Dynamic Island",
                titleKey: "Hide the Dynamic Island UI",
                detailKey: "Suppresses the software Dynamic Island while using the device. The physical cutout stays.",
                internalOnly: true),
        // Lock Screen
        SBTweak(key: "SBShowAuthenticationEngineeringUI", domain: .springboard, group: "Lock Screen",
                titleKey: "Show authentication debug lines",
                detailKey: "Draws the red/green engineering indicators during Lock Screen authentication.",
                internalOnly: true),
        SBTweak(key: "SBNeverBreadcrumb", domain: .springboard, group: "Lock Screen",
                titleKey: "Hide the back-to-app breadcrumb",
                detailKey: "Removes the top-left “back to …” chip after following a link into another app."),
        SBTweak(key: "SBShowSupervisionTextOnLockScreen", domain: .springboard, group: "Lock Screen",
                titleKey: "Show supervision text on Lock Screen",
                detailKey: "Shows the device-supervision line on the Lock Screen."),
        SBTweak(key: "SBDontLockAfterCrash", domain: .springboard, group: "Lock Screen",
                titleKey: "Don’t lock after a crash",
                detailKey: "Keeps the device unlocked after a SpringBoard crash instead of returning to the Lock Screen."),
        // Power
        SBTweak(key: "SBHideACPower", domain: .springboard, group: "Power",
                titleKey: "Hide the charging banner",
                detailKey: "Hides the on-screen charging notice. Charging itself is unchanged."),
        SBTweak(key: "SBDontDimOrLockOnAC", domain: .springboard, group: "Power",
                titleKey: "Stay awake while charging",
                detailKey: "Keeps the screen from auto-dimming and locking while connected to power."),
        SBTweak(key: "SBHideLowPowerAlerts", domain: .springboard, group: "Power",
                titleKey: "Hide low power alerts",
                detailKey: "Hides the low-battery prompts. It does not turn on Low Power Mode."),
        // Date & Time
        SBTweak(key: "AppleICUTimeFormatStrings", domain: .globalPreferences, group: "Date & Time",
                titleKey: "Show seconds in system time (HH:mm:ss)",
                detailKey: "Sets AppleICUTimeFormatStrings so system time displays seconds. Refresh SpringBoard after applying.",
                onValue: ["1": "HH:mm:ss", "2": "HH:mm:ss"]),
        // Status Bar
        SBTweak(key: "SBStatusBarSingleTapOpensControlCenter", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Single-tap status bar opens Control Center",
                detailKey: "Opens Control Center with a single tap on the status bar instead of swiping down.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBShowRSSI", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show numeric signal RSSI (dBm)",
                detailKey: "Displays numeric cellular RSSI signal strength in the status bar.",
                companionDomains: [.springboard]),
        SBTweak(key: "UIStatusBarShowBuildVersion", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show build number in the status bar",
                detailKey: "Replaces the status-bar clock area with the system build number."),
        SBTweak(key: "SBDisableClockIconSecondsHand", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Freeze the Clock icon second hand",
                detailKey: "Stops the live second hand on the Clock app icon."),
        // Notifications & Alerts
        SBTweak(key: "SBSuppressNoSimAlert", domain: .globalPreferences, group: "Notifications",
                titleKey: "Suppress “No SIM Card Installed” alert",
                detailKey: "Permanently hides the “No SIM Card Installed” popup on SIM-free devices.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBAllowNotificationsDuringScreenSharing", domain: .globalPreferences, group: "Notifications",
                titleKey: "Allow notifications while screen sharing",
                detailKey: "Continues showing notification banners during screen recording or AirPlay mirroring.",
                companionDomains: [.springboard]),
        // Home Screen & Animations
        SBTweak(key: "SBForceAllAppsToSupportLimitedResizing", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Force all apps to support window resizing",
                detailKey: "Allows every app to be resized in windowed / foldable multitasking, even apps that do not opt in.",
                companionDomains: [.springboard],
                minOSMajor: 26),
        SBTweak(key: "SBDisableIconFlyInAnimation", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Skip unlock icon fly-in animation",
                detailKey: "Skips the Home Screen icon fly-in transition when unlocking or closing apps.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBDisableSnapshots", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable App Switcher snapshots",
                detailKey: "Stops SpringBoard from capturing app preview snapshots when leaving an app.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBDisableParallax", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable wallpaper & icon parallax",
                detailKey: "Turns off the tilt parallax motion effect on Home Screen icons and wallpaper.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBSuppressAppShortcutTruncation", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Don’t truncate Quick Action titles",
                detailKey: "Shows full multi-word action titles when long-pressing Home Screen app icons.",
                companionDomains: [.springboard]),
        SBTweak(key: "EnableWakeGestureHaptic", domain: .coreMotion, group: "Home Screen",
                titleKey: "Haptic tap on Raise to Wake",
                detailKey: "Plays a subtle haptic tap whenever Raise to Wake turns on the screen."),
        // Display (verified non-internal QuartzCore preference)
        SBTweak(key: "CAEnableExternalHighRefreshRateAndVRR", domain: .coreAnimation, group: "Display",
                titleKey: "External display high refresh rate & VRR",
                detailKey: "Unlocks high refresh rate and Variable Refresh Rate (VRR) on external USB-C displays."),
        // Safari (verified non-internal MobileSafari / SafariShared preferences)
        SBTweak(key: "DebugUnlimitedTabsEnabled", domain: .safari, group: "Safari",
                titleKey: "Unlimited Safari tabs",
                detailKey: "Removes Safari’s 500-tab limit."),
        SBTweak(key: "WBSAutoDarkModeEnabled", domain: .safari, group: "Safari",
                titleKey: "Safari automatic dark mode for web pages",
                detailKey: "Enables Safari’s built-in automatic dark appearance for light websites (iOS 27+).",
                minOSMajor: 27),
        // Clipboard (verified non-internal pasted preferences)
        SBTweak(key: "UseContinuity", domain: .pasteboard, group: "Clipboard",
                titleKey: "Disable Universal Clipboard only",
                detailKey: "Stops cross-device clipboard sync while keeping Handoff enabled.",
                onValue: false),
        SBTweak(key: "AnnounceAllPastes", domain: .pasteboard, group: "Clipboard",
                titleKey: "Announce all silent pastes",
                detailKey: "Forces the top paste banner even for silently allowed background reads."),
        SBTweak(key: "PlaySoundOnPaste", domain: .pasteboard, group: "Clipboard",
                titleKey: "Play sound on paste",
                detailKey: "Plays a system alert sound whenever an app reads or pastes from the clipboard."),
        // Accessibility & Haptics (verified non-internal AccessibilityUtilities preferences)
        SBTweak(key: "AXSBackTapConfirmationBannerEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "Hide Back Tap confirmation banner",
                detailKey: "Suppresses the top notification banner when triggering Back Tap.",
                onValue: false),
        SBTweak(key: "AXSHapticMusicEnhancedPercussion", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced percussion",
                detailKey: "Boosts drum and percussion tactile feedback in Music Haptics."),
        SBTweak(key: "AXSHapticMusicEnhancedVocals", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced vocals",
                detailKey: "Boosts vocal tactile feedback in Music Haptics."),
        SBTweak(key: "AXSAssistiveTouchBubbleModeEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "AssistiveTouch bubble mode",
                detailKey: "Enables the floating bubble interaction style for AssistiveTouch."),
        // Camera (verified retail-off preferences in com.apple.camera.plist)
        SBTweak(key: "CAMUserPreferenceEnableHistogram", domain: .camera, group: "Camera",
                titleKey: "Live histogram",
                detailKey: "Shows a real-time luminance/color histogram in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentEnableHistogram"]),
        SBTweak(key: "CAMUserPreferenceEnableZoomPIP", domain: .camera, group: "Camera",
                titleKey: "Telephoto zoom PIP",
                detailKey: "Shows a corner framing preview window when zoomed in."),
        SBTweak(key: "CAMUserPreferenceEnableCaptureIndicators", domain: .camera, group: "Camera",
                titleKey: "Viewfinder pro indicators",
                detailKey: "Enables top-bar capture indicators in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentCaptureIndicatorsSupported"]),
        SBTweak(key: "CAMUserPreferenceAlwaysShowExposureDurationIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show shutter speed",
                detailKey: "Keeps the live exposure duration visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowWhiteBalanceIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show white balance",
                detailKey: "Keeps the live white balance visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowLensApertureIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show lens aperture",
                detailKey: "Keeps the live physical aperture readout visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowLensPositionIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show focus distance",
                detailKey: "Keeps the live manual focus position indicator visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowFrontPIPIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show Dual Capture PIP indicator",
                detailKey: "Keeps the front camera PIP status indicator visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceDisableBurstFromTimer", domain: .camera, group: "Camera",
                titleKey: "Single shot on timer (no 10-burst)",
                detailKey: "Takes a single photo instead of a 10-photo burst when using the self-timer."),
        SBTweak(key: "CAMUserPreferencePreserveAllSettings", domain: .camera, group: "Camera",
                titleKey: "Preserve all Camera settings",
                detailKey: "Remembers all Camera modes, controls, and parameters across launches."),
        SBTweak(key: "CAMUserPreferenceStarburstMitigation", domain: .camera, group: "Camera",
                titleKey: "Night starburst mitigation",
                detailKey: "Reduces bright point-light starburst glare in night photos."),
        SBTweak(key: "CAMUserPreferenceProvenanceCaptureEnabled", domain: .camera, group: "Camera",
                titleKey: "C2PA provenance capture",
                detailKey: "Embeds tamper-evident C2PA authenticity metadata into captured photos."),
        SBTweak(key: "CAMUserPreferenceSolCamShowOrientationOverlay", domain: .camera, group: "Camera",
                titleKey: "Orientation guide overlay",
                detailKey: "Shows the Camera orientation overlay guide."),
        SBTweak(key: "CAMFeatureDevelopmentDisableAudio", domain: .camera, group: "Camera",
                titleKey: "Mute video recording audio",
                detailKey: "Disables audio capture when recording video in Camera."),
        SBTweak(key: "CAMFeatureDevelopmentUsePhoneAltLayout", domain: .camera, group: "Camera",
                titleKey: "Alternate Camera UI layout",
                detailKey: "Uses the alternate iPhone layout in Camera."),
        SBTweak(key: "CAMFeatureDevelopmentFrontRearSimultaneousVideo", domain: .camera, group: "Camera",
                titleKey: "Dual front & rear video",
                detailKey: "Enables simultaneous front and rear video recording in Camera.",
                companionKeys: [
                    "CAMUserPreferenceEnableFrontRearSimultaneousVideo",
                    "CAMUserPreferencePreserveFrontRearSimultaneousVideoEnabled",
                ]),

        // Camera Features (auto-hidden on devices/OS versions that already ship or lack them)
        SBTweak(key: "CAMFeatureDevelopmentAllowSuperWideTeleNightMode", domain: .camera, group: "Camera Features",
                titleKey: "Ultra Wide & Telephoto Night mode",
                detailKey: "Enables Night mode on Ultra Wide and Telephoto lenses on older models.",
                maxIPhoneMajor: 12),
        SBTweak(key: "CAMFeatureDevelopmentAllowCinematicAudio", domain: .camera, group: "Camera Features",
                titleKey: "Cinematic audio mixing",
                detailKey: "Enables Cinematic audio capture capability on older models.",
                maxIPhoneMajor: 16),
        SBTweak(key: "CAMFeatureDevelopmentAllowTrueVideo", domain: .camera, group: "Camera Features",
                titleKey: "TrueVideo",
                detailKey: "Enables TrueVideo capture capability on older models.",
                maxIPhoneMajor: 16),
        SBTweak(key: "CAMFeatureDevelopmentAllowSmartFraming", domain: .camera, group: "Camera Features",
                titleKey: "Smart Framing",
                detailKey: "Enables Center Stage / Smart Framing capability on older models.",
                minOSMajor: 26,
                maxIPhoneMajor: 17),
        SBTweak(key: "CAMFeatureDevelopmentAllowAutoSmartFraming", domain: .camera, group: "Camera Features",
                titleKey: "Auto Smart Framing",
                detailKey: "Enables automatic Smart Framing adjustment on older models.",
                minOSMajor: 26,
                maxIPhoneMajor: 17),
        SBTweak(key: "CAMFeatureDevelopmentPersonalPhotographerSupported", domain: .camera, group: "Camera Features",
                titleKey: "Personal Photographer mode",
                detailKey: "Enables the iOS 27 Personal Photographer guided capture mode.",
                onValue: 1,
                companionKeys: [
                    "CAMFeatureDevelopmentPersonalPhotographerInVideoModeSupported",
                    "CAMFeatureDevelopmentAlwaysShowPersonalPhotographerCaptureButton",
                ],
                minOSMajor: 27),
        // Developer
        SBTweak(key: "showInternalWidgets", domain: .chronod, group: "Developer",
                titleKey: "Show hidden internal system widgets",
                detailKey: "Unlocks internal system diagnostic widgets in the Home Screen widget gallery."),
        SBTweak(key: "MetalForceHudEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Metal performance HUD",
                detailKey: "Forces the Metal performance overlay on apps that render with Metal."),
        SBTweak(key: "AccessoryDeveloperEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Accessory developer mode",
                detailKey: "Enables the accessory developer options."),
    ]

    /// On iOS 27+, `/private/var/mobile/Library/Preferences/com.apple.springboard.plist`
    /// is unwritable from a sandboxed app (though writable under TrollStore).
    /// This gates only tweaks whose *primary* domain is `.springboard`; companion
    /// writes use the probed `companionSpringboardWritable` below instead.
    static var springboardDomainWritable: Bool {
        if Hotd0g.isUnsandboxed { return true }
        return !ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    private static let companionProbeLock = NSLock()
    private static var companionProbeCache: (writable: Bool, date: Date)?

    /// Whether companion writes to the `com.apple.springboard` domain should be
    /// attempted. The iOS-version gate above is too blunt for companions: on
    /// iOS 27.2.1 the Library root grant can succeed (per-file grants are refused,
    /// the root fallback is not), which makes the companion plist reachable even
    /// though primary springboard-domain tweaks stay hidden. Probe the actual
    /// grant instead of the OS version. Success is cached for the session;
    /// failure is cached briefly so a later token activation can still unlock it
    /// without an app restart, and neither path re-grants (or re-logs) per call.
    /// The write itself is still best-effort in `apply` — a successful grant
    /// does not guarantee the plist write lands.
    static var companionSpringboardWritable: Bool {
        if springboardDomainWritable { return true }
        companionProbeLock.lock()
        if let cache = companionProbeCache,
           cache.writable || Date().timeIntervalSince(cache.date) < 300 {
            companionProbeLock.unlock()
            return cache.writable
        }
        companionProbeLock.unlock()
        let writable: Bool
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
            writable = true
        } catch {
            writable = false
        }
        companionProbeLock.lock()
        companionProbeCache = (writable, Date())
        companionProbeLock.unlock()
        return writable
    }

    static var availableTweaks: [SBTweak] {
        let base = springboardDomainWritable ? tweaks : tweaks.filter { $0.domain != .springboard }
        return base.filter { DeviceFilter.matches($0) }
    }

    static var availableGroups: [String] {
        let active = Set(availableTweaks.map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func availableTweaks(for domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks.filter { domains.contains($0.domain) }
    }

    static func availableGroups(for domains: Set<PlistDomain>) -> [String] {
        let active = Set(availableTweaks(for: domains).map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func tweaks(in group: String, domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks(for: domains).filter { $0.group == group }
    }

    static func tweaks(in group: String) -> [SBTweak] {
        availableTweaks.filter { $0.group == group }
    }

    static func tweaks(for domain: PlistDomain) -> [SBTweak] {
        availableTweaks.filter { $0.domain == domain }
    }
}

@MainActor
final class SpringBoardModel: ObservableObject {
    /// Desired on/off state per key, seeded from disk.
    @Published var state: [String: Bool] = [:]
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var loaded = false
    @Published var diagnostics = ""
    /// Set when an apply succeeded, so the view can offer a NeoSpring respring.
    @Published var suggestRespring = false

    private var baseline: [String: Bool] = [:]
    /// Keys whose primary domain and companion domain disagree on disk (e.g. the
    /// key was written to `.GlobalPreferences` by a build that skipped the
    /// `com.apple.springboard` companion on iOS 27). The toggle shows the primary
    /// domain's state, but the key counts as dirty so Apply stays available to
    /// backfill (or clean up) the companion without toggling off and on first.
    private var incompleteCompanionKeys: Set<String> = []

    var accessMethod: String { PlistStore.shared.accessMethod }
    var hasBackup: Bool { PlistDomain.allCases.contains { PlistStore.shared.hasBackup($0) } }

    func hasBackup(for domains: Set<PlistDomain>) -> Bool {
        domains.contains { PlistStore.shared.hasBackup($0) }
    }

    func backupDate(for domains: Set<PlistDomain>) -> Date? {
        domains.compactMap { PlistStore.shared.backupDate($0) }.max()
    }

    var dirty: Bool { state != baseline || !incompleteCompanionKeys.isEmpty }

    func isDirty(for domains: Set<PlistDomain>) -> Bool {
        SBCatalog.availableTweaks(for: domains).contains {
            state[$0.key] != baseline[$0.key] || incompleteCompanionKeys.contains($0.key)
        }
    }

    func load() async {
        guard !loaded else { return }
        let store = PlistStore.shared
        let allTweaks = SBCatalog.availableTweaks
        let loadedState: ([String: Bool], Set<String>) = await Task.detached {
            // Probe inside the detached task: granting can block on XPC.
            let companionWritable = SBCatalog.companionSpringboardWritable
            func companionIncluded(_ domain: PlistDomain) -> Bool {
                domain != .springboard || companionWritable
            }
            let activeDomains = Array(Set(allTweaks.flatMap {
                [$0.domain] + $0.companionDomains.filter(companionIncluded)
            }))
            var dicts: [PlistDomain: [String: Any]] = [:]
            for domain in activeDomains {
                dicts[domain] = store.dictionary(for: domain)
            }
            func matches(_ tweak: SBTweak, in dict: [String: Any]) -> Bool {
                if let expectedBool = tweak.onValue as? Bool {
                    return (dict[tweak.key] as? Bool) == expectedBool
                } else if tweak.onValue is Int {
                    return ((dict[tweak.key] as? Int) ?? 0) != 0
                } else if tweak.onValue != nil {
                    return dict[tweak.key] != nil
                } else {
                    return (dict[tweak.key] as? Bool) ?? false
                }
            }
            var result: [String: Bool] = [:]
            var incomplete: Set<String> = []
            for tweak in allTweaks {
                // The toggle reflects the primary domain. A companion that
                // disagrees (key present in one, absent in the other) does not
                // flip the toggle — it marks the key incomplete so Apply can
                // backfill the companion. This is the migration case for keys
                // written before companion writes were probed on iOS 27.
                let primaryOn = matches(tweak, in: dicts[tweak.domain] ?? [:])
                result[tweak.key] = primaryOn
                let companions = tweak.companionDomains.filter(companionIncluded)
                if companions.contains(where: { matches(tweak, in: dicts[$0] ?? [:]) != primaryOn }) {
                    incomplete.insert(tweak.key)
                }
            }
            return (result, incomplete)
        }.value
        state = loadedState.0
        baseline = loadedState.0
        incompleteCompanionKeys = loadedState.1
        loaded = true
        FacetLog.shared.append("[springboard] loaded \(loadedState.0.count) toggles from system plists")
        if !loadedState.1.isEmpty {
            FacetLog.shared.append("[springboard] companion domain incomplete for: \(loadedState.1.sorted().joined(separator: ", "))")
        }
    }

    func apply(domains: Set<PlistDomain> = Set(PlistDomain.allCases)) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Applying changes…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let desired = state
        let base = baseline
        let incomplete = incompleteCompanionKeys
        let store = PlistStore.shared
        let sbWritable = SBCatalog.springboardDomainWritable
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) && (sbWritable || $0 != .springboard) }

        // The Bool reports whether the best-effort companion write landed (or
        // was not needed), so incomplete keys are only cleared when it did.
        let result: Result<(Set<PlistDomain>, Bool), Error> = await Task.detached(priority: .userInitiated) {
            do {
                var writtenDomains: Set<PlistDomain> = []
                var perDomainChanges: [PlistDomain: [String: Any?]] = [:]
                // Companion writes to `com.apple.springboard` on iOS 27+ go
                // through this separate best-effort bucket: the domain was
                // historically assumed unwritable, so a failure there must not
                // fail the whole apply or mask the primary-domain result.
                var companionChanges: [String: Any?] = [:]
                let tweaksToWrite = SBCatalog.availableTweaks(for: domains).filter {
                    desired[$0.key] != base[$0.key] || incomplete.contains($0.key)
                }
                let needsCompanionProbe = !sbWritable && domains.contains(.springboard)
                    && tweaksToWrite.contains { $0.companionDomains.contains(.springboard) }
                let companionWritable = needsCompanionProbe && SBCatalog.companionSpringboardWritable
                for tweak in tweaksToWrite {
                    let writeDomains = ([tweak.domain] + tweak.companionDomains).filter {
                        domains.contains($0) && (sbWritable || $0 != .springboard || companionWritable)
                    }
                    for domain in writeDomains {
                        var changes = (domain == .springboard && !sbWritable)
                            ? companionChanges
                            : (perDomainChanges[domain] ?? [:])
                        if desired[tweak.key] == true {
                            changes.updateValue(tweak.onValue ?? true, forKey: tweak.key)
                            for extra in tweak.companionKeys {
                                changes.updateValue(true, forKey: extra)
                            }
                        } else {
                            changes.updateValue(Optional<Any>.none, forKey: tweak.key)
                            for extra in tweak.companionKeys {
                                changes.updateValue(Optional<Any>.none, forKey: extra)
                            }
                        }
                        if domain == .springboard && !sbWritable {
                            companionChanges = changes
                        } else {
                            perDomainChanges[domain] = changes
                        }
                    }
                }
                for domain in targetDomains {
                    if let changes = perDomainChanges[domain], !changes.isEmpty {
                        _ = try store.write(domain, changes: changes, log: { collector.add($0) })
                        writtenDomains.insert(domain)
                    }
                }
                // Not OK when a companion write was needed but the probe (or the
                // caller's domain scope) kept it from being attempted: those keys
                // stay incomplete so Apply remains available for a retry.
                var companionOK = sbWritable || companionWritable
                    || !tweaksToWrite.contains { $0.companionDomains.contains(.springboard) }
                if !companionChanges.isEmpty {
                    do {
                        _ = try store.write(.springboard, changes: companionChanges, log: { collector.add($0) })
                        writtenDomains.insert(.springboard)
                        collector.add("[companion] com.apple.springboard companion keys written")
                    } catch {
                        companionOK = false
                        let line = "[companion] com.apple.springboard write failed (best-effort, primary domains unaffected): \(error.localizedDescription)"
                        collector.add(line)
                        FacetLog.shared.append("[springboard] \(line)")
                    }
                }
                if writtenDomains.contains(.globalPreferences) || writtenDomains.contains(.springboard) {
                    store.flushPreferencesDaemon(for: .springboard)
                }
                return .success((writtenDomains, companionOK))
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value

        busy = false
        log = collector.snapshot
        switch result {
        case .success((let writtenDomains, let companionOK)):
            for tweak in SBCatalog.availableTweaks(for: domains) {
                baseline[tweak.key] = desired[tweak.key]
                if companionOK {
                    incompleteCompanionKeys.remove(tweak.key)
                } else if tweak.companionDomains.contains(.springboard),
                          desired[tweak.key] != base[tweak.key] || incomplete.contains(tweak.key) {
                    // Companion write did not land; keep the key dirty so the
                    // user can retry Apply instead of toggling off and on.
                    incompleteCompanionKeys.insert(tweak.key)
                }
            }
            let summary = Self.activationSummary(for: writtenDomains, restoring: false)
            suggestRespring = summary.wantsRespring
            alertMessage = summary.message
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func restoreOriginal(domains: Set<PlistDomain> = Set(PlistDomain.allCases)) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let store = PlistStore.shared
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) && store.hasBackup($0) }
        // Per-domain best-effort: one unwritable domain (e.g.
        // com.apple.springboard on iOS 27.2.1, where the plist open is
        // refused with EPERM) must not abort the restore of every other
        // domain or report the whole operation as failed. PlistStore only
        // clears a domain's snapshot/recorded keys after its write
        // verifies, so a failed domain keeps its backup for a retry.
        let outcome: (restored: Set<PlistDomain>, failures: [(PlistDomain, String)]) =
            await Task.detached(priority: .userInitiated) {
                var restoredDomains: Set<PlistDomain> = []
                var failures: [(PlistDomain, String)] = []
                for domain in targetDomains {
                    do {
                        _ = try store.restore(domain, log: { collector.add($0) })
                        restoredDomains.insert(domain)
                    } catch {
                        failures.append((domain, error.localizedDescription))
                        let line = "[restore] \(domain.fileName) restore failed: \(error.localizedDescription)"
                        collector.add(line)
                        FacetLog.shared.append("[springboard] \(line)")
                    }
                }
                return (restoredDomains, failures)
            }.value
        busy = false
        log = collector.snapshot
        if outcome.failures.isEmpty {
            loaded = false
            await load()
            let summary = Self.activationSummary(for: outcome.restored, restoring: true)
            suggestRespring = summary.wantsRespring
            alertMessage = summary.message
        } else if outcome.restored.isEmpty {
            suggestRespring = false
            alertMessage = L("Failed: ")
                + outcome.failures.map { "\($0.0.fileName): \($0.1)" }.joined(separator: "\n")
        } else {
            loaded = false
            await load()
            let summary = Self.activationSummary(for: outcome.restored, restoring: true)
            suggestRespring = summary.wantsRespring
            let failedNames = outcome.failures.map { $0.0.fileName }.joined(separator: ", ")
            alertMessage = summary.message + "\n"
                + L("Some domains could not be restored (their backups are kept): ")
                + failedNames
        }
    }

    private static func activationSummary(for domains: Set<PlistDomain>, restoring: Bool) -> (wantsRespring: Bool, message: String) {
        let acts = Set(domains.map(\.activation))
        if acts.contains(.respring) {
            return (
                true,
                restoring
                    ? L("Original preferences restored. Refresh SpringBoard to apply.")
                    : L("Changes written. Refresh SpringBoard to apply them.")
            )
        }
        if acts == [.relaunchApp("Camera")] {
            return (
                false,
                restoring
                    ? L("Original Camera preferences restored. Force-quit and reopen Camera to apply.")
                    : L("Camera settings saved. Force-quit and reopen Camera to apply.")
            )
        }
        if acts == [.relaunchApp("Safari")] {
            return (
                false,
                restoring
                    ? L("Original Safari preferences restored. Force-quit and reopen Safari to apply.")
                    : L("Safari settings saved. Force-quit and reopen Safari to apply.")
            )
        }
        if acts.contains(.rebootDaemon) {
            return (
                false,
                restoring
                    ? L("Original preferences restored. Restart your device if the background service does not reload immediately.")
                    : L("Changes saved. Restart your device if the background service does not pick them up immediately.")
            )
        }
        return (
            false,
            restoring
                ? L("Original preferences restored and active immediately.")
                : L("Changes saved and active immediately.")
        )
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Running diagnostics…")
        let text = await Task.detached { PlistStore.shared.diagnostics() }.value
        diagnostics = text
        busy = false
    }
}
