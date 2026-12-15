
extension WindowManager {
    // Use only standard windows owned by our short-lived fixture process.
    func checkParkingEvents(pid: pid_t) -> Bool {
        let fixtures = AXWindow.windows(ofPID: pid).filter { $0.isStandard }
        guard fixtures.count == 17, let anchor = fixtures.first(where: { win in
            win.origin.map { !Screens.isParked($0) } == true
        }), let screen = NSScreen.main else { print("Expected 17 fixture windows"); return false }
        let area = Screens.visibleFrame(of: screen)
        focus = FocusSession(visible: area, main: anchor)
        focus?.initialDockingDone = true
        focus?.cardsReady = true
        for win in fixtures where win.id != anchor.id {
            guard let frame = win.frame else { return false }
            let entry = makeEntry(window: win, frame: frame, capture: WindowCapture(windowID: win.id, size: frame.size))
            entry.dockEdge = .right
            entry.fromFocusMode = true
            entry.dockScreenFrame = area
            entries.append(entry)
        }
        let cards = entries
        func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func parked() -> Int { cards.filter { $0.window.origin.map(Screens.isParked) == true }.count }
        let position = CGPoint(x: area.minX + 42, y: area.minY + 45)
        var ok = true
        func expect(_ success: Bool, _ label: String) {
            print(success ? "PASS" : "FAIL", label)
            ok = ok && success
        }
        expect(parked() == 16, "initial placement")
        for count in [1, 12] {
            for card in cards.prefix(count) { card.window.setOrigin(position) }
            expect(parked() == 16-count, "induced displacement of \(count)")
            wait(1.5)
            expect(parked() == 16, "recovery of \(count)")
            wait(0.9)
        }
        let moving = cards[1]
        var interrupted = false
        for step in 0..<7 {
            moving.window.setOrigin(CGPoint(x: position.x + CGFloat(step*12), y: position.y))
            wait(0.13)
            if moving.window.origin.map(Screens.isParked) == true { interrupted = true }
        }
        expect(!interrupted, "no intervention during repeated moves")
        wait(1)
        expect(parked() == 16, "settled movement")
        let first = cards[0]
        phase = .cardPress(entry: first, press: .zero)
        first.window.setOrigin(position)
        wait(0.8)
        expect(first.window.origin == position, "no intervention during pointer interaction")
        phase = .idle
        parkingMonitor.resumeChecks()
        wait(0.8)
        expect(parked() == 16, "deferred check after interaction")
        for card in cards.prefix(4) { card.window.setOrigin(position) }
        hovered = cards[0]
        cards[1].dockEdge = nil
        cards[2].fromFocusMode = false
        cards[3].wantsParked = false
        wait(0.9)
        expect(cards.prefix(4).allSatisfy { $0.window.origin == position }, "hover, undocked, manual and released cards")
        let last = cards[4]
        last.window.setOrigin(position)
        focus = nil
        wait(0.8)
        expect(last.window.origin == position, "pending event cancelled at focus exit")
        return ok
    }
}
