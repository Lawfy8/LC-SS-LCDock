import Foundation
import UIKit
import SwiftUI
import Combine

@available(iOS 16.0, *)
final class LCDPController: NSObject, ObservableObject {
    static let shared = LCDPController()

    @Published private(set) var items: [LCDPItem] = []
    @Published var expanded: Bool = false {
        didSet {
            guard oldValue != expanded else { return }
            updateHostFrame(animated: true)
            updateDismissWindow()
        }
    }
    @Published var currentUUID: String?
    @Published var launchingUUID: String?
    @Published var stoppingUUID: String?
    @Published var isDockHidden: Bool = false

    private let settings = LCDPPreferences.shared
    private let store = LCDPStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var dockWindow: UIWindow?
    private var dismissWindow: UIWindow?
    private var entryWindow: UIWindow?
    private var host: UIHostingController<AnyView>?
    private var entryHost: UIHostingController<AnyView>?
    private var settingsHost: UIHostingController<AnyView>?
    private var lastEntryFrame: CGRect = .zero
    private var lastEntryVisible: Bool?
    private var timer: Timer?
    private var started = false
    private var settingsPresented = false

    /// The real LCOrbit bridge passes loosely typed NSDictionary handles.
    private typealias OrbitTask = [AnyHashable: Any]

    private struct RunningEntry {
        let snapshot: LCDPRunningTask
        let handle: OrbitTask
    }

    private var runningEntriesByUUID: [String: RunningEntry] = [:]
    private var runningEntriesByToken: [String: RunningEntry] = [:]
    private var lastRunningTokens: Set<String> = []
    private var iconCache: [String: UIImage] = [:]
    private var launchStartedAt: Date?
    private let launchTimeout: TimeInterval = 30

