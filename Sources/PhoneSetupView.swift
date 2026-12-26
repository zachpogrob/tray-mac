import SwiftUI

struct PhoneSetupView: View {
  @ObservedObject var setup: PhoneSetup
  @ObservedObject var model: Model
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var name: String { setup.store.name }
  private var page: PhoneSetup.Page { setup.page }
  private var guide: Bool { (1...4).contains(page.rawValue) }
  private var showIssue: Bool { setup.issue != nil && page != .scripts }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        if setup.help != nil || (guide && !showIssue) {
          control("chevron.left", "Back", setup.back)
        }
        Spacer()
        control("xmark", "Close", setup.close).keyboardShortcut(.cancelAction)
      }.overlay {
        if guide && setup.help == nil && !showIssue {
          VStack(spacing: 5) {
            Text("Step \(page.rawValue) of 4").font(.system(size: 12, weight: .medium))
            HStack(spacing: 4) {
              ForEach(1...4, id: \.self) { i in
                Capsule().fill(i <= page.rawValue ? actionBlue : Color.black.opacity(0.1)).frame(
                  width: 16, height: 3)
              }
            }
          }.foregroundStyle(.secondary)
        }
      }.frame(height: 32).padding(.horizontal, 14).padding(.top, 12)
      VStack(spacing: 0) {
        if let help = setup.help {
          details(help)
        } else if setup.busy && !guide {
          Spacer()
          ProgressView()
          Spacer()
        } else if let issue = setup.issue, showIssue {
          problem(issue)
        } else if guide {
          instruction
        } else if page == .intro {
          intro
        } else {
          result
        }
      }.padding(.horizontal, 30).padding(.bottom, 18)
    }
    .font(.system(size: 15)).multilineTextAlignment(.center).tint(actionBlue)
    .frame(width: 402, height: 494)
    .background(.white.opacity(0.55), in: .rect(cornerRadius: 30))
    .glassEffect(.regular, in: .rect(cornerRadius: 30))
    .shadow(color: .black.opacity(0.19), radius: 13, y: 7)
    .environment(\.colorScheme, .light)
    .animation(reduced ? nil : .easeOut(duration: 0.18), value: page)
    .frame(width: 460, height: 560)
  }
  private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
        .frame(width: 28, height: 28).background(.black.opacity(0.055), in: Circle())
    }.buttonStyle(Tactile()).accessibilityLabel(label)
  }
  private func primary(
    _ title: String, enabled: Bool = true, danger: Bool = false, _ act: @escaping () -> Void
  ) -> some View {
    Button(action: act) {
      Text(title).fontWeight(.semibold).foregroundStyle(.white).frame(maxWidth: .infinity).frame(
        height: 42
      )
      .background(danger ? Color.red : actionBlue, in: Capsule())
    }.buttonStyle(Tactile()).disabled(!enabled).opacity(enabled ? 1 : 0.6)
  }
  private func link(_ title: String, _ act: @escaping () -> Void) -> some View {
    Button(title, action: act).buttonStyle(.plain).font(.system(size: 13, weight: .medium))
      .foregroundStyle(actionBlue).frame(height: 34)
  }
  private func heading(_ title: String, _ body: Text) -> some View {
    VStack(spacing: 9) {
      Text(title).font(.system(size: 25, weight: .bold)).tracking(-0.6).minimumScaleFactor(0.9)
      body.foregroundStyle(.black.opacity(0.7)).lineSpacing(3).fixedSize(
        horizontal: false, vertical: true)
    }
  }
  private func row(_ symbol: String, _ title: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: symbol).foregroundStyle(actionBlue).frame(width: 20)
      Text(title).font(.system(size: 14))
      Spacer(minLength: 0)
    }
  }
  private var icon: some View {
    Image(nsImage: NSApplication.shared.applicationIconImage).resizable().scaledToFit()
  }
  @ViewBuilder private var intro: some View {
    HStack(spacing: 13) {
      PhoneSample(asset: "p5").frame(width: 48, height: 98)
      HStack(spacing: 5) {
        ForEach(1...3, id: \.self) { i in
          Circle().fill(actionBlue.opacity(Double(i) * 0.3)).frame(width: 5, height: 5)
        }
      }
      VStack(spacing: 0) {
        icon.frame(width: 48, height: 48).frame(width: 112, height: 72)
          .background(
            LinearGradient(
              colors: [.cyan.opacity(0.35), .blue.opacity(0.72)], startPoint: .topLeading,
              endPoint: .bottomTrailing)
          )
          .clipShape(.rect(cornerRadius: 7)).overlay(
            RoundedRectangle(cornerRadius: 7).strokeBorder(.black, lineWidth: 3))
        Capsule().fill(.gray.gradient).frame(width: 130, height: 5)
      }
    }.frame(height: 108).shadow(color: .black.opacity(0.13), radius: 6, y: 4).accessibilityHidden(
      true)
    Spacer()
    heading(
      "iPhone Screenshots", Text("Every new screenshot will go automatically to your Mac and Tray.")
    )
    Spacer()
    VStack(spacing: 12) {
      row("iphone", "iPhone with iOS 27 or later")
      row("wifi", "Both devices on the same Wi-Fi")
      row("icloud", "Same Apple Account with iCloud Drive on")
    }.padding(16).background(.white.opacity(0.6), in: .rect(cornerRadius: 17))
    Spacer()
    Text("Setup downloads a 4 MB receiver from GitHub.")
      .font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 8)
    primary("Set Up iPhone", setup.next)
    link("Not Now", setup.close)
  }
  @ViewBuilder private var instruction: some View {
    Spacer()
    switch page {
    case .scripts:
      heading(
        "Allow the shortcut to run",
        Text("On your iPhone, open **Settings → Apps**.\nTap **Shortcuts → Advanced**."))
    case .add:
      heading(
        "Add the shortcut",
        setup.ready
          ? Text("In **Files** on your iPhone, search iCloud Drive\nfor **\(name)**.")
          : Text("Tray is adding two files to the Shortcuts folder in your iCloud Drive."))
    case .trigger:
      heading(
        "Set up automatic sending",
        Text("In **Shortcuts**, open **\(name)**.\nChoose **Edit → Automation**."))
    default:
      heading(
        "Take a screenshot",
        Text("Try the Weather app on your iPhone.\nLet the preview disappear. No need to share."))
    }
    Spacer()
    Group {
      if page == .add && !setup.ready {
        VStack(spacing: 12) {
          ProgressView()
          Text("Preparing your shortcut…").foregroundStyle(.secondary)
        }
      } else {
        PhoneDiagram(page: page, name: name).id(page)
      }
    }.frame(maxWidth: .infinity).frame(height: 162).background(
      .blue.opacity(0.1), in: .rect(cornerRadius: 19))
    Spacer()
    Group {
      switch page {
      case .scripts:
        Text(
          "Turn on **Allow Running Scripts** for the encrypted transfer. This setting affects all shortcuts."
        )
      case .add:
        if setup.ready {
          Text("Tap **\(name).shortcut**, then **Add Shortcut**.")
        } else {
          Text("The shortcut and its private pairing file need to finish syncing first.")
        }
      case .trigger: Text("Choose **Screenshot**, select **Photos** only,\nthen tap **Done**.")
      default:
        VStack(spacing: 2) {
          Text("Your iPhone may ask for permission.")
          Button("What should I allow?") { setup.help = .trust }.buttonStyle(.plain)
            .foregroundStyle(actionBlue)
        }
      }
    }.font(.system(size: 14)).lineSpacing(3).frame(height: 54)
    Spacer()
    switch page {
    case .scripts:
      primary("Continue", setup.next)
      link("Why is this needed?") { setup.help = .privacy }
    case .add:
      primary("I added it", enabled: setup.ready, setup.next)
      link("Can’t find it?") { setup.help = .files }
    case .trigger:
      primary("Test the connection", setup.next)
      link("Show me the steps") { setup.help = .steps }
    default:
      HStack {
        ProgressView().controlSize(.small)
        Text("Waiting for your first screenshot…").font(.system(size: 14, weight: .medium))
      }.frame(height: 42)
      link("Nothing happened?") { setup.help = .trouble }
    }
  }
  @ViewBuilder private var result: some View {
    Spacer()
    Group {
      if let image = setup.preview {
        Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(
          .rect(cornerRadius: 10))
      } else {
        icon
      }
    }.frame(height: 110).shadow(color: .black.opacity(0.12), radius: 7, y: 4)
      .overlay(alignment: .bottomTrailing) {
        Image(systemName: setup.connected ? "checkmark.circle.fill" : "pause.circle.fill")
          .font(.system(size: 31)).foregroundStyle(setup.connected ? Color.green : .gray, .white)
          .offset(x: 8, y: 4)
      }
    Spacer()
    if page == .success {
      heading("Your screenshot arrived", Text("It’s in Tray and saved in Downloads."))
    } else if setup.connected {
      heading(
        "iPhone connected",
        Text("Screenshots saved to Photos arrive here when both devices are on the same Wi-Fi."))
    } else {
      heading("iPhone paused", Text("Resume to use your existing shortcut."))
    }
    Spacer()
    HStack {
      VStack(alignment: .leading, spacing: 4) {
        Text("Auto-Copy").fontWeight(.semibold)
        Text("For iPhone, Mac and AirDrop").font(.system(size: 13)).foregroundStyle(.secondary)
      }
      Spacer()
      Toggle("Auto-Copy", isOn: Binding(get: { model.autoCopy }, set: setup.setCopy)).labelsHidden()
        .toggleStyle(.switch)
    }.padding(16).background(.white.opacity(0.6), in: .rect(cornerRadius: 17))
    Spacer()
    primary("Done", setup.close)
    if page == .manage {
      if !setup.connected {
        link("Resume", setup.resumeLegacy)
      } else {
        link(setup.store.legacy ? "Pause iPhone…" : "Disconnect iPhone…") { setup.help = .stop }
      }
    }
  }
  @ViewBuilder private func problem(_ issue: PhoneSetup.Issue) -> some View {
    Spacer()
    Image(systemName: "exclamationmark.circle").font(.system(size: 45)).foregroundStyle(actionBlue)
      .padding(.bottom, 24)
    heading(issue.title, Text(issue.message))
    Spacer()
    primary("Try Again", setup.retry)
    if setup.store.record != nil || setup.store.legacy {
      link("Stop setup…") { setup.help = .stop }
    } else {
      link("Close", setup.close)
    }
  }
  private func info(_ h: PhoneSetup.Help) -> (String, [String]) {
    switch h {
    case .files:
      return (
        "Find the shortcut",
        [
          "In Files, tap Browse → iCloud Drive → Shortcuts.",
          "Open \(setup.store.record?.folder ?? "the new Tray folder") and tap \(name).shortcut.",
          "Keep Pair.txt private and in place. If the files are missing, check iCloud Drive on both devices and give it a minute to sync.",
        ]
      )
    case .privacy:
      return (
        "Why allow scripts?",
        [
          "Apple calls the encrypted transfer “Run Script over SSH.” You don’t need to enable Remote Login on your Mac.",
          "This setting applies to all shortcuts. Only run shortcuts you trust.",
          "Prefer to leave it off? You can still use AirDrop with Tray.",
        ]
      )
    case .steps:
      return (
        "In Shortcuts",
        [
          "Open \(name) and choose Edit.", "Tap Automation, then Screenshot.",
          "Under “When I save a screenshot”, leave only Photos selected.",
          "Choose Run Immediately if shown and tap Done.",
        ]
      )
    case .trust:
      return (
        "Check the connection",
        [
          "Only allow \(name) to access the screenshot, local network and Pair.txt when prompted.",
          "If asked to trust a server, match its address and fingerprint to this Mac. Cancel if either differs. Never enter your Mac password.",
        ]
      )
    case .trouble:
      return (
        "Still waiting?",
        [
          "Keep Tray open and both devices on the same Wi-Fi.",
          "Check that \(name) runs when a screenshot is saved to Photos.",
          "Check for permission prompts. Take a new screenshot and let the preview disappear.",
        ]
      )
    case .stop:
      return (
        "Stop sending screenshots",
        [
          "On your iPhone, turn off the screenshot automation in Shortcuts.",
          setup.store.legacy
            ? "This pauses the receiver and keeps your existing pairing."
            : "Disconnecting removes this Mac’s pairing. Your screenshots stay in Downloads.",
        ]
      )
    }
  }
  @ViewBuilder private func details(_ h: PhoneSetup.Help) -> some View {
    let (title, rows) = info(h)
    Spacer()
    Text(title).font(.system(size: 23, weight: .bold))
    Spacer()
    VStack(alignment: .leading, spacing: 16) {
      ForEach(rows.indices, id: \.self) { i in
        HStack(alignment: .top, spacing: 11) {
          Text("\(i+1)").font(.system(size: 13, weight: .semibold)).foregroundStyle(actionBlue)
            .frame(width: 22, height: 22).background(.blue.opacity(0.1), in: Circle())
          Text(rows[i]).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
      }
      if h == .trust {
        Text(
          [setup.store.record?.address, setup.store.fingerprint].compactMap { $0 }.joined(
            separator: "\n")
        )
        .font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(10)
        .background(.white.opacity(0.7), in: .rect(cornerRadius: 10))
      }
    }.multilineTextAlignment(.leading).font(.system(size: 14))
    Spacer()
    if h == .stop {
      primary(
        setup.store.legacy ? "Pause iPhone" : "Disconnect iPhone", enabled: !setup.busy,
        danger: true, setup.disconnect)
      link("Cancel", setup.back)
    } else {
      primary(h == .trouble ? "Try Again" : "Got it") {
        setup.back()
        if h == .trouble { setup.retry() }
      }
      if h == .files && setup.store.record != nil && !setup.busy {
        link("Stop setup…") { setup.help = .stop }
      }
    }
  }
}

