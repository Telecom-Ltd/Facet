// SPDX-License-Identifier: GPL-3.0-only
//
//  PlistStore.swift
//  Direct preference edits with per-key snapshots. Never replace the entire
//  domain with a backup: other settings may have changed in the meantime.

import Foundation
import Darwin

enum PlistActivation: Hashable {
    case immediate
    case relaunchApp(String)
    case respring
    case rebootDaemon
}

enum PlistDomain: String, CaseIterable {
    case springboard = "com.apple.springboard"
    case globalPreferences = ".GlobalPreferences"
    case uiKit = "com.apple.UIKit"
    case camera = "com.apple.camera"
    case coreAnimation = "com.apple.coreanimation"
    case pasteboard = "com.apple.Pasteboard"
    case accessibility = "com.apple.Accessibility"
    case safari = "com.apple.mobilesafari"
    case softwareUpdateServices = "com.apple.softwareupdateservicesd"
    case mobileSoftwareUpdate = "com.apple.MobileSoftwareUpdate"
    case sharingd = "com.apple.sharingd"
    case nanoRegistry = "com.apple.NanoRegistry"
    case coreMotion = "com.apple.coremotion"
    case chronod = "com.apple.chronod"

    var fileName: String { rawValue + ".plist" }

    var activation: PlistActivation {
        switch self {
        case .sharingd, .softwareUpdateServices, .mobileSoftwareUpdate, .accessibility:
            return .immediate
        case .camera:
            return .relaunchApp("Camera")
        case .safari:
            return .relaunchApp("Safari")
        case .springboard, .globalPreferences, .uiKit, .coreAnimation, .chronod:
            return .respring
        case .nanoRegistry, .pasteboard, .coreMotion:
            return .rebootDaemon
        }
    }

    var darwinNotifications: [String] {
        switch self {
        case .sharingd:
            return ["com.apple.Sharing.prefsChanged"]
        case .softwareUpdateServices, .mobileSoftwareUpdate:
            return ["SUPreferencesChangedNotification", "SUPreferencesChangedNotificationAutoUpdate"]
        case .accessibility:
            return [
                "com.apple.accessibility.cache.ax",
                "com.apple.accessibility.cache.ast",
                "com.apple.accessibility.cache.back.tap.enabled",
            ]
        default:
            return []
        }
    }
}

enum PlistStoreError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

final class PlistStore {
    static let shared = PlistStore()

    let accessMethod = "hotd0g · Library/Preferences"
    private let recordKey = "Facet.prefs.written.v1"
    /// Snapshots used to live in-place under SpringBoard. On iOS 27.2.1 the
    /// SpringBoard directory grant is refused outright, so backups now live
    /// in the app's own container; the in-place location is read once per
    /// domain per session purely to migrate snapshots written by older
    /// builds, and is never granted just to store a new backup.
    private let legacyInPlaceBackupDir = "/private/var/mobile/Library/SpringBoard/.facet-prefs"
    private let snapshotStateLock = NSLock()
    private var inPlaceSnapshotChecked: Set<String> = []
    private var inPlaceSnapshotFound: Set<String> = []

    private typealias CFPreferencesFlushFn = @convention(c) (CFString, CFString) -> Void

