import AppKit

@MainActor func checkPosition(_ preferences: UserDefaults, phones: [Incoming]) async {
  let c = Controller()
  c.preferences = preferences
  let m = c.model
  m.host = c
  let win = c.panel(size, Tray(m: m))
  c.tray = win
  c.adjust()
  win.orderFrontRegardless()
  defer {
    win.orderOut(nil)
    preferences.removeObject(forKey: TrayPosition.key)
  }
  func screenRect(_ rect: CGRect) -> CGRect {
    win.convertToScreen(CGRect(x: rect.minX, y: size.height - rect.maxY,
                               width: rect.width, height: rect.height))
  }
  func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
    win.contentView?.layoutSubtreeIfNeeded()
    NSApp.sendEvent(NSEvent.mouseEvent(
      with: type, location: win.convertPoint(fromScreen: point), modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
  }
  let home = c.screen.visibleFrame
  let dock = screenRect(m.dockFrame)
  precondition(dock.maxX == home.maxX - DockLayout.trailing && dock.minY == home.minY + DockLayout.bottom)
  try? await Task.sleep(for: .milliseconds(150))
  let start = CGPoint(x: dock.midX + 14, y: dock.midY - 5)
  let target = NSScreen.screens.first { $0 != c.screen } ?? c.screen!
  let area = target.visibleFrame
  let end = CGPoint(x: area.minX + 130, y: area.maxY - 90)
  mouse(.leftMouseDown, start)
  mouse(.leftMouseDragged, CGPoint(x: home.midX, y: home.midY))
  mouse(.leftMouseDragged, end)
  mouse(.leftMouseUp, end)
  let moved = screenRect(m.dockFrame)
  precondition(c.screen == target && m.mode == 0 && m.opensDown && m.opensRight)
  precondition(abs(moved.midX + 14 - end.x) <= 1 && abs(moved.midY - 5 - end.y) <= 1)
  let relaunched = Controller()
  relaunched.preferences = preferences
  precondition(relaunched.position.display == target.trayDisplayID)
  precondition(relaunched.position.center(in: area) == c.position.center(in: area))
  if let other = NSScreen.screens.first(where: { $0 != target }) {
    c.refreshScreens([other])
    precondition(other.visibleFrame.contains(screenRect(m.dockFrame)))
    c.adjust()
    precondition(c.screen == target && screenRect(m.dockFrame) == moved)
  }
  try? await Task.sleep(for: .milliseconds(150))
  mouse(.leftMouseDown, end)
  mouse(.leftMouseDragged, CGPoint(x: end.x + 2, y: end.y))
  mouse(.leftMouseUp, end)
  precondition(m.mode == 2 && area.contains(screenRect(m.inboxFrame)))
  m.fold()
  m.receive(phones, phone: true)
  m.toggleSpread()
  m.choosing = true
  let small = CGRect(x: -1024, y: -750, width: 1024, height: 700)
  for x in [small.minX, small.midX, small.maxX] {
    for y in [small.minY, small.midY, small.maxY] {
      c.position.move(to: CGPoint(x: x, y: y), in: small)
      c.placeTray(in: small)
      let batch = m.floating!
      let grid = m.grid(batch)
      for rect in [m.dockFrame, m.inboxFrame, m.stackBar!, grid.bounds, m.collapseRect(batch)] {
        precondition(small.contains(screenRect(rect)), "Off screen: \(rect)")
      }
      precondition(m.hit(grid.closeCenter))
    }
  }
  m.fold(collapseStack: true)
  c.resetPosition()
  precondition(preferences.object(forKey: TrayPosition.key) == nil && !m.opensRight && !m.opensDown)
  print("PASS drag, click, display changes, relaunch, screen edges and reset")
}
