import AppKit
import ScreenCaptureKit

// Explicitly launched by check-setup.sh. Synthetic events target only this test window.
@main struct SetupChecks {
  struct Failure: Error {
    let step: String
    init(_ s: String) { step = s }
  }
  static func send(_ image: URL, pairing: PhonePairing, record: PhonePairing.Record) async throws
    -> Bool
  {
    try await Task.detached {
      let dir = pairing.local.deletingLastPathComponent()
      let key = try String(
        contentsOf: pairing.local.appendingPathComponent("host.pub"), encoding: .utf8)
      try ("[\(record.address)]:52397 " + key).write(
        to: dir.appendingPathComponent("known"), atomically: true, encoding: .utf8)
      let ask = dir.appendingPathComponent("ask")
      try "#!/bin/sh\nexec /bin/cat \"$PAIR_FILE\"\n".write(
        to: ask, atomically: true, encoding: .utf8)
      chmod(ask.path, 0o700)
      defer { try? FileManager.default.removeItem(at: ask) }
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
      p.currentDirectoryURL = dir
      p.arguments = [
        "-F", "/dev/null", "-T", "-o", "UserKnownHostsFile=./known", "-o",
        "GlobalKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=yes", "-o",
        "PreferredAuthentications=password", "-o", "ConnectTimeout=4", "-p", "52397",
        "tray@" + record.address, "tray-image-v2",
      ]
      p.environment = [
        "SSH_ASKPASS_REQUIRE": "force", "SSH_ASKPASS": ask.path, "DISPLAY": "test",
        "PAIR_FILE": pairing.urls(record)[0].path, "PATH": "/usr/bin:/bin",
      ]
      let f = try FileHandle(forReadingFrom: image)
      defer { try? f.close() }
      p.standardInput = f
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      try p.run()
      p.waitUntilExit()
      return p.terminationStatus == 0
    }.value
  }
  @MainActor static func main() throws {
    guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--test-icloud",
      Bundle.main.bundleIdentifier?.hasPrefix("local.TrayPhoneTest.") == true
    else { exit(2) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let c = Controller()
    let fm = FileManager.default
    let site = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let downloads = site.appendingPathComponent("Downloads", isDirectory: true)
    let again = fm.fileExists(atPath: site.appendingPathComponent("restart").path)
    if !again { try fm.createDirectory(at: downloads, withIntermediateDirectories: false) }
    let suite = Bundle.main.bundleIdentifier! + ".Checks"
    c.preferences = UserDefaults(suiteName: suite)!
    c.folders = Folders(mac: downloads, downloads: downloads)
    c.mockFinderPermission = { _ in -1743 }
    let board = NSPasteboard.withUniqueName()
    c.model.clipboard = board
    let setup = c.phoneSetup
    let base = PhonePairing.standard()
    let store = PhonePairing(
      local: site.appendingPathComponent("Phone"), cloud: base.cloud, name: "Tray Mac2 Test")
    setup.store = store
    app.delegate = c
    Task { @MainActor in
      var output =
        (try? String(contentsOf: site.appendingPathComponent("result"), encoding: .utf8)) ?? ""
      var restart = false
      func log(_ msg: String) {
        output += msg + "\n"
        try? output.write(
          to: site.appendingPathComponent("result"), atomically: true, encoding: .utf8)
      }
      @MainActor func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
      @MainActor func check(_ ok: Bool, _ task: String) throws { if !ok { throw Failure(task) } }
      @MainActor func until(_ step: String, _ predicate: () -> Bool) async throws {
        for _ in 0..<900 {
          if predicate() { return }
          if let issue = setup.issue { throw Failure(step + " " + issue.title) }
          await wait(100)
        }
        throw Failure(step + " timeout")
      }
      @MainActor func capture(_ label: String) async throws {
        await wait(390)
        guard let win = c.phoneWindow else { throw Failure("no window") }
        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: { $0.windowID == win.windowNumber }) else {
          throw Failure("window not in process")
        }
        let config = SCStreamConfiguration()
        config.width = 460
        config.height = 560
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: config)
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        try png.write(to: site.appendingPathComponent(label + ".png"))
      }
      @MainActor func click(_ x: CGFloat = 230, _ y: CGFloat = 106) async throws {
        guard let w = c.phoneWindow else { throw Failure("missing setup") }
        await wait(220)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
          let e = NSEvent.mouseEvent(
            with: kind, location: NSPoint(x: x, y: y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
          w.sendEvent(e)
          await wait(45)
        }
      }
      @MainActor func run() async throws {
        await wait(500)
        let image = Bundle.main.resourceURL!.appendingPathComponent("Tour/p4.jpg")
        let data = try Data(contentsOf: image)
        let before = board.changeCount
        if !again {
          try check(
            c.welcome?.phase == .intro && !store.exists && c.phoneLink == nil, "fresh start")
          c.setUpFolders()
          try await until("welcome") { c.welcome?.playing == true }
          c.finishWelcome()
          let name = "iPhone Screenshots…"
          guard let item = c.item.menu?.item(withTitle: name), let action = item.action else {
            throw Failure("menu missing")
          }
          try check(app.sendAction(action, to: item.target, from: item), "open from menu")
          try await capture("intro")
          try await click(230, 67)
          try check(c.phoneWindow == nil && !store.exists, "Not Now")
          log("PASS fresh preferences, first launch, menu and Not Now")
          do {
            try await store.installReceiver { _, _ in (200, Data("invalid".utf8)) }
            throw Failure("accepted unexpected receiver")
          } catch PhonePairing.Issue.receiver {}
          try check(!fm.fileExists(atPath: store.receiver.path), "rejected receiver left on disk")
          let verified = site.deletingLastPathComponent().appendingPathComponent("tray-receive")
          try await store.installReceiver { _, _ in (200, try Data(contentsOf: verified)) }
          try check(PhoneReceiver.valid(store.receiver), "receiver validation")
          log("PASS rejected altered receiver, installed pinned release helper")
          setup.store = PhonePairing(
            local: store.local, cloud: site.appendingPathComponent("missing"), name: store.name)
          c.showPhoneSetup()
          try await click()
          try await click()
          try check(
            setup.issue == .cloud && !store.exists && c.phoneLink == nil, "missing iCloud Drive")
          try await capture("missing")
          setup.store = store
          try await click()
          try check(setup.busy || setup.ready, "retry")
          setup.back()
          log("PASS missing iCloud, no keys left and retry")
          try check(setup.page == .scripts, "Set Up iPhone")
          try await capture("scripts")
          try await click(230, 67)
          try check(setup.help == .privacy, "privacy link")
          setup.back()
          try await click()
          try check(setup.page == .add, "Continue")
          if !setup.ready {
            setup.next()
            try check(setup.page == .add, "sync gate")
          }
          try await until("iCloud upload") { setup.ready }
          guard let record = store.record else { throw Failure("no pairing") }
          try check(try store.uploaded(record), "sync validation")
          let flow = try store.workflow(host: record.address, id: record.id)
          let plist =
            try PropertyListSerialization.propertyList(from: flow, format: nil) as! [String: Any]
          let actions = plist["WFWorkflowActions"] as! [[String: Any]]
          let params = actions.map { $0["WFWorkflowActionParameters"] as! [String: Any] }
          try check(
            params[1]["WFGetFilePath"] as? String == record.folder + "/Pair.txt"
              && params[3]["WFSSHHost"] as? String == record.address
              && params[3]["WFSSHScript"] as? String == "tray-image-v2", "template")
          log("PASS signed shortcut, unique path, receiver address and both uploads")
          try await capture("add")
          setup.help = .files
          try await capture("files")
          do {
            _ = try store.create()
            throw Failure("overwrote an existing pairing")
          } catch PhonePairing.Issue.damaged {}
          try check(store.record?.id == record.id, "existing pairing unchanged")
          setup.back()
          setup.close()
          c.showPhoneSetup()
          try await until("resume") { setup.ready }
          try check(store.record?.id == record.id && setup.page == .scripts, "resume setup")
          try await click()
          try await click()
          try check(setup.page == .trigger, "I added it")
          try await capture("trigger")
          try await click()
          try check(
            setup.page == .test && !setup.connected && c.phoneLink != nil, "Test the connection")
          try await capture("test")
          try await click(230, 67)
          try check(setup.help == .trouble, "troubleshooting")
          setup.back()
          try check(!setup.connected && setup.page == .test, "no false success")
          setup.back()
          try check(c.phoneLink == nil && setup.page == .trigger, "back from waiting")
          await wait(400)
          setup.next()
          await wait(550)
          try check(try await send(image, pairing: store, record: record), "encrypted receive")
          try await until("confirmed") { setup.page == .success }
          try check(
            setup.connected && c.model.groups.count == 1 && board.changeCount == before,
            "Auto-Copy off")
          try await capture("success")
          log("PASS resume, back, receiver, actual image delivery, Auto-Copy off")
          try await click(360, 166)
          setup.close()
          c.showPhoneSetup()
          try check(
            setup.page == .manage && c.model.autoCopy
              && c.preferences.bool(forKey: Controller.autoCopyKey), "reopen and Auto-Copy on")
          try await capture("manage")
          try check(c.preferences.synchronize(), "persist preferences")
          try Data().write(to: site.appendingPathComponent("restart"))
          log("PASS ready for app relaunch")
          restart = true
          return
        }
        guard let record = store.record else { throw Failure("no saved record") }
        try check(
          setup.connected && c.phoneLink != nil && c.model.autoCopy && c.welcome == nil,
          "restore after relaunch")
        try await until("restore previous original") { c.model.groups.count == 1 }
        c.showPhoneSetup()
        await wait(650)
        try check(try await send(image, pairing: store, record: record), "encrypted repeat")
        try await until("auto-copy") { board.changeCount != before }
        guard let shot = c.model.floating?.shots.first else { throw Failure("sticky preview") }
        try check(
          shot.phone && c.model.groups.count == 2
            && board.data(forType: .init("public.jpeg")) == data, "clipboard and groups")
        try check(try Data(contentsOf: shot.file.url) == data, "original bytes")
        log("PASS saved pairing, second transfer, sticky preview, file and clipboard byte match")
        try await click(230, 67)
        try check(setup.help == .stop, "disconnect button")
        try await capture("stop")
        try await click()
        try await until("disconnect") { setup.page == .intro && !setup.busy }
        try check(
          !setup.connected && c.phoneLink == nil && !store.exists
            && store.urls(record).allSatisfy { !fm.fileExists(atPath: $0.path) }
            && shot.file.current, "cleanup and original retained")
        log("PASS complete, disconnected and removed disposable pairing")
      }
      log("START isolated phone setup")
      do { try await run() } catch {
        if let f = error as? Failure {
          log("FAIL " + f.step)
        } else {
          log("FAIL \((error as NSError).domain) \((error as NSError).code)")
        }
        if let issue = setup.issue { log("Issue " + issue.title) }
        if c.phoneWindow != nil { try? await capture("failed") }
      }
      c.phoneLink?.stop()
      if !restart && store.record != nil { try? store.revoke() }
      setup.close()
      c.intake?.stop()
      if !restart { c.preferences.removePersistentDomain(forName: suite) }
      board.releaseGlobally()
      app.terminate(nil)
    }
    app.run()
  }
}
