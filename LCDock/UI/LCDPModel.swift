//
//  LCDPModel.swift
//  LiveContainerSwiftUI
//
//  Data and layout for the LCDock. The view layer is deliberately
//  independent from the multitask engine: the controller maps real LCOrbit
//  task dictionaries into these UI and persistence models.
//

import Foundation
import UIKit

/// Bridges the loosely typed dictionaries returned by the Orbit bridge.
enum LCDPTaskValue {
    static func stringKeyed<K: Hashable>(_ task: [K: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in task {
            let hashable = AnyHashable(key)
            if let name = hashable.base as? String { result[name] = value }
        }
        return result
    }

    static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSString { return value as String }
        return ""
    }

    static func bool(_ value: Any?) -> Bool {
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? Bool { return value }
        return false
    }
}

/// One running task mapped from the dictionary returned by
/// `LCDockOrbitRunningTasks`. The dictionary itself is kept by the controller
/// as the bridge handle; it is never persisted.
struct LCDPRunningTask: Equatable {
    let uuid: String
    let token: String
    let title: String
    let folder: String
    let path: String
    let identity: String
    let bundleId: String
    let active: Bool
    let native: Bool

    init?(task: [String: Any]) {
        let uuidValue = LCDPTaskValue.string(task["uuid"])
        guard !uuidValue.isEmpty else { return nil }
        uuid = uuidValue
        token = LCDPTaskValue.string(task["token"])
        title = LCDPTaskValue.string(task["title"])
        folder = LCDPTaskValue.string(task["folder"])
        path = LCDPTaskValue.string(task["path"])
        identity = LCDPTaskValue.string(task["identity"])
        bundleId = LCDPTaskValue.string(task["bundle"])
        active = LCDPTaskValue.bool(task["active"])
        native = LCDPTaskValue.bool(task["native"])
    }

    /// Token is unique per running task; uuid is the stable container key.
    var handleKey: String { token.isEmpty ? uuid : token }
}

struct LCDPRecentRecord: Codable, Equatable {
    var uuid: String
    var bundleId: String
    var name: String
    var lastUsed: Double
    var relativePath: String?
    var identity: String?
    var folder: String?
    var path: String?

    init(uuid: String, bundleId: String, name: String, lastUsed: Double,
         relativePath: String? = nil, identity: String? = nil,
         folder: String? = nil, path: String? = nil) {
        self.uuid = uuid
        self.bundleId = bundleId
        self.name = name
        self.lastUsed = lastUsed
        self.relativePath = relativePath
        self.identity = identity
        self.folder = folder
        self.path = path
    }
}

struct LCDPItem: Identifiable, Equatable {
    let id: String
    let uuid: String
    let bundleId: String
    let name: String
    let icon: UIImage?
    let isRunning: Bool
    let isLaunching: Bool
    let isStopping: Bool
    let isHome: Bool
    let identity: String?
    let folder: String?
    let path: String?
    let token: String?
    let isActive: Bool
    let isNative: Bool

    static func == (lhs: LCDPItem, rhs: LCDPItem) -> Bool {
        lhs.id == rhs.id && lhs.uuid == rhs.uuid && lhs.bundleId == rhs.bundleId
            && lhs.isRunning == rhs.isRunning
            && lhs.isLaunching == rhs.isLaunching
            && lhs.isStopping == rhs.isStopping
            && lhs.isActive == rhs.isActive
            && lhs.isNative == rhs.isNative
            && lhs.name == rhs.name
    }
}

