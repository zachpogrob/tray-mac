import AppKit
import ImageIO

@main struct PhoneClipChecks {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
      do {
        try await check()
        exit(0)
      } catch { fatalError("\(error)") }
    }
    app.run()
  }

  static func sample(_ w: Int, _ h: Int, tag: String = "Screenshot", n: Int = 1) -> Data {
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.displayP3)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 0.1, green: CGFloat(n) / 45, blue: 0.83, alpha: 0.8)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let bytes = NSMutableData()
    let dest = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)!
    let meta = [
      kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifUserComment as String: tag]
    ]
    CGImageDestinationAddImage(dest, ctx.makeImage()!, meta as CFDictionary)
    precondition(CGImageDestinationFinalize(dest))
    return bytes as Data
  }

  @MainActor static func check() async throws {
    let fm = FileManager.default
    let suite = "local.TrayClipChecks." + UUID().uuidString
    let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    let c = Controller()
    c.preferences = prefs
    prefs.set(true, forKey: Controller.didSetUp)
    c.model.clipboard = board
    c.model.autoCopy = true
    c.model.history = History(defaults: prefs)
    c.screen = NSScreen.main!
    c.tray = c.panel(size, Tray(m: c.model))
    c.tray.setFrameOrigin(CGPoint(x: -9000, y: -9000))
    c.started = true
    let cache = PhoneCache(directory: root.appendingPathComponent("private", isDirectory: true))
    let setup = c.phoneSetup
    setup.cache = cache
    defer {
      setup.stop()
      board.releaseGlobally()
      prefs.removePersistentDomain(forName: suite)
      try? fm.removeItem(at: root)
    }
    func put(
      _ data: Data, markers: [NSPasteboard.PasteboardType] = [PhoneClipboard.remote],
      separate: Bool = false
    ) {
      let first = NSPasteboardItem()
      for name in markers { first.setData(Data(), forType: name) }
      let image = separate ? NSPasteboardItem() : first
      if separate { first.setData(Data(), forType: PhoneClipboard.label) }
      image.setData(data, forType: .png)
      board.clearContents()
      precondition(board.writeObjects(separate ? [first, image] : [first]))
    }
    let shot = sample(1206, 2622)
    let photo = sample(1206, 2622, tag: "Photo")
    let second = sample(2532, 1170)
    precondition(!PhoneClipboard.screenshot(photo))
    precondition(!PhoneClipboard.screenshot(sample(1080, 1080)))
    precondition(!PhoneClipboard.screenshot(Data()))
    precondition(PhoneClipboard.screenshot(second))
    precondition(PhoneClipboard.screenshot(sample(750, 1334)))
    put(shot)
    let reader = PhoneClipboard(cache: cache, starting: board.changeCount)
    precondition(reader.poll(board) == nil)
    for markers in [
      [], [PhoneClipboard.remote, .fileURL],
      [PhoneClipboard.remote, .init("org.nspasteboard.ConcealedType")],
      [PhoneClipboard.remote, .init("org.nspasteboard.TransientType")],
    ] as [[NSPasteboard.PasteboardType]] {
      put(shot, markers: markers)
      precondition(reader.poll(board) == nil)
    }
    put(photo)
    precondition(reader.poll(board) == nil)
    var files = [Original]()
    for n in 1...30 {
      let bytes = sample(750, 1334, n: n)
      put(bytes, separate: n % 2 == 0)
      let count = board.changeCount
      guard case .image(let i, let gen) = reader.poll(board) else {
        fatalError("missed sample \(n)")
      }
      precondition(count == gen && board.changeCount == gen && reader.poll(board) == nil)
      precondition(Transfer.object(i.file)?.bytes == bytes)
      files.append(i.file)
      put(bytes)
      precondition(reader.poll(board) == nil)
    }
    print(
      "PASS 30 simulated remote screenshots, split items, duplicates, sensitive/local items, photo rejection, exact original bytes"
    )
    let symlink = root.appendingPathComponent("link")
    try fm.createSymbolicLink(at: symlink, withDestinationURL: cache.directory)
    let alias = PhoneCache(directory: symlink)
    precondition((try? alias.save(shot)) == nil)
    alias.clean(now: .now.addingTimeInterval(90000))
    precondition(files.allSatisfy(\.current))
    let unrelated = cache.directory.appendingPathComponent("iPhone-favorite.png")
    try shot.write(to: unrelated)
    let original = Original(unrelated)!
    setup.restore()
    precondition(!setup.enabled)
    if let path = ProcessInfo.processInfo.environment["TRAY_TEST_RENDER"] {
      let panel = c.panel(CGSize(width: 460, height: 560), PhoneSetupView(setup: setup))
      panel.setFrameOrigin(CGPoint(x: -8000, y: -8000))
      panel.orderFrontRegardless()
      try await Task.sleep(for: .milliseconds(400))
      let view = panel.contentView!
      view.layoutSubtreeIfNeeded()
      view.displayIfNeeded()
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: path).appendingPathComponent("setup.png"))
      panel.orderOut(nil)
    }
    setup.toggle(true)
    precondition(c.trayMenu().item(withTitle: "iPhone Screenshots…")?.state == .on)
    put(shot)
    let generation = board.changeCount
    try await Task.sleep(for: .milliseconds(600))
    precondition(c.model.all.count == 1 && c.model.autoCopiedIDs == c.model.all.map(\.id))
    precondition(board.changeCount == generation && board.data(forType: .png) == shot)
    precondition(c.model.floating != nil && setup.received)
    setup.toggle(false)
    put(second)
    try await Task.sleep(for: .milliseconds(260))
    precondition(c.model.all.count == 1)
    setup.toggle(true)
    try await Task.sleep(for: .milliseconds(240))
    precondition(c.model.all.count == 1)
    c.model.autoCopy = false
    put(second)
    try await Task.sleep(for: .milliseconds(500))
    precondition(c.model.all.count == 2 && c.model.history!.restore().count == 2)
    precondition(GrabView.dragItems(c.model.all, bounds: .zero).count == 2)
    precondition(Transfer.prepare(c.model.all.map(\.file))?.map(\.bytes) == [second, shot])
    setup.stop()
    print(
      "PASS real timer, toggle, no clipboard echo with Auto-Copy on or off, preview, drag and history"
    )
    cache.clean(now: .now.addingTimeInterval(86000))
    precondition(files.allSatisfy(\.current))
    cache.clean(now: .now.addingTimeInterval(87000))
    setup.removeExpired()
    precondition(c.model.all.isEmpty && files.allSatisfy { !$0.current } && original.current)
    let recipe = try ClipShortcut.workflow()
    let flow =
      try PropertyListSerialization.propertyList(from: recipe, format: nil) as! [String: Any]
    let actions = flow["WFWorkflowActions"] as! [[String: Any]]
    precondition(
      actions.count == 1
        && actions[0]["WFWorkflowActionIdentifier"] as? String == "is.workflow.actions.setclipboard"
    )
    let parameters = actions[0]["WFWorkflowActionParameters"] as! [String: Any]
    precondition(parameters["WFLocalOnly"] as? Bool == false)
    let input = parameters["WFInput"] as! [String: Any]
    precondition((input["Value"] as? [String: String])?["Type"] == "ExtensionInput")
    if ProcessInfo.processInfo.environment["TRAY_CHECK_SIGNING"] == "1" {
      let signDir = root.appendingPathComponent("signed")
      try fm.createDirectory(at: signDir, withIntermediateDirectories: false)
      let signed = try ClipShortcut.signAndSave(in: signDir)
      let bytes = try Data(contentsOf: signDir.appendingPathComponent(signed))
      precondition(bytes.starts(with: Data("AEA1".utf8)))
      print("PASS signed test shortcut, temporary destination")
    }
    let name = try ClipShortcut.save(recipe, in: root)
    let other = try ClipShortcut.save(shot, in: root)
    precondition(
      name != other && (try? Data(contentsOf: root.appendingPathComponent(name))) == recipe)
    print(
      "PASS 24h expiration, symlink rejection, unrelated files preserved, one-action shortcut and no overwrite"
    )
  }
}
