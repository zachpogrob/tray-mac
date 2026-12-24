import SwiftUI

// Save the capsule's position within the usable part of the display. Desktop
// coordinates change when another display becomes primary or the Dock moves.
struct TrayPosition: Codable {
  static let key = "trayPosition"
  var display: String?
  var x: CGFloat = 1
  var y: CGFloat = 0

  private static func travel(in area: CGRect) -> CGRect {
    area.insetBy(dx: DockLayout.trailing + DockLayout.width / 2,
                 dy: DockLayout.bottom + DockLayout.height / 2)
  }
  mutating func move(to point: CGPoint, in area: CGRect) {
    let range = Self.travel(in: area)
    x = min(1, max(0, (point.x - range.minX) / max(1, range.width)))
    y = min(1, max(0, (point.y - range.minY) / max(1, range.height)))
  }
  func center(in area: CGRect) -> CGPoint {
    let range = Self.travel(in: area)
    return CGPoint(x: range.minX + x * range.width, y: range.minY + y * range.height)
  }
}

extension NSScreen {
  var trayDisplayID: String? {
    guard let id = cgDirectDisplayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id) else {
      return nil
    }
    return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
  }
}

extension Controller {
  func placeTray(in area: CGRect) {
    let center = position.center(in: area)
    let down = center.y > area.midY
    let room = max(center.y - area.minY, area.maxY - center.y)
      + DockLayout.bottom + DockLayout.height / 2
    if model.opensDown != down { model.opensDown = down }
    if model.opensRight != (center.x < area.midX) { model.opensRight = center.x < area.midX }
    if model.room != room { model.room = room }
    let dock = model.compactFrame
    let origin = CGPoint(x: (center.x - dock.midX).rounded(),
                         y: (center.y - (size.height - dock.midY)).rounded())
    tray.setFrame(CGRect(origin: origin, size: CGSize(width: size.width, height: model.canvasHeight)),
                  display: true)
  }

  func dragTray(to center: CGPoint, pointer: CGPoint, finished: Bool) {
    if let target = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) {
      screen = target
    }
    let area = screen.visibleFrame
    position.move(to: center, in: area)
    placeTray(in: area)
    if finished { savePosition() }
  }
  func savePosition() {
    position.display = screen.trayDisplayID
    preferences.set(try? JSONEncoder().encode(position), forKey: TrayPosition.key)
  }
  @objc func resetPosition() {
    position = TrayPosition()
    preferences.removeObject(forKey: TrayPosition.key)
    screen = NSScreen.main ?? NSScreen.screens.first
    adjust()
  }
}

// Use screen coordinates throughout a drag, even when the panel moves under
// the pointer. A short click still activates the original Inbox button.
struct CapsuleDrag: NSViewRepresentable {
  let model: Model
  @Binding var pressed: Bool
  let click: () -> Void

  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ view: Handle, context: Context) { view.control = self }

  final class Handle: NSView {
    var control: CapsuleDrag!
    private var start: CGPoint?
    private var offset = CGSize.zero
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      start = window.convertPoint(toScreen: event.locationInWindow)
      let dock = control.model.compactFrame
      offset = CGSize(width: dock.midX - event.locationInWindow.x,
                      height: size.height - dock.midY - event.locationInWindow.y)
      dragging = false
      control.pressed = true
    }
    override func mouseDragged(with event: NSEvent) {
      guard let start, let point = window?.convertPoint(toScreen: event.locationInWindow),
        dragging || hypot(point.x - start.x, point.y - start.y) > 4 else { return }
      if !dragging {
        dragging = true
        control.model.host?.closePreview()
      }
      move(point, finished: false)
    }
    private func move(_ point: CGPoint, finished: Bool) {
      let center = CGPoint(x: point.x + offset.width, y: point.y + offset.height)
      control.model.host?.dragTray(to: center, pointer: point, finished: finished)
    }
    override func mouseUp(with event: NSEvent) {
      guard start != nil, let window else { return }
      start = nil
      control.pressed = false
      if dragging {
        move(window.convertPoint(toScreen: event.locationInWindow), finished: true)
      } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
        control.click()
      }
    }
  }
}