private struct PhoneSample: View {
  let asset: String
  var body: some View {
    if let url = Bundle.main.resourceURL?.appendingPathComponent("Tour/\(asset).jpg"),
      let image = NSImage(contentsOf: url)
    {
      Image(nsImage: image).resizable().scaledToFill().clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black, lineWidth: 2.5))
    }
  }
}
private struct PhoneDiagram: View {
  let page: PhoneSetup.Page
  let name: String
  @State private var frame = 0
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var count: Int { page == .trigger ? 3 : (page == .add ? 2 : 1) }
  var body: some View {
    Group {
      if page == .test {
        HStack(spacing: 9) {
          Image(systemName: "arrow.right").offset(y: -22)
          PhoneSample(asset: "p4").frame(width: 63, height: 134)
          Image(systemName: "arrow.left").offset(y: -12)
        }.font(.title3.bold()).foregroundStyle(actionBlue)
      } else {
        VStack(spacing: 9) {
          Capsule().frame(width: 53, height: 13).padding(.top, 7)
          Text(title).font(.system(size: 14, weight: .semibold))
          HStack(spacing: 8) { content }
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 11).frame(
              width: 241, height: 41
            )
            .background(.white, in: .rect(cornerRadius: 12))
            .overlay(
              RoundedRectangle(cornerRadius: 12).strokeBorder(
                actionBlue.opacity(0.8), lineWidth: 1.5)
            )
            .id(frame)
          HStack(spacing: 4) {
            if count > 1 {
              ForEach(0..<count, id: \.self) { i in
                Circle().fill(i == frame ? actionBlue : .gray.opacity(0.3)).frame(
                  width: 5, height: 5)
              }
            }
          }.frame(height: 8)
        }.frame(width: 270, height: 135, alignment: .top)
          .background(Color(white: 0.96)).clipShape(
            .rect(topLeadingRadius: 28, topTrailingRadius: 28)
          )
          .overlay(
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).strokeBorder(
              .black.opacity(0.85), lineWidth: 3)
          )
          .offset(y: 19).shadow(color: .black.opacity(0.12), radius: 6)
      }
    }.frame(maxWidth: .infinity).frame(height: 162).clipShape(.rect(cornerRadius: 19))
      .accessibilityHidden(true)
      .task {
        guard count > 1, !reduced else { return }
        while !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(2150)) } catch { return }
          withAnimation(.easeInOut(duration: 0.2)) { frame = (frame + 1) % count }
        }
      }
  }
  private var title: String {
    switch page {
    case .scripts: return "Advanced"
    case .add: return frame == 0 ? "iCloud Drive" : name
    default: return [name, "Automation", "Screenshot"][frame]
    }
  }
  @ViewBuilder private var content: some View {
    switch page {
    case .scripts:
      Text("Allow Running Scripts")
      Spacer()
      Circle().fill(.white).frame(width: 18, height: 18).padding(2).frame(
        width: 36, alignment: .trailing
      ).background(.green, in: Capsule())
    case .add:
      if frame == 0 {
        Image(systemName: "square.stack.3d.up.fill").foregroundStyle(actionBlue)
        Text(name + ".shortcut").lineLimit(1).minimumScaleFactor(0.8)
        Spacer()
      } else {
        Text("Add Shortcut").bold().foregroundStyle(.white).frame(width: 205, height: 30)
          .background(actionBlue, in: Capsule())
      }
    default:
      Image(systemName: ["bolt.fill", "camera.viewfinder", "photo"][frame]).foregroundStyle(
        actionBlue)
      Text(["Automation", "Screenshot", "Photos"][frame])
      Spacer()
      Image(systemName: frame == 2 ? "checkmark" : "chevron.right").foregroundStyle(actionBlue)
    }
  }
}