/// Recent-app persistence. Seal keeps at most 24 recent multitask apps; the
/// same limit is enforced here on every write and on every load.
final class LCDPStore {
    static let shared = LCDPStore()
    static let maxRecent = 24

    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "com.livecontainer.lcdock.store")

    private init() {}

    func loadRecent() -> [LCDPRecentRecord] {
        queue.sync {
            guard let data = defaults.data(forKey: LCDPPreferences.Keys.recent),
                  let records = try? JSONDecoder().decode([LCDPRecentRecord].self, from: data)
            else { return [] }
            return Array(records.sorted { $0.lastUsed > $1.lastUsed }.prefix(Self.maxRecent))
        }
    }

    private func save(_ records: [LCDPRecentRecord]) {
        let trimmed = Array(records.sorted { $0.lastUsed > $1.lastUsed }.prefix(Self.maxRecent))
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: LCDPPreferences.Keys.recent)
        }
    }

    func record(uuid: String, bundleId: String, name: String,
                identity: String? = nil, folder: String? = nil, path: String? = nil,
                relativePath: String? = nil, at date: Date = Date()) {
        queue.sync {
            var records = self.loadRecentLocked()
            records.removeAll { $0.uuid == uuid }
            records.insert(LCDPRecentRecord(uuid: uuid, bundleId: bundleId, name: name,
                                              lastUsed: date.timeIntervalSince1970,
                                              relativePath: relativePath, identity: identity,
                                              folder: folder, path: path), at: 0)
            self.saveLocked(records)
        }
    }

    func remove(uuid: String) {
        queue.sync {
            var records = self.loadRecentLocked()
            records.removeAll { $0.uuid == uuid }
            self.saveLocked(records)
        }
    }

    func move(from source: String, before destination: String) {
        queue.sync {
            var records = self.loadRecentLocked()
            guard let from = records.firstIndex(where: { $0.uuid == source }),
                  let to = records.firstIndex(where: { $0.uuid == destination }),
                  from != to else { return }
            let item = records.remove(at: from)
            let adjusted = from < to ? to - 1 : to
            records.insert(item, at: max(0, min(records.count, adjusted)))
            self.saveLocked(records)
        }
    }

    func clear() {
        queue.sync { self.saveLocked([]) }
    }

    // MARK: - Hidden apps (only hidden from the Dock; the guest is untouched)

    func hiddenUUIDs() -> Set<String> {
        queue.sync {
            Set(defaults.stringArray(forKey: LCDPPreferences.Keys.hidden) ?? [])
        }
    }

    func setHidden(_ hidden: Bool, uuid: String) {
        queue.sync {
            var set = Set(defaults.stringArray(forKey: LCDPPreferences.Keys.hidden) ?? [])
            if hidden { set.insert(uuid) } else { set.remove(uuid) }
            defaults.set(Array(set), forKey: LCDPPreferences.Keys.hidden)
        }
    }

    func clearHidden() {
        queue.sync {
            defaults.removeObject(forKey: LCDPPreferences.Keys.hidden)
        }
    }

    private func loadRecentLocked() -> [LCDPRecentRecord] {
        guard let data = defaults.data(forKey: LCDPPreferences.Keys.recent),
              let records = try? JSONDecoder().decode([LCDPRecentRecord].self, from: data)
        else { return [] }
        return records.sorted { $0.lastUsed > $1.lastUsed }
    }

    private func saveLocked(_ records: [LCDPRecentRecord]) {
        let trimmed = Array(records.sorted { $0.lastUsed > $1.lastUsed }.prefix(Self.maxRecent))
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: LCDPPreferences.Keys.recent)
        }
    }
}

/// All Dock geometry is expressed in screen points. Keeping it in one value
/// type makes the settings preview, the real overlay and the tests agree on
/// exactly the same sizes.
struct LCDPMetrics {
    var bounds: CGRect
    var safeInsets: UIEdgeInsets
    var edge: LCDPEdge
    var fraction: CGFloat
    var itemCount: Int
    var expanded: Bool

    // Seal's Dock is a compact floating surface. These values are tuned from
    // the layout constants visible in the Swift metadata and the preview in
    // the reference video.
    static let iconSize: CGFloat = 52
    static let iconSizeCompact: CGFloat = 48
    static let iconSpacing: CGFloat = 12
    static let contentPadding: CGFloat = 12
    static let separatorThickness: CGFloat = 1
    static let separatorInset: CGFloat = 9
    static let dotSize: CGFloat = 5
    static let activeBarWidth: CGFloat = 14
    static let activeBarHeight: CGFloat = 4
    static let collapsedLength: CGFloat = 72
    static let collapsedThickness: CGFloat = 30
    static let sideRailWidth: CGFloat = 76
    static let bottomBarHeight: CGFloat = 76
    static let bottomMargin: CGFloat = 8
    static let sideMargin: CGFloat = 6
    static let cornerRadius: CGFloat = 34
    static let collapsedCornerRadius: CGFloat = 15