    private static let cfPrefsFlushFn: CFPreferencesFlushFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let sym = dlsym(rtldDefault, "_CFPreferencesFlushCachesForIdentifier") else {
            return nil
        }
        return unsafeBitCast(sym, to: CFPreferencesFlushFn.self)
    }()

    /// Forces `cfprefsd` (`handleFlushSourceForDomainMessage:`, XPC op 4 — unguarded
    /// for all sandboxed clients) to synchronously flush any pending dirty changes to
    /// disk, clear its in-memory `_plist` cache and cached fd, and bump the domain's
    /// shared-memory generation counter so running processes reload from disk.
    func flushPreferencesDaemon(for domain: PlistDomain) {
        guard let flush = Self.cfPrefsFlushFn else { return }
        if domain == .globalPreferences {
            flush(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser)
        } else {
            flush(domain.rawValue as CFString, kCFPreferencesCurrentUser)
        }
    }

    // MARK: - Keys Facet has written (for restore)

    private func recordedKeys(_ domain: PlistDomain) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        return map[domain.rawValue] ?? []
    }

    private func localSnapshotDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Facet/PreferenceBackups", isDirectory: true)
    }

    private func localSnapshotURL(_ domain: PlistDomain) -> URL {
        localSnapshotDirectory()
            .appendingPathComponent(domain.rawValue + ".snapshot.plist")
    }

    /// Pre-SpringBoard snapshot location (same container directory, older
    /// file name). Still read for compatibility; never written anymore.
    private func legacyLocalSnapshotURL(_ domain: PlistDomain) -> URL {
        localSnapshotDirectory().appendingPathComponent(domain.fileName)
    }

    private func legacyInPlaceSnapshotPath(_ domain: PlistDomain) -> String {
        legacyInPlaceBackupDir + "/" + domain.rawValue + ".snapshot.plist"
    }

    private func writeLocalSnapshot(_ data: Data, for domain: PlistDomain) throws {
        try FileManager.default.createDirectory(
            at: localSnapshotDirectory(), withIntermediateDirectories: true)
        try data.write(to: localSnapshotURL(domain), options: .atomic)
    }

    /// One-shot read of a snapshot an older build left under SpringBoard.
    /// The directory grant is refused on some builds (iOS 27.2.1), so this
    /// must not run on every load: each domain is probed at most once per
    /// session, and a found snapshot is copied into the app container so
    /// later reads never touch SpringBoard again.
    private func readLegacyInPlaceSnapshotOnce(_ domain: PlistDomain) -> Data? {
        snapshotStateLock.lock()
        let alreadyChecked = inPlaceSnapshotChecked.contains(domain.rawValue)
        if !alreadyChecked {
            inPlaceSnapshotChecked.insert(domain.rawValue)
        }
        snapshotStateLock.unlock()
        guard !alreadyChecked else { return nil }

        guard let data = (try? Hotd0g.readOptional(legacyInPlaceSnapshotPath(domain))) ?? nil else {
            return nil
        }
        snapshotStateLock.lock()
        inPlaceSnapshotFound.insert(domain.rawValue)
        snapshotStateLock.unlock()
        try? writeLocalSnapshot(data, for: domain)
        return data
    }

    private func parseSnapshot(_ data: Data, at url: URL) throws -> [String: [Any]] {
        guard let values = try StoredFile.dictionary(data, at: url) as? [String: [Any]],
              !values.isEmpty, values.values.allSatisfy({ $0.count <= 1 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return values
    }

    /// An empty array records an originally absent key. A single element preserves
    /// its exact plist value, including an explicit false or an empty collection.
    private func originals(_ domain: PlistDomain) throws -> [String: [Any]] {
        let local = localSnapshotURL(domain)
        if let data = try? Data(contentsOf: local) {
            return try parseSnapshot(data, at: local)
        }
        let legacyLocal = legacyLocalSnapshotURL(domain)
        if let data = try? Data(contentsOf: legacyLocal) {
            return try parseSnapshot(data, at: legacyLocal)
        }
        if let data = readLegacyInPlaceSnapshotOnce(domain) {
            return try parseSnapshot(
                data, at: URL(fileURLWithPath: legacyInPlaceSnapshotPath(domain)))
        }
        return [:]
    }

    private func snapshot(_ domain: PlistDomain, keys: [String], current: [String: Any]) throws {
        var saved = (try? originals(domain)) ?? [:]
        let legacy = Set(recordedKeys(domain))
        for key in legacy where saved[key] == nil {
            saved[key] = []
        }
        for key in keys where saved[key] == nil {
            saved[key] = current[key].map { [$0] } ?? []
        }
        guard !saved.isEmpty else {
            return
        }
        let bytes = try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
        try writeLocalSnapshot(bytes, for: domain)
    }

    func backupDate(_ domain: PlistDomain) -> Date? {
        for url in [localSnapshotURL(domain), legacyLocalSnapshotURL(domain)] {
            if let date = try? FileManager.default
                .attributesOfItem(atPath: url.path)[.modificationDate] as? Date {
                return date
            }
        }
        // Only stat the in-place snapshot if an earlier probe actually found
        // one; never grant SpringBoard just to render a date.
        snapshotStateLock.lock()
        let foundInPlace = inPlaceSnapshotFound.contains(domain.rawValue)
        snapshotStateLock.unlock()
        guard foundInPlace else { return nil }
        return Hotd0g.modificationDate(legacyInPlaceSnapshotPath(domain))
    }

    private func clearRecorded(_ domain: PlistDomain) {
        var map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        map.removeValue(forKey: domain.rawValue)
        UserDefaults.standard.set(map, forKey: recordKey)
    }

    // MARK: - Direct system plist I/O via hotd0g

    /// Reads the real system preference file under `/private/var/mobile/Library/Preferences/`.
    /// We must NOT use `CFPreferencesCopyAppValue` / `CFPreferencesSetAppValue` for
    /// `com.apple.springboard`, because iOS redirects sandboxed app-domain calls to
    /// the app's own container plist where SpringBoard never reads them.
    func value(forKey key: String, domain: PlistDomain) -> Any? {
        readDiskDictionary(domain)?[key]
    }

    /// Reads the entire preference dictionary once (avoids repeated hotd0g grants during load).
    func dictionary(for domain: PlistDomain) -> [String: Any] {
        readDiskDictionary(domain) ?? [:]
    }

    func allKeys(_ domain: PlistDomain) -> [String] {
        Array(dictionary(for: domain).keys).sorted()
    }

    private func preferencesPath(_ domain: PlistDomain) -> String {
        "/private/var/mobile/Library/Preferences/" + domain.fileName
    }

    /// Obtains access for a preference plist without requiring the Library
    /// root grant, which iOS 27.2.1 refuses even though narrower grants
    /// (FrontBoard, CallServices, …) succeed there. Tries the plist file
    /// itself first, then the Preferences directory, then the Library root
    /// (the historical route, still the one that works on builds where the
    /// narrower grants are refused). Any single success is enough: the
    /// consumed extension covers the file for the direct syscalls in
    /// `Hotd0g.readOptional`/`writeCreating`.
    private func grantPreferencesAccess(for domain: PlistDomain) throws {
        let candidates = [
            preferencesPath(domain),
            "/private/var/mobile/Library/Preferences",
            "/private/var/mobile/Library",
        ]
        var failures: [String] = []
        for candidate in candidates {
            do {
                try Hotd0g.grant(candidate)
                return
            } catch {
                failures.append("\(candidate): \(error.localizedDescription)")
            }
        }
        throw PlistStoreError.io(
            "could not obtain access via any of: " + failures.joined(separator: "; "))
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? grantPreferencesAccess(for: domain)) != nil else { return nil }
        flushPreferencesDaemon(for: domain)
        let path = preferencesPath(domain)
        guard let data = (try? Hotd0g.readOptional(path)) ?? nil,
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        if !recordedKeys(domain).isEmpty { return true }
        if FileManager.default.fileExists(atPath: localSnapshotURL(domain).path) { return true }
        if FileManager.default.fileExists(atPath: legacyLocalSnapshotURL(domain).path) { return true }
        snapshotStateLock.lock()
        defer { snapshotStateLock.unlock() }
        return inPlaceSnapshotFound.contains(domain.rawValue)
    }

    // MARK: - Write

    /// Applies `changes` directly to `/private/var/mobile/Library/Preferences/<domain>.plist`.
    /// `cfprefsd` watches preference vnodes via `respondToFileWrittenToBehindOurBack` and reloads
    /// modified plists automatically; for daemons that also listen to Darwin notifications we post
    /// them right after verification.
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        for (key, value) in changes {
            FacetLog.shared.append("[prefs] set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: true, log: log)
        return domain.activation == .respring
    }

    private func postDarwinNotifications(for domain: PlistDomain) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in domain.darwinNotifications {
            CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
        }
    }

    /// Writes the plist file directly after granting access to it (see
    /// `grantPreferencesAccess` for the file → Preferences → Library order).
    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureOriginals: Bool, log: (String) -> Void) throws {
        try grantPreferencesAccess(for: domain)
        let path = preferencesPath(domain)
        let url = URL(fileURLWithPath: path)
        // Flush cfprefsd before reading so any pending dirty keys in memory are
        // committed to disk first and cfprefsd drops its cached _plist / fd.
        flushPreferencesDaemon(for: domain)
        let existing = try Hotd0g.readOptional(path) ?? (try StoredFile.readIfPresent(url))
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if captureOriginals {
            try snapshot(domain, keys: Array(changes.keys), current: dict)
        }
        for (key, value) in changes {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0),
              data.starts(with: Data("bplist00".utf8)),
              (try? StoredFile.dictionary(data, at: url)) != nil else {
            throw PlistStoreError.io("could not encode valid binary plist for \(domain.fileName)")
        }
        do {
            try Hotd0g.writeVerified(path, data, creating: true)
        } catch {
            throw PlistStoreError.io("\(domain.fileName) write/verify failed: \(error.localizedDescription)")
        }
        // Flush cfprefsd again after the verified disk write to clear any race-read
        // cache and increment the domain's shmem generation counter.
        flushPreferencesDaemon(for: domain)
        if domain == .globalPreferences, let probeKey = changes.keys.first {
            _ = CFPreferencesCopyValue(
                probeKey as CFString,
                kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        }
        postDarwinNotifications(for: domain)
        FacetLog.shared.append("[prefs] wrote + verified + synced cfprefsd for \(changes.count) key(s) in \(domain.fileName)")
        log("wrote + verified + synced cfprefsd (\(changes.count) key(s)) in \(domain.fileName)")
    }

    // MARK: - Restore

    /// Legacy installations recorded key names only. Preserve their removal
    /// behavior and restore exact pre-edit values for newly tracked keys.
    @discardableResult
    func restore(_ domain: PlistDomain, log: (String) -> Void) throws -> Bool {
        let saved = try originals(domain)
        var changes: [String: Any?] = [:]
        for key in recordedKeys(domain) {
            changes.updateValue(nil, forKey: key)
        }
        for (key, values) in saved {
            changes.updateValue(values.first, forKey: key)
        }
        guard !changes.isEmpty else {
            return false
        }
        try writeFileFallback(domain, changes: changes, captureOriginals: false, log: log)
        if !saved.isEmpty {
            try? FileManager.default.removeItem(at: localSnapshotURL(domain))
            try? FileManager.default.removeItem(at: legacyLocalSnapshotURL(domain))
            // Clean up the migrated in-place copy only when one was actually
            // found this session; otherwise this would grant SpringBoard
            // for nothing on builds that refuse it.
            snapshotStateLock.lock()
            let foundInPlace = inPlaceSnapshotFound.contains(domain.rawValue)
            snapshotStateLock.unlock()
            if foundInPlace {
                try? Hotd0g.remove(legacyInPlaceSnapshotPath(domain))
            }
        }
        clearRecorded(domain)
        return domain.activation == .respring
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        var lines: [String] = ["access: \(accessMethod)"]
        for domain in PlistDomain.allCases {
            let saved = (try? originals(domain)) ?? [:]
            let recorded = Set(recordedKeys(domain)).union(saved.keys).sorted()
            lines.append("\(domain.rawValue): written=\(recorded.count)")
            var sample: [String] = []
            for key in recorded.prefix(6) {
                if let v = value(forKey: key, domain: domain) { sample.append("\(key)=\(v)") }
            }
            if !sample.isEmpty { lines.append("   " + sample.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }
}
