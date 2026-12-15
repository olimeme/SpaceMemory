import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--fixture") {
    let area = NSScreen.main!.visibleFrame
    var windows: [NSWindow] = []
    for index in 0...16 {
        let window = NSWindow(contentRect: NSRect(x: area.maxX-1, y: area.minY-230, width: 360, height: 260),
                              styleMask: [.titled,.resizable,.closable], backing: .buffered, defer: false)
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        window.title = "Parking fixture"
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.orderBack(nil)
        window.orderFrontRegardless()
        window.setFrameOrigin(.init(x: NSScreen.main!.frame.maxX-(index == 0 ? 48 : 1), y: area.minY-215))
        windows.append(window)
    }
    DispatchQueue.main.asyncAfter(deadline: .now()+45) { app.terminate(nil) }
    withExtendedLifetime(windows) { app.run() }
} else {
    guard !NSWorkspace.shared.runningApplications.contains(where: { $0.executableURL?.lastPathComponent == "SpaceMemory" }) else {
        print("Quit SpaceMemory before running this isolated check.")
        exit(2)
    }
    guard AXIsProcessTrusted(), NSScreen.screens.count == 1 else {
        print("Run on a single display from a terminal with Accessibility permission.")
        exit(2)
    }
    let child = Process()
    child.executableURL = Bundle.main.executableURL!
    child.arguments = ["--fixture"]
    try child.run()
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    guard child.isRunning else { exit(2) }
    let passed = WindowManager().checkParkingEvents(pid: child.processIdentifier)
    if child.isRunning { child.terminate() }
    child.waitUntilExit()
    if !passed { exit(1) }
}
