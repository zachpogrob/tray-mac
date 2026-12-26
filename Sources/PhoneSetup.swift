import SwiftUI

extension Controller {
  @objc func showPhoneSetup() {
    guard welcome == nil, started else { return }
    if phoneWindow == nil {
      closePreview()
      phoneSetup.open()
      let w = panel(
        CGSize(width: 460, height: 560), PhoneSetupView(setup: phoneSetup, model: model))
      phoneWindow = w
      w.acceptsKeys = true
      w.animationBehavior = .none
      w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
      placePhoneSetup()
    }
    phoneWindow?.makeKeyAndOrderFront(nil)
  }
  func placePhoneSetup() {
    guard let window = phoneWindow, let screen else { return }
    let frame = screen.visibleFrame
    window.setFrameOrigin(
      NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
  }
}

@MainActor final class PhoneSetup: ObservableObject {
  enum Page: Int { case intro, scripts, add, trigger, test, success, manage }
  enum Help { case privacy, files, steps, trust, trouble, stop }
  typealias Issue = PhonePairing.Issue
  weak var owner: Controller?
  var store = PhonePairing.standard()
  @Published var page = Page.intro
  @Published var help: Help?
  @Published var issue: Issue?
  @Published var ready = false
  @Published var busy = false
  @Published var connected = false
  @Published var preview: CGImage?
  private var work: Task<Void, Never>?
  private let pairedID = "pairedPhoneID"
  private let paused = "phoneReceiverPaused"
  init(owner: Controller) { self.owner = owner }

  func restore() {
    #if TESTS
      guard store.local != PhonePairing.standard().local else { return }
    #endif
    guard let owner, !owner.preferences.bool(forKey: paused) else { return }
    if store.legacy
      || (store.record.map { owner.preferences.string(forKey: pairedID) == $0.id.uuidString }
        == true)
    {
      connected = true
      listen()
    }
  }
  func open() {
    help = nil
    if connected {
      page = .manage
      checkAddress()
    } else if store.legacy {
      page = .manage
    } else if store.exists {
      page = .scripts
      prepare()
    } else {
      issue = nil
      page = .intro
    }
  }
  func close() {
    if !connected { stopListening() }
    owner?.phoneWindow?.orderOut(nil)
    owner?.phoneWindow = nil
    preview = nil
    help = nil
  }
  func back() {
    if help != nil {
      help = nil
      return
    }
    if page == .test { stopListening() }
    issue = nil
    page = Page(rawValue: page.rawValue - 1) ?? .intro
  }
  func next() {
    switch page {
    case .intro:
      page = .scripts
      prepare()
    case .scripts: page = .add
    case .add: if ready { page = .trigger }
    case .trigger:
      if ready {
        page = .test
        listen()
      }
    case .success, .manage: close()
    case .test: break
    }
  }
  func retry() {
    issue = nil
    if connected && !PhoneReceiver.valid(store.receiver) {
      loadReceiver()
      return
    }
    if page == .test || connected {
      stopListening()
      listen()
    } else {
      prepare()
    }
  }
  private func checkAddress() {
    if let record = store.record, (try? PhonePairing.address()) != record.address {
      issue = .address
    } else if issue == .address {
      issue = nil
    }
  }
  private func loadReceiver() {
    guard !busy else { return }
    busy = true
    let pairing = store
    work = Task {
      defer {
        busy = false
        work = nil
      }
      do {
        try await pairing.installReceiver()
        if connected { listen() }
      } catch { issue = .receiver }
    }
  }
  private func prepare() {
    guard !busy, !connected else { return }
    busy = true
    ready = false
    issue = nil
    let pairing = store
    work = Task {
      defer {
        busy = false
        work = nil
      }
      do {
        try await Task.detached(priority: .userInitiated) {
          try await pairing.installReceiver()
          let record = try pairing.record ?? pairing.create()
          guard try PhonePairing.address() == record.address else { throw Issue.address }
          for _ in 0..<60 {
            if try pairing.uploaded(record) { return }
            try await Task.sleep(for: .seconds(1))
          }
          throw Issue.upload
        }.value
        ready = true
      } catch { issue = error as? Issue ?? .local }
    }
  }
  private func stopListening() {
    owner?.phoneLink?.stop()
    owner?.phoneLink = nil
  }
  private func listen() {
    guard let owner, owner.phoneLink == nil else { return }
    guard store.validKeys else {
      issue = .damaged
      return
    }
    checkAddress()
    if !connected && issue != nil { return }
    guard FileManager.default.isWritableFile(atPath: owner.folders.downloads.path) else {
      issue = .downloads
      return
    }
    let helper = store.receiver
    guard PhoneReceiver.valid(helper) else {
      if connected { loadReceiver() } else { issue = .receiver }
      return
    }
    let link = PhoneLink(
      directory: store.local, helper: helper, destination: owner.folders.downloads,
      address: store.record?.address, verified: PhoneReceiver.valid
    ) { [weak self] item in
      guard let self, let c = self.owner else { return }
      if c.welcome?.playing == true { c.finishWelcome() }
      c.model.receive([item], phone: true)
      c.track()
      self.issue = nil
      guard !self.connected, self.page == .test, let record = self.store.record else { return }
      self.connected = true
      c.preferences.set(record.id.uuidString, forKey: self.pairedID)
      c.preferences.removeObject(forKey: self.paused)
      self.preview = item.image
      self.help = nil
      self.page = .success
      c.item.menu = c.trayMenu()
    }
    owner.phoneLink = link
    link.unavailable = { [weak self] in self?.issue = .listener }
    link.start()
  }
  func setCopy(_ value: Bool) {
    guard let c = owner, c.model.autoCopy != value else { return }
    c.toggleAutoCopy(c.item.menu?.item(withTitle: "Auto-Copy") ?? NSMenuItem())
  }
  func resumeLegacy() {
    guard store.legacy, let c = owner else { return }
    c.preferences.removeObject(forKey: paused)
    connected = true
    issue = nil
    listen()
    c.item.menu = c.trayMenu()
  }
  func disconnect() {
    guard !busy, let c = owner else { return }
    stopListening()
    connected = false
    ready = false
    help = nil
    preview = nil
    c.preferences.set(true, forKey: paused)
    c.preferences.removeObject(forKey: pairedID)
    c.item.menu = c.trayMenu()
    issue = nil
    // Legacy beta shortcuts share a folder. A pause leaves those files untouched.
    if store.legacy {
      page = .manage
      return
    }
    let pairing = store
    busy = true
    work = Task {
      defer {
        busy = false
        work = nil
      }
      do {
        try await Task.detached { try pairing.revoke() }.value
        page = .intro
      } catch { issue = error as? Issue ?? .local }
    }
  }
}
