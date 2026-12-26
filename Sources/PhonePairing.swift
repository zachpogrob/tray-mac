import CryptoKit
import Foundation

struct PhonePairing: Sendable {
  enum Issue: Error {
    case receiver, wifi, cloud, signing, upload, local, address, listener, downloads, damaged
    var title: String {
      switch self {
      case .receiver: return "Check the iPhone receiver"
      case .wifi: return "Connect to Wi-Fi"
      case .cloud: return "Check iCloud Drive"
      case .signing: return "Couldn’t sign the shortcut"
      case .upload: return "Still waiting for iCloud"
      case .address: return "Your Mac’s address changed"
      case .listener: return "Can’t receive screenshots"
      case .downloads: return "Check Downloads access"
      case .damaged: return "Check your pairing"
      case .local: return "Couldn’t finish setup"
      }
    }
    var message: String {
      switch self {
      case .receiver:
        return
          "Tray couldn’t download or verify the receiver. Check your internet connection and try again."
      case .wifi: return "Join a private Wi-Fi network on this Mac and your iPhone, then try again."
      case .cloud:
        return
          "Turn on iCloud Drive and Shortcuts in iCloud on both devices. Open Shortcuts once on your Mac, then retry."
      case .signing:
        return
          "Tray needs Apple to sign the shortcut. Check your internet connection and open Shortcuts on this Mac, then retry."
      case .upload:
        return
          "Check that iCloud Drive is syncing on your Mac. The shortcut and pairing file both need to finish uploading."
      case .address:
        return
          "Return to your original Wi-Fi or disconnect and set up your iPhone again with a new shortcut."
      case .listener:
        return
          "Check Wi-Fi and allow Tray in System Settings → Privacy & Security → Local Network. Quit any other copy of Tray."
      case .downloads:
        return
          "Allow Tray to use Downloads in System Settings → Privacy & Security → Files & Folders. Then check folders again."
      case .damaged:
        return "The pairing files are missing or changed. Disconnect and set up your iPhone again."
      case .local: return "Make sure this Mac has space to save files, then try again."
      }
    }
  }
  struct Record: Codable, Sendable {
    let id: UUID
    let address: String
    let shortcutDigest: Data
    static func folder(for id: UUID) -> String { "Tray-" + id.uuidString.prefix(8) }
    var folder: String { Self.folder(for: id) }
  }
  let local: URL
  let cloud: URL
  let name: String
  static func standard() -> Self {
    let fm = FileManager.default
    return Self(
      local: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tray/Phone"),
      cloud: fm.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Mobile Documents/iCloud~is~workflow~my~workflows/Documents"),
      name: "Send to Tray")
  }
  var record: Record? {
    guard let data = try? Data(contentsOf: local.appendingPathComponent("setup.json")) else {
      return nil
    }
    return try? JSONDecoder().decode(Record.self, from: data)
  }
  var exists: Bool { FileManager.default.fileExists(atPath: local.path) }
  var legacy: Bool {
    !FileManager.default.fileExists(atPath: local.appendingPathComponent("setup.json").path)
      && validKeys
  }
  var validKeys: Bool {
    Original(local.appendingPathComponent("host")) != nil
      && Original(local.appendingPathComponent("pair.digest"))?.size == 32 && fingerprint != nil
  }
  var fingerprint: String? {
    guard
      let key = try? String(contentsOf: local.appendingPathComponent("host.pub"), encoding: .utf8),
      let field = key.split(separator: " ").dropFirst().first,
      let bytes = Data(base64Encoded: String(field))
    else { return nil }
    return "SHA256:"
      + Data(SHA256.hash(data: bytes)).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }
  static func address() throws -> String {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { throw Issue.wifi }
    defer { freeifaddrs(interfaces) }
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
      let i = item.pointee
      cursor = i.ifa_next
      guard String(cString: i.ifa_name) == "en0", let addr = i.ifa_addr,
        addr.pointee.sa_family == AF_INET
      else { continue }
      var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard
        getnameinfo(
          addr, socklen_t(addr.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST)
          == 0
      else { continue }
      let host = String(cString: buf)
      let parts = host.split(separator: ".").compactMap { Int($0) }
      if parts.count == 4
        && (parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
          || (parts[0] == 172 && (16...31).contains(parts[1])))
      {
        return host
      }
    }
    throw Issue.wifi
  }

