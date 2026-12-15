import AppKit

/// Main-run-loop observer. A single app registration covers all its windows.
/// An AX notification describes a result, not who requested the change.
final class ParkingMonitor {
    private struct Watch {
        let observer: AXObserver
        let reportsFocus: Bool
    }
    private var watches: [pid_t:Watch] = [:]
    private var tracked: Set<CGWindowID> = []
    private var pending: Set<CGWindowID> = []
    private var deferred: Set<CGWindowID> = []
    private var scheduled = false
    private var lastMotion: [CGWindowID:TimeInterval] = [:]
    private var lastRepair: [CGWindowID:TimeInterval] = [:]
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var focusPending = false
    private var tokens: [(NotificationCenter,NSObjectProtocol)] = []
    var onCheck: ((Set<CGWindowID>) -> Void)?
    var onFocus: (() -> Void)?
    private let trace = UserDefaults.standard.bool(forKey: "SpaceMemory.traceParking")

    deinit {
        for watch in watches.values { remove(watch) }
        for (center,token) in tokens { center.removeObserver(token) }
    }

    private func remove(_ watch: Watch) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(watch.observer), .defaultMode)
    }

    func sync(main: AXWindow?, cards: [ManagedEntry]) {
        let pids = main.map { Set(cards.map { $0.window.pid } + [$0.pid]) } ?? []
        tracked = main == nil ? [] : Set(cards.map { $0.window.id })
        pending.formIntersection(tracked)
        deferred.formIntersection(tracked)
        lastMotion = lastMotion.filter { tracked.contains($0.key) }
        lastRepair = lastRepair.filter { tracked.contains($0.key) }
        for pid in Set(watches.keys).subtracting(pids) {
            if let watch = watches.removeValue(forKey: pid) { remove(watch) }
        }
        for pid in pids where pid > 0 && watches[pid] == nil { install(pid) }
        if main != nil && tokens.isEmpty {
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                         NSWorkspace.screensDidWakeNotification, NSWorkspace.didActivateApplicationNotification] {
                observe(workspace,name)
            }
            observe(.default, NSApplication.didChangeScreenParametersNotification)
        } else if main == nil {
            for (center,token) in tokens { center.removeObserver(token) }
            tokens.removeAll()
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
            guard let self else { return }
            if self.trace { Log.write("parking: " + name.rawValue) }
            self.pending.formUnion(self.tracked)
            self.schedule()
        }
        tokens.append((center,token))
    }

    private func install(_ pid: pid_t) {
        var handle: AXObserver?
        let status = AXObserverCreate(pid, { _, element, name, context in
            guard let context else { return }
            let monitor = Unmanaged<ParkingMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.receive(element, name as String)
        }, &handle)
        guard status == .success, let observer = handle else { return }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        var reportsFocus = false
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXFocusedWindowChangedNotification] {
            let result = AXObserverAddNotification(observer,root,name as CFString,Unmanaged.passUnretained(self).toOpaque())
            if name == kAXFocusedWindowChangedNotification { reportsFocus = result == .success }
            if result == .notificationUnsupported && name != kAXFocusedWindowChangedNotification {
                let fallback = name == kAXWindowMovedNotification ? kAXMovedNotification : kAXResizedNotification
                AXObserverAddNotification(observer,root,fallback as CFString,Unmanaged.passUnretained(self).toOpaque())
            }
            if trace { Log.write("parking: pid=\(pid) subscribe \(name) status=\(result.rawValue)") }
        }
        watches[pid] = Watch(observer:observer,reportsFocus:reportsFocus)
        CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.defaultMode)
    }

    func reportsFocus(_ pid: pid_t) -> Bool { watches[pid]?.reportsFocus == true }

    func noteCommand(_ id: CGWindowID, _ action: String) {
        if trace { Log.write("parking: command \(action) id=\(id)") }
    }

    // Bound attempts even if another window manager immediately pushes back.
    func allowRepair(_ id: CGWindowID) -> Bool {
        let now = uptime
        if let last = lastRepair[id], now - last < 2 { return false }
        lastRepair[id] = now
        return true
    }

    private func receive(_ element: AXUIElement, _ name: String) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element,&pid) == .success, watches[pid] != nil else { return }
        if name == kAXFocusedWindowChangedNotification {
            guard !focusPending, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            if trace { Log.write("parking: focus pid=\(pid)") }
            focusPending = true
            DispatchQueue.main.async { [weak self] in
                self?.focusPending = false
                self?.onFocus?()
            }
            return
        }
        guard let id = AXWindow.windowID(of: element), tracked.contains(id) else { return }
        if trace { Log.write("parking: \(name) id=\(id)") }
        lastMotion[id] = uptime
        pending.insert(id)
        schedule()
    }

    func deferChecks(_ ids: Set<CGWindowID>) {
        deferred.formUnion(ids.intersection(tracked))
    }

    func resumeChecks() {
        guard !deferred.isEmpty else { return }
        pending.formUnion(deferred)
        deferred.removeAll()
        schedule()
    }

    private func schedule() {
        guard !scheduled, !pending.isEmpty else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            // Wait for this window to settle, without starving other cards.
            let cutoff = self.uptime - 0.22
            let ids = self.pending.filter { (self.lastMotion[$0] ?? 0) <= cutoff }
            self.pending.subtract(ids)
            self.schedule()
            if !ids.isEmpty { self.onCheck?(ids) }
        }
    }
}