    private override init() { super.init() }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        if Thread.isMainThread {
            ensureOrbitEnabled()
        } else {
            DispatchQueue.main.async { [weak self] in self?.ensureOrbitEnabled() }
        }
        LCDockOrbitLog("[LCDock] plugin started through Orbit bridge")
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        NotificationCenter.default.publisher(for: .LCDockOrbitConfigChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncFromRuntime() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .LCDockOrbitLaunchFailed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.launchingUUID = nil
                self.launchStartedAt = nil
                LCDockOrbitLog("[LCDock] Orbit reported a launch failure")
                self.syncFromRuntime()
            }
            .store(in: &cancellables)
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncFromRuntime()
                self?.updateHostFrame(animated: true)
                self?.updateVisibility()
            }
            .store(in: &cancellables)
        syncFromRuntime()
    }

    func stop() {
        started = false
        timer?.invalidate()
        timer = nil
        cancellables.removeAll()
        dockWindow?.isHidden = true
        dismissWindow?.isHidden = true
        entryWindow?.isHidden = true
        dockWindow = nil; dismissWindow = nil; entryWindow = nil
        host = nil; entryHost = nil
        settingsHost = nil
        settingsPresented = false
        lastEntryVisible = nil
        launchingUUID = nil
        stoppingUUID = nil
        launchStartedAt = nil
    }

    private func ensureOrbitEnabled() {
        guard LCDockOrbitHost() else { return }
        var error: NSError?
        if !LCDockOrbitEnsureEnabled(&error) {
            LCDockOrbitLog("[LCDock] Orbit enable failed: \(error?.localizedDescription ?? "unknown error")")
        }
    }

    private func tick() {
        syncFromRuntime()
        refreshSettingsEntry()
    }

    // MARK: - Orbit task model

    private func orbitHandle<K: Hashable>(from task: [K: Any]) -> OrbitTask {
        var handle: OrbitTask = [:]
        for (key, value) in task {
            handle[AnyHashable(key)] = value
        }
        return handle
    }

    private func displayName(for snapshot: LCDPRunningTask, handle: OrbitTask) -> String {
        if let name = LCDockOrbitDisplayName(handle), !name.isEmpty { return name }
        if !snapshot.title.isEmpty { return snapshot.title }
        if !snapshot.path.isEmpty { return (snapshot.path as NSString).lastPathComponent }
        return "App"
    }

    private func metadataDiffers(_ record: LCDPRecentRecord, snapshot: LCDPRunningTask,
                                 name: String, bundleId: String) -> Bool {
        if record.name != name { return true }
        if !bundleId.isEmpty && record.bundleId != bundleId { return true }
        if !snapshot.identity.isEmpty && record.identity != snapshot.identity { return true }
        if !snapshot.folder.isEmpty && record.folder != snapshot.folder { return true }
        if !snapshot.path.isEmpty && record.path != snapshot.path { return true }
        if !snapshot.folder.isEmpty && record.relativePath != snapshot.folder { return true }
        return false
    }

    private func iconCacheKey(identity: String?, uuid: String) -> String {
        if let identity, !identity.isEmpty { return identity }
        return uuid
    }

    private func iconCacheURL(_ key: String) -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("LCDockIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(Self.cacheFilename(for: key))
    }

    private static func cacheFilename(for key: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(format: "icon-%016llx.png", hash)
    }

    private func saveIcon(_ image: UIImage?, key: String) {
        guard let image, let url = iconCacheURL(key), let data = image.pngData() else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func loadIcon(key: String) -> UIImage? {
        guard let url = iconCacheURL(key), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func syncFromRuntime() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.syncFromRuntime() }
            return
        }

        // Replace the old snapshot layer with the real Orbit running-task
        // dictionaries: uuid/title/folder/path/identity/token/active/native
        // (plus bundle) are mapped directly into LCDPRunningTask.
        let rawTasks = LCDockOrbitRunningTasks()
        var entriesByUUID: [String: RunningEntry] = [:]
        var entriesByToken: [String: RunningEntry] = [:]
        for rawTask in rawTasks {
            let fields = LCDPTaskValue.stringKeyed(rawTask)
            guard let snapshot = LCDPRunningTask(task: fields) else { continue }
            let handle = orbitHandle(from: rawTask)
            let entry = RunningEntry(snapshot: snapshot, handle: handle)
            if let existing = entriesByUUID[snapshot.uuid] {
                if existing.snapshot.active && !snapshot.active { continue }
                if !snapshot.active && existing.snapshot.native && !snapshot.native { continue }
            }
            entriesByUUID[snapshot.uuid] = entry
        }
        for entry in entriesByUUID.values {
            entriesByToken[entry.snapshot.handleKey] = entry
        }

        let loadedRecords = store.loadRecent()
        var recordsByUUID: [String: LCDPRecentRecord] = [:]
        for record in loadedRecords where recordsByUUID[record.uuid] == nil {
            recordsByUUID[record.uuid] = record
        }
        let previousTokens = lastRunningTokens
        var iconsByUUID: [String: UIImage] = [:]

        for (uuid, entry) in entriesByUUID {
            let snapshot = entry.snapshot
            let record = recordsByUUID[uuid]
            let name = displayName(for: snapshot, handle: entry.handle)
            let bundleId = snapshot.bundleId
            let iconKey = iconCacheKey(identity: snapshot.identity, uuid: uuid)
            let isNewTask = !previousTokens.contains(snapshot.handleKey)

            var icon = iconCache[iconKey]
            if isNewTask || icon == nil {
                if let live = LCDockOrbitIconForTask(entry.handle, LCDPMetrics.iconSize) {
                    icon = live
                    iconCache[iconKey] = live
                    saveIcon(live, key: iconKey)
                }
            }
            if icon == nil, let disk = loadIcon(key: iconKey) {
                icon = disk
                iconCache[iconKey] = disk
            }
            if let icon { iconsByUUID[uuid] = icon }

            var shouldRecord = isNewTask || record == nil
            if let record {
                shouldRecord = shouldRecord
                    || metadataDiffers(record, snapshot: snapshot, name: name, bundleId: bundleId)
            }
            if shouldRecord {
                let date = record.map { Date(timeIntervalSince1970: $0.lastUsed) } ?? Date()
                store.record(
                    uuid: uuid,
                    bundleId: bundleId.isEmpty ? (record?.bundleId ?? "") : bundleId,
                    name: name,
                    identity: snapshot.identity.isEmpty ? record?.identity : snapshot.identity,
                    folder: snapshot.folder.isEmpty ? record?.folder : snapshot.folder,
                    path: snapshot.path.isEmpty ? record?.path : snapshot.path,
                    relativePath: snapshot.folder.isEmpty ? record?.relativePath : snapshot.folder,
                    at: date
                )
            }
        }

        lastRunningTokens = Set(entriesByToken.keys)
        runningEntriesByUUID = entriesByUUID
        runningEntriesByToken = entriesByToken

        if let launching = launchingUUID {
            let start = launchStartedAt ?? .distantPast
            if entriesByUUID[launching] != nil || Date().timeIntervalSince(start) > launchTimeout {
                launchingUUID = nil
                launchStartedAt = nil
            }
        }
        if let stopping = stoppingUUID, entriesByUUID[stopping] == nil {
            stoppingUUID = nil
        }
        if let active = entriesByUUID.values.first(where: { $0.snapshot.active }) {
            if currentUUID != active.snapshot.uuid { currentUUID = active.snapshot.uuid }
        } else if let current = currentUUID, entriesByUUID[current] == nil {
            currentUUID = nil
        }

        let hidden = store.hiddenUUIDs()
        let records = store.loadRecent().filter { !hidden.contains($0.uuid) }
        var built: [LCDPItem] = []
        for record in records {
            let entry = entriesByUUID[record.uuid]
            let snapshot = entry?.snapshot
            let name: String
            if let entry {
                name = displayName(for: entry.snapshot, handle: entry.handle)
            } else {
                name = record.name.isEmpty ? "App" : record.name
            }
            let icon: UIImage?
            if let live = iconsByUUID[record.uuid] {
                icon = live
            } else {
                let key = iconCacheKey(identity: snapshot?.identity ?? record.identity, uuid: record.uuid)
                if let cached = iconCache[key] {
                    icon = cached
                } else if let disk = loadIcon(key: key) {
                    iconCache[key] = disk
                    icon = disk
                } else {
                    icon = nil
                }
            }
            let bundleId: String
            if let snapshot, !snapshot.bundleId.isEmpty {
                bundleId = snapshot.bundleId
            } else {
                bundleId = record.bundleId
            }
            built.append(LCDPItem(
                id: record.uuid,
                uuid: record.uuid,
                bundleId: bundleId,
                name: name,
                icon: icon,
                isRunning: entry != nil,
                isLaunching: launchingUUID == record.uuid,
                isStopping: stoppingUUID == record.uuid,
                isHome: false,
                identity: snapshot?.identity ?? record.identity,
                folder: snapshot?.folder ?? record.folder,
                path: snapshot?.path ?? record.path,
                token: snapshot?.token,
                isActive: snapshot?.active ?? false,
                isNative: snapshot?.native ?? false
            ))
        }
        items = built
        if items.isEmpty { expanded = false }
        updateVisibility()
        updateHostFrame(animated: false)
        updateDismissWindow()
    }

    // MARK: - Actions

    func toggleExpanded() {
        expanded.toggle()
    }

    func collapse() {
        if expanded { expanded = false }
    }

    func returnHome() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.returnHome() }
            return
        }
        LCDockOrbitShowHome()
        collapse()
    }

    private func latestHandle(for item: LCDPItem) -> OrbitTask? {
        if let token = item.token, !token.isEmpty, let entry = runningEntriesByToken[token] {
            return entry.handle
        }
        if let entry = runningEntriesByUUID[item.uuid] {
            return entry.handle
        }
        return nil
    }

    func activate(_ item: LCDPItem) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.activate(item) }
            return
        }
        guard !item.isStopping else { return }
        if item.isRunning {
            // Refresh first so activation always targets the latest task handle.
            syncFromRuntime()
            guard let refreshed = items.first(where: { $0.uuid == item.uuid }), refreshed.isRunning,
                  let handle = latestHandle(for: refreshed) else {
                collapse()
                relaunch(item)
                return
            }
            var error: NSError?
            if LCDockOrbitActivateTask(handle, &error) {
                currentUUID = refreshed.uuid
            } else {
                LCDockOrbitLog("[LCDock] activate failed: \(error?.localizedDescription ?? "unknown error")")
                syncFromRuntime()
            }
            collapse()
            return
        }
        relaunch(item)
        collapse()
    }

    private func guest(_ guest: [String: Any], matches record: LCDPRecentRecord,
                       fallback: LCDPItem) -> Bool {
        let guestUUID = LCDPTaskValue.string(guest["uuid"])
        guard !guestUUID.isEmpty else { return false }
        if !record.uuid.isEmpty && guestUUID != record.uuid { return false }

        let guestIdentity = LCDPTaskValue.string(guest["identity"])
        let guestFolder = LCDPTaskValue.string(guest["folder"])
        let guestPath = LCDPTaskValue.string(guest["path"])
        let guestBundle = LCDPTaskValue.string(guest["bundle"])

        let identity = (record.identity?.isEmpty == false ? record.identity : fallback.identity)
        let folder = (record.folder?.isEmpty == false ? record.folder : fallback.folder)
        let path = (record.path?.isEmpty == false ? record.path : fallback.path)

        if let identity, !identity.isEmpty, guestIdentity != identity { return false }
        if let folder, !folder.isEmpty, guestFolder != folder { return false }
        if let path, !path.isEmpty, guestPath != path { return false }

        let hasIdentity = !(identity ?? "").isEmpty
            || !(folder ?? "").isEmpty || !(path ?? "").isEmpty
        if !hasIdentity {
            // Legacy records only have uuid/bundleId/relativePath; keep the
            // bundle check so they cannot match a different app.
            if !record.bundleId.isEmpty && !guestBundle.isEmpty && guestBundle != record.bundleId {
                return false
            }
        }
        return true
    }

    func relaunch(_ item: LCDPItem) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.relaunch(item) }
            return
        }
        guard launchingUUID == nil else { return }
        guard let record = store.loadRecent().first(where: { $0.uuid == item.uuid }) else {
            LCDockOrbitLog("[LCDock] relaunch skipped: no recent record for \(item.uuid)")
            return
        }
        var target: OrbitTask?
        for rawGuest in LCDockOrbitInstalledApps() {
            let fields = LCDPTaskValue.stringKeyed(rawGuest)
            guard LCDPTaskValue.bool(fields["launchable"]),
                  !LCDPTaskValue.bool(fields["builtin"]) else { continue }
            guard guest(fields, matches: record, fallback: item) else { continue }
            target = orbitHandle(from: rawGuest)
            break
        }
        guard let target else {
            LCDockOrbitLog("[LCDock] relaunch skipped: no launchable guest matches \(record.identity ?? record.uuid)")
            return
        }
        launchingUUID = item.uuid
        launchStartedAt = Date()
        var error: NSError?
        if !LCDockOrbitLaunchGuest(target, &error) {
            launchingUUID = nil
            launchStartedAt = nil
            LCDockOrbitLog("[LCDock] launch failed: \(error?.localizedDescription ?? "unknown error")")
        }
        syncFromRuntime()
    }

    func stop(_ item: LCDPItem) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.stop(item) }
            return
        }
        guard item.isRunning, stoppingUUID == nil else { return }
        syncFromRuntime()
        guard let refreshed = items.first(where: { $0.uuid == item.uuid }), refreshed.isRunning,
              let handle = latestHandle(for: refreshed) else { return }
        stoppingUUID = refreshed.uuid
        var error: NSError?
        if !LCDockOrbitCloseTask(handle, &error) {
            stoppingUUID = nil
            LCDockOrbitLog("[LCDock] close failed: \(error?.localizedDescription ?? "unknown error")")
            syncFromRuntime()
            return
        }
        syncFromRuntime()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.stoppingUUID == refreshed.uuid else { return }
            self.stoppingUUID = nil
            self.syncFromRuntime()
        }
    }

    func hide(_ item: LCDPItem) {
        store.setHidden(true, uuid: item.uuid)
        syncFromRuntime()
    }

    func restoreHidden(_ item: LCDPItem) {
        store.setHidden(false, uuid: item.uuid)
        syncFromRuntime()
    }

    func restoreAllHidden() {
        store.clearHidden()
        syncFromRuntime()
    }

    func remove(_ item: LCDPItem) {
        store.remove(uuid: item.uuid)
        syncFromRuntime()
    }

    func move(item source: String, before destination: String) {
        store.move(from: source, before: destination)
        syncFromRuntime()
    }

    // MARK: - Settings entry inside LiveContainer Settings

    private var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private var hostWindow: UIWindow? {
        guard let scene = activeScene else { return nil }
        return scene.windows.first(where: { $0.isKeyWindow && $0.windowLevel == .normal })
            ?? scene.windows.first(where: { $0.windowLevel == .normal })
            ?? scene.windows.first
    }

    private func topViewController() -> UIViewController? {
        func top(_ root: UIViewController?) -> UIViewController? {
            guard let root else { return nil }
            if let presented = root.presentedViewController, !presented.isBeingDismissed { return top(presented) }
            if let nav = root as? UINavigationController { return top(nav.topViewController ?? nav) }
            if let tab = root as? UITabBarController { return top(tab.selectedViewController ?? tab) }
            return root
        }
        return top(hostWindow?.rootViewController)
    }

    private func collectTexts(_ view: UIView, into texts: inout [String], depth: Int = 0) {
        guard depth < 18 else { return }
        if let label = view.accessibilityLabel, !label.isEmpty { texts.append(label) }
        if let label = view.accessibilityIdentifier, !label.isEmpty { texts.append(label) }
        if let label = (view as? UILabel)?.text { texts.append(label) }
        if let label = (view as? UIButton)?.currentTitle { texts.append(label) }
        if let label = (view as? UITextField)?.text { texts.append(label) }
        if let elements = view.accessibilityElements as? [AnyObject] {
            for element in elements {
                if let object = element as? NSObject {
                    let sel = Selector(("accessibilityLabel"))
                    if object.responds(to: sel),
                       let raw = object.perform(sel)?.takeUnretainedValue() as? String,
                       !raw.isEmpty {
                        texts.append(raw)
                    }
                }
            }
        }
        for sub in view.subviews { collectTexts(sub, into: &texts, depth: depth + 1) }
    }

    private func isLCSettingsVisible() -> Bool {
        guard !settingsPresented, let top = topViewController() else { return false }
        let typeName = String(reflecting: type(of: top)) + " " + NSStringFromClass(type(of: top))
        if typeName.contains("LCSettingsView") { return true }
        var texts: [String] = []
        collectTexts(top.view, into: &texts)
        let joined = texts.joined(separator: "\n")
        let primary = ["外观", "Appearance", "外觀"]
        let secondary = ["数据管理", "导入证书", "向LiveContainer加载模块", "JIT启用工具",
                         "免JIT模式", "多LiveContainer", "清理缓存", "Data Management",
                         "Import Certificate", "JIT Enabler", "Clean Caches"]
        let hasPrimary = primary.contains { joined.contains($0) }
        let secondaryCount = secondary.filter { joined.contains($0) }.count
        return hasPrimary && secondaryCount >= 1
    }

    private func descendants(of controller: UIViewController) -> [UIViewController] {
        var result: [UIViewController] = [controller]
        for child in controller.children { result.append(contentsOf: descendants(of: child)) }
        return result
    }

    private func isSettingsTabSelected() -> Bool {
        guard !settingsPresented, let window = hostWindow, let root = window.rootViewController else { return false }
        let settingsTitles: Set<String> = ["设置", "設定", "Settings"]
        // SwiftUI TabView is backed by UITabBarController on iOS 16-18 and
        // still exposes the selected tab item on newer liquid-glass tab bars.
        for controller in descendants(of: root) {
            if let tab = controller as? UITabBarController {
                let title = tab.selectedViewController?.tabBarItem.title
                    ?? tab.tabBar.selectedItem?.title ?? ""
                if settingsTitles.contains(title) { return true }
            }
        }
        var bars: [UITabBar] = []
        func findBars(_ view: UIView) {
            if let bar = view as? UITabBar { bars.append(bar) }
            for sub in view.subviews { findBars(sub) }
        }
        findBars(root.view)
        for bar in bars {
            if let title = bar.selectedItem?.title, settingsTitles.contains(title) { return true }
        }
        // Fallback for custom tab bars (e.g. 3.8.18 add-on tabs) that draw
        // SwiftUI buttons instead of a UITabBar: inspect selected accessibility
        // traits and visible settings labels.
        var selectedTitles: [String] = []
        func findSelected(_ view: UIView, depth: Int = 0) {
            guard depth < 20 else { return }
            if view.isAccessibilityElement, view.accessibilityTraits.contains(.selected),
               let label = view.accessibilityLabel, !label.isEmpty {
                selectedTitles.append(label)
            }
            for sub in view.subviews { findSelected(sub, depth: depth + 1) }
        }
        findSelected(root.view)
        if selectedTitles.contains(where: { settingsTitles.contains($0) }) { return true }
        return isLCSettingsVisible()
    }

    private func ensureEntryWindow() {
        guard entryWindow == nil, let scene = activeScene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 2
        window.backgroundColor = .clear
        let controller = UIHostingController(rootView: AnyView(LCDPEntryButton(controller: self)))
        controller.view.backgroundColor = .clear
        window.rootViewController = controller
        entryHost = controller
        entryWindow = window
    }

    private func refreshSettingsEntry() {
        guard started, let scene = activeScene else { return }
        ensureEntryWindow()
        guard let entryWindow, let entryHost else { return }
        guard let window = hostWindow else {
            if lastEntryVisible != false { lastEntryVisible = false; entryWindow.isHidden = true }
            return
        }
        // Prefer the actual visible Multitasking row as the anchor. This works
        // even when LC's SwiftUI uses a custom floating tab bar that is not a
        // UITabBarController/UITabBar, which defeated the old detector.
        // Floating gear button fixed to the App tab only.
        let visible = !settingsPresented && isAppTabSelected()
        if lastEntryVisible != visible {
            lastEntryVisible = visible
            entryWindow.isHidden = !visible
            LCDockOrbitLog("[LCDock] gear entry visible=\(visible)")
        }
        guard visible else { return }
        let bounds = window.bounds
        let size = CGSize(width: 44, height: 44)
        let safeTop = window.safeAreaInsets.top
        let frame = CGRect(x: bounds.width - 16 - size.width,
                           y: safeTop + 20, width: size.width, height: size.height)
        if abs(frame.minY - lastEntryFrame.minY) > 0.5 ||
            abs(frame.width - lastEntryFrame.width) > 0.5 ||
            abs(frame.height - lastEntryFrame.height) > 0.5 {
            lastEntryFrame = frame
            entryWindow.frame = frame
            entryHost.view.frame = CGRect(origin: .zero, size: frame.size)
        }
    }

    private func matchingText(_ view: UIView) -> String? {
        if let text = (view as? UILabel)?.text, !text.isEmpty { return text }
        if let text = (view as? UIButton)?.currentTitle, !text.isEmpty { return text }
        if let text = view.accessibilityLabel, !text.isEmpty { return text }
        return nil
    }

    private func isAppTabSelected() -> Bool {
        guard let window = hostWindow, let root = window.rootViewController else { return false }
        let appTitles: Set<String> = ["App", "应用", "應用"]
        for controller in descendants(of: root) {
            if let tab = controller as? UITabBarController {
                let title = tab.selectedViewController?.tabBarItem.title
                    ?? tab.tabBar.selectedItem?.title ?? ""
                if appTitles.contains(title) { return true }
            }
        }
        var selectedTitles: [String] = []
        func findSelected(_ view: UIView, depth: Int) {
            guard depth < 20 else { return }
            if view.isAccessibilityElement, view.accessibilityTraits.contains(.selected),
               let label = view.accessibilityLabel, !label.isEmpty {
                selectedTitles.append(label)
            }
            for sub in view.subviews { findSelected(sub, depth: depth + 1) }
        }
        findSelected(root.view, depth: 0)
        if selectedTitles.contains(where: { appTitles.contains($0) }) { return true }
        // The large "App" page heading sits at the upper-left on the App tab.
        var rect = CGRect.null
        if LCDockOrbitFindLabelRect(window, ["App"], &rect) {
            if rect.minX < window.bounds.width * 0.45 && rect.minY < window.bounds.height * 0.32 {
                return true
            }
        }
        return false
    }

    private func findSettingsRow(in view: UIView, containing titles: [String], depth: Int = 0) -> CGRect? {
        guard depth < 24 else { return nil }
        if let text = matchingText(view),
           titles.contains(where: { text == $0 || text.hasPrefix($0 + " ") }) {
            let frame = view.convert(view.bounds, to: nil)
            if frame.width > 0 && frame.height > 0 && frame.minY > 0 && frame.minY < UIScreen.main.bounds.height {
                return frame
            }
        }
        if let elements = view.accessibilityElements as? [AnyObject] {
            for case let element as UIAccessibilityElement in elements {
                guard let label = element.accessibilityLabel else { continue }
                if titles.contains(where: { label == $0 || label.hasPrefix($0 + " ") }) {
                    let frame = element.accessibilityFrame
                    if frame.width > 0 && frame.height > 0 { return frame }
                }
            }
        }
        for sub in view.subviews {
            if let frame = findSettingsRow(in: sub, containing: titles, depth: depth + 1) { return frame }
        }
        return nil
    }

    private func findSettingsRow(containing titles: [String]) -> CGRect? {
        guard let root = hostWindow?.rootViewController?.view else { return nil }
        return findSettingsRow(in: root, containing: titles)
    }

    func openSettings() {
        guard !settingsPresented else { return }
        settingsPresented = true
        entryWindow?.isHidden = true
        lastEntryVisible = false
        dockWindow?.isHidden = true
        dismissWindow?.isHidden = true
        collapse()
        let root = AnyView(NavigationStack { LCDPSettingsView(onClose: { [weak self] in self?.closeSettings() }) })
        let host = UIHostingController(rootView: root)
        settingsHost = host
        host.modalPresentationStyle = UIModalPresentationStyle.pageSheet
        if let presentation = host.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        DispatchQueue.main.async { [weak self, weak host] in
            guard let self else { return }
            guard let host else {
                self.failSettingsPresentation("settings host was deallocated")
                return
            }
            guard let presenter = self.presentableSettingsPresenter(for: host) else {
                self.failSettingsPresentation("no presentable top view controller")
                return
            }
            LCDockOrbitLog("[LCDock] presenting settings from \(String(reflecting: type(of: presenter)))")
            presenter.present(host, animated: true) { [weak self] in
                guard let self else { return }
                if host.presentingViewController == nil {
                    self.failSettingsPresentation("sheet has no presentingViewController after present")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.settingsPresented, self.settingsHost === host else { return }
                if host.presentingViewController == nil {
                    self.failSettingsPresentation("sheet completion was not invoked and no presenter is attached")
                }
            }
        }
    }

    /// Follow presented -> navigation top -> selected tab from the host root
    /// and return the deepest controller that can actually present a sheet.
    private func presentableSettingsPresenter(for host: UIViewController) -> UIViewController? {
        var chain: [UIViewController] = []
        func descend(_ vc: UIViewController?, depth: Int = 0) {
            guard let vc, depth < 16, !chain.contains(where: { $0 === vc }) else { return }
            chain.append(vc)
            if let presented = vc.presentedViewController, !presented.isBeingDismissed {
                descend(presented, depth: depth + 1)
                return
            }
            if let nav = vc as? UINavigationController, let top = nav.topViewController {
                descend(top, depth: depth + 1)
                return
            }
            if let tab = vc as? UITabBarController, let selected = tab.selectedViewController {
                descend(selected, depth: depth + 1)
            }
        }
        descend(hostWindow?.rootViewController)
        for candidate in chain.reversed() {
            if candidate.isBeingDismissed || candidate.isBeingPresented { continue }
            if candidate.view.window == nil { continue }
            if let presented = candidate.presentedViewController, !presented.isBeingDismissed { continue }
            return candidate
        }
        return nil
    }

    private func failSettingsPresentation(_ reason: String) {
        LCDockOrbitLog("[LCDock] settings presentation failed: \(reason)")
        settingsPresented = false
        settingsHost = nil
        lastEntryVisible = nil
        updateVisibility()
        refreshSettingsEntry()
    }

    func closeSettings() {
        let host = settingsHost
        settingsHost = nil
        settingsPresented = false
        lastEntryVisible = nil
        if let host, host.presentingViewController != nil {
            host.dismiss(animated: true) { [weak self] in
                self?.updateVisibility()
                self?.refreshSettingsEntry()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.updateVisibility()
            self?.refreshSettingsEntry()
        }
    }

    // MARK: - Dock windows

    // hideInLandscape, rotateWideVideo and the smart-star visibility toggle
    // have no LCOrbit bridge signal, so the controller intentionally does not
    // fake video/landscape behaviour for them.
    private var isSuppressed: Bool {
        if settingsPresented { return true }
        if !settings.enabled { return true }
        if settings.hideInLandscape, let scene = activeScene, scene.interfaceOrientation.isLandscape {
            return true
        }
        if settings.starVisibility == .smart && items.isEmpty { return true }
        return false
    }

    private func ensureWindows() {
        guard started else { return }
        if dockWindow == nil, let scene = activeScene {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            window.isHidden = false
            let controller = UIHostingController(rootView: AnyView(
                LCDPRootView().environmentObject(self).environmentObject(settings)))
            controller.view.backgroundColor = .clear
            controller.view.isOpaque = false
            window.rootViewController = controller
            dockWindow = window
            host = controller
        }
        if dismissWindow == nil, let scene = activeScene {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert
            window.backgroundColor = .clear
            let vc = UIViewController()
            vc.view.backgroundColor = .clear
            vc.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(outsideTapped)))
            window.rootViewController = vc
            dismissWindow = window
        }
    }

    @objc private func outsideTapped() { collapse() }

    private func metrics() -> LCDPMetrics {
        let window = hostWindow
        return LCDPMetrics(bounds: window?.bounds ?? UIScreen.main.bounds,
                           safeInsets: window?.safeAreaInsets ?? .zero,
                           edge: settings.edge, fraction: CGFloat(settings.fraction),
                           itemCount: items.count, expanded: expanded)
    }

    func updateHostFrame(animated: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updateHostFrame(animated: animated) }
            return
        }
        ensureWindows()
        guard let dockWindow, let host else { return }
        let frame = metrics().frame
        let apply = {
            dockWindow.frame = frame
            host.view.frame = CGRect(origin: .zero, size: frame.size)
            self.dismissWindow?.frame = self.hostWindow?.bounds ?? UIScreen.main.bounds
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.82,
                           initialSpringVelocity: 0.25, options: [.allowUserInteraction, .beginFromCurrentState],
                           animations: apply)
        } else { apply() }
        dockWindow.isHidden = isSuppressed
    }

    private func updateDismissWindow() {
        guard let dismissWindow else { return }
        let show = expanded && !isSuppressed
        dismissWindow.isHidden = !show
        if show { dismissWindow.windowLevel = .alert }
    }

    private func updateVisibility() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
            return
        }
        let suppressed = isSuppressed
        if isDockHidden != suppressed { isDockHidden = suppressed }
        dockWindow?.isHidden = suppressed
        if suppressed && expanded { expanded = false }
        updateDismissWindow()
    }
}