  // Only call fixed system tools from the setup worker. No command strings or secret arguments.
  private func run(_ path: String, _ args: [String], failure: Issue) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw failure }
    let start = ProcessInfo.processInfo.systemUptime
    while process.isRunning {
      if Task.isCancelled || ProcessInfo.processInfo.systemUptime - start > 35 {
        process.terminate()
        throw failure
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    guard process.terminationStatus == 0 else { throw failure }
  }
  func workflow(host: String, id: UUID) throws -> Data {
    // The shortcut reads the pairing password at run time. It never embeds the password.
    var actions = [[String: Any]]()
    @discardableResult func action(_ id: String, _ output: String, _ parameters: [String: Any])
      -> [String: Any]
    {
      let uuid = UUID().uuidString
      var args = parameters
      args["UUID"] = uuid
      actions.append([
        "WFWorkflowActionIdentifier": "is.workflow.actions." + id,
        "WFWorkflowActionParameters": args,
      ])
      return ["Type": "ActionOutput", "OutputUUID": uuid, "OutputName": output]
    }
    func input(_ value: [String: Any]) -> [String: Any] {
      ["WFSerializationType": "WFTextTokenAttachment", "Value": value]
    }
    action(
      "comment", "",
      [
        "WFCommentActionText":
          "Send one screenshot to Tray over encrypted local Wi-Fi. Stop the Screenshot automation to pause transmission."
      ])
    let file = action(
      "documentpicker.open", "File",
      [
        "WFGetFilePath": Record.folder(for: id) + "/Pair.txt", "WFFileErrorIfNotFound": true,
        "WFShowFilePicker": false,
      ])
    let pairing = action("detect.text", "Text", ["WFInput": input(file)])
    let token: [String: Any] = ["string": "\u{fffc}", "attachmentsByRange": ["{0, 1}": pairing]]
    action(
      "runsshscript", "Shell Script Result",
      [
        "WFSSHHost": host, "WFSSHPort": "52397", "WFSSHUser": "tray",
        "WFSSHAuthenticationType": "Password",
        "WFSSHPassword": ["WFSerializationType": "WFTextTokenString", "Value": token]
          as [String: Any],
        "WFSSHScript": "tray-image-v2", "WFInput": input(["Type": "ExtensionInput"]),
      ])
    action("nothing", "", [:])
    let flow: [String: Any] = [
      "WFWorkflowName": name, "WFWorkflowActions": actions,
      "WFWorkflowTypes": ["ActionExtension"],
      "WFWorkflowInputContentItemClasses": ["WFImageContentItem"],
      "WFWorkflowIcon": [
        "WFWorkflowIconStartColor": 4_282_601_983, "WFWorkflowIconGlyphNumber": 59771,
      ],
      "WFWorkflowClientVersion": "2700", "WFWorkflowMinimumClientVersion": 900,
      "WFWorkflowMinimumClientVersionString": "900", "WFWorkflowImportQuestions": [],
    ]
    return try PropertyListSerialization.data(fromPropertyList: flow, format: .binary, options: 0)
  }
  func urls(_ record: Record) -> [URL] {
    let dir = cloud.appendingPathComponent(record.folder)
    return ["Pair.txt", name + ".shortcut"].map { dir.appendingPathComponent($0) }
  }
  private func safeFolder(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
      && info.st_uid == getuid()
  }
  func create() throws -> Record {
    let fm = FileManager.default
    let address = try Self.address()
    guard safeFolder(cloud) else { throw Issue.cloud }
    guard !exists else { throw Issue.damaged }
    let id = UUID()
    let root = local.deletingLastPathComponent()
    try fm.createDirectory(
      at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard safeFolder(root) else { throw Issue.local }
    let temp = root.appendingPathComponent(".setup-" + id.uuidString)
    try fm.createDirectory(
      at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temp) }
    let unsigned = temp.appendingPathComponent("unsigned.shortcut")
    let signed = temp.appendingPathComponent(name + ".shortcut")
    try workflow(host: address, id: id).write(to: unsigned, options: .withoutOverwriting)
    try run(
      "/usr/bin/shortcuts",
      ["sign", "--mode", "anyone", "--input", unsigned.path, "--output", signed.path],
      failure: .signing)
    let shortcut = try Data(contentsOf: signed)
    guard shortcut.count > 512, !shortcut.starts(with: Data("bplist".utf8)) else {
      throw Issue.signing
    }
    try fm.removeItem(at: unsigned)
    try fm.removeItem(at: signed)
    try run(
      "/usr/bin/ssh-keygen",
      [
        "-q", "-t", "ecdsa", "-b", "256", "-C", "Tray", "-N", "", "-f",
        temp.appendingPathComponent("host").path,
      ], failure: .local)
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw Issue.local
    }
    let secret = Data(bytes.map { String(format: "%02x", $0) }.joined().utf8)
    let record = Record(id: id, address: address, shortcutDigest: Data(SHA256.hash(data: shortcut)))
    try Data(SHA256.hash(data: secret)).write(
      to: temp.appendingPathComponent("pair.digest"), options: .withoutOverwriting)
    try JSONEncoder().encode(record).write(
      to: temp.appendingPathComponent("setup.json"), options: .withoutOverwriting)
    try Task.checkCancellation()
    let targets = urls(record)
    let folder = targets[0].deletingLastPathComponent()
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var written = [URL]()
    do {
      for (target, data) in zip(targets, [secret, shortcut]) {
        try data.write(to: target, options: .withoutOverwriting)
        written.append(target)
        guard chmod(target.path, 0o600) == 0 else { throw Issue.cloud }
      }
      try Task.checkCancellation()
      guard renamex_np(temp.path, local.path, UInt32(RENAME_EXCL)) == 0 else { throw Issue.local }
      return record
    } catch {
      for file in written { try? fm.removeItem(at: file) }
      rmdir(folder.path)
      throw error
    }
  }

  func uploaded(_ record: Record) throws -> Bool {
    guard safeFolder(local), validKeys,
      let digest = try? Data(contentsOf: local.appendingPathComponent("pair.digest"))
    else { throw Issue.damaged }
    let targets = urls(record)
    guard safeFolder(targets[0].deletingLastPathComponent()) else { throw Issue.cloud }
    for (file, hash) in zip(targets, [digest, record.shortcutDigest]) {
      guard
        let status = try? file.resourceValues(forKeys: [
          .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
          .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemUploadingErrorKey,
        ])
      else { throw Issue.damaged }
      guard status.ubiquitousItemHasUnresolvedConflicts != true else { throw Issue.damaged }
      guard
        status.isUbiquitousItem == true && status.ubiquitousItemIsUploaded == true
          && status.ubiquitousItemUploadingError == nil
      else { return false }
      guard let item = Original(file), item.size < 1024 * 1024,
        Data(SHA256.hash(data: try Data(contentsOf: file))) == hash
      else { throw Issue.damaged }
    }
    return true
  }
  // Revoke on this Mac even when iCloud is offline. Never remove other Macs' folders or the original beta pairing.
  func revoke() throws {
    guard safeFolder(local), let record else { throw Issue.damaged }
    let fm = FileManager.default
    let targets = urls(record)
    let folder = targets[0].deletingLastPathComponent()
    let digest = try? Data(contentsOf: local.appendingPathComponent("pair.digest"))
    let retired = local.deletingLastPathComponent().appendingPathComponent(
      ".revoked-" + UUID().uuidString)
    guard renamex_np(local.path, retired.path, UInt32(RENAME_EXCL)) == 0 else { throw Issue.local }
    for key in ["setup.json", "host", "host.pub", "pair.digest"] {
      try? fm.removeItem(at: retired.appendingPathComponent(key))
    }
    rmdir(retired.path)
    if safeFolder(folder), let digest {
      for (file, hash) in zip(targets, [digest, record.shortcutDigest]) {
        guard let item = Original(file), item.size < 1024 * 1024,
          let data = try? Data(contentsOf: file),
          Data(SHA256.hash(data: data)) == hash
        else { continue }
        try? fm.removeItem(at: file)
      }
      rmdir(folder.path)
    }
  }
}