    /// How many items fit on one page before the Dock scrolls. The fourth
    /// through eighth items are reachable by a horizontal swipe; the pager is
    /// also why the Dock is wider than the screen on compact devices.
    var visibleCapacity: Int {
        if edge == .bottom {
            let available = max(1, bounds.width - safeInsets.left - safeInsets.right - 24)
            let perItem = Self.iconSize + Self.iconSpacing
            return max(1, Int((available - 2 * Self.contentPadding + Self.iconSpacing) / perItem))
        } else {
            let available = max(1, bounds.height - safeInsets.top - safeInsets.bottom - 24)
            let perItem = Self.iconSize + Self.iconSpacing
            return max(1, Int((available - 2 * Self.contentPadding + Self.iconSpacing) / perItem))
        }
    }

    /// Total content extent along the Dock's long axis.
    var contentLength: CGFloat {
        let n = max(1, itemCount)
        return CGFloat(n) * Self.iconSize + CGFloat(max(0, n - 1)) * Self.iconSpacing
            + 2 * Self.contentPadding
    }

    var expandedSize: CGSize {
        let capacity = visibleCapacity
        let n = min(max(1, itemCount), capacity)
        let icons = CGFloat(n) * Self.iconSize + CGFloat(max(0, n - 1)) * Self.iconSpacing
        if edge == .bottom {
            let width = min(bounds.width - safeInsets.left - safeInsets.right - 12,
                            icons + 2 * Self.contentPadding)
            return CGSize(width: max(width, 2 * Self.cornerRadius), height: Self.bottomBarHeight)
        } else {
            let height = min(bounds.height - safeInsets.top - safeInsets.bottom - 12,
                             icons + 2 * Self.contentPadding)
            return CGSize(width: Self.sideRailWidth, height: max(height, 2 * Self.cornerRadius))
        }
    }

    var collapsedSize: CGSize {
        if edge == .bottom {
            return CGSize(width: Self.collapsedLength, height: Self.collapsedThickness)
        } else {
            return CGSize(width: Self.collapsedThickness, height: Self.collapsedLength)
        }
    }

    var size: CGSize { expanded ? expandedSize : collapsedSize }

    /// Frame of the interactive Dock surface inside the full screen.
    var frame: CGRect {
        let s = size
        switch edge {
        case .bottom:
            let usableWidth = bounds.width - safeInsets.left - safeInsets.right - s.width
            let x = safeInsets.left + max(0, usableWidth) * fraction
            let y = bounds.height - safeInsets.bottom - Self.bottomMargin - s.height
            return CGRect(x: x.rounded(), y: y.rounded(), width: s.width, height: s.height)
        case .left, .right:
            let usableHeight = bounds.height - safeInsets.top - safeInsets.bottom - s.height
            let y = safeInsets.top + max(0, usableHeight) * fraction
            let x: CGFloat = edge == .left
                ? safeInsets.left + Self.sideMargin
                : bounds.width - safeInsets.right - Self.sideMargin - s.width
            return CGRect(x: x.rounded(), y: y.rounded(), width: s.width, height: s.height)
        }
    }

    /// Centre of the collapsed star. The Dock view uses this to draw the
    /// expanding lens from the exact point the user touched.
    var starCenter: CGPoint {
        let f = frame
        return CGPoint(x: f.midX, y: f.midY)
    }
}

extension UIEdgeInsets {
    var lcDockInset: LCDPMetrics {
        LCDPMetrics(bounds: .zero, safeInsets: self, edge: .bottom,
                      fraction: 0.5, itemCount: 0, expanded: false)
    }
}
