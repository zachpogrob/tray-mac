import CryptoKit
import Foundation

// The digest travels in Tray's signed source update. No network-supplied checksums,
// shell scripts, archive extraction or Go installation on the user's machine.
enum PhoneReceiver {
  static let url = URL(
    string: "https://github.com/zachpogrob/tray-mac/releases/download/v1.2.0/tray-receive")!
  static let digest = "dc635ffbd37641053d72dca00d46a1fb24d135f585160822cbbd5e1c0626890b"
  static let limit = 6 * 1024 * 1024
  static func matches(_ data: Data) -> Bool {
    data.count <= limit
      && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
  }
  static func valid(_ url: URL) -> Bool {
    guard let item = Original(url), item.size <= limit,
      FileManager.default.isExecutableFile(atPath: url.path),
      let bytes = try? Data(contentsOf: url), matches(bytes), item.current
    else { return false }
    return true
  }
}

extension PhonePairing {
  var receiver: URL {
    local.deletingLastPathComponent().appendingPathComponent("Receiver").appendingPathComponent(
      "tray-receive-" + PhoneReceiver.digest)
  }
  func installReceiver(fetch: UpdateFeed.Fetch = UpdateFeed.download) async throws {
    if PhoneReceiver.valid(receiver) { return }
    do {
      let (code, data) = try await fetch(PhoneReceiver.url, PhoneReceiver.limit)
      guard code == 200, PhoneReceiver.matches(data) else { throw Issue.receiver }
      let dir = receiver.deletingLastPathComponent()
      try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      var meta = stat()
      guard lstat(dir.path, &meta) == 0, meta.st_mode & S_IFMT == S_IFDIR, meta.st_uid == getuid(),
        meta.st_mode & 0o022 == 0
      else { throw Issue.receiver }
      let tmp = dir.appendingPathComponent(UUID().uuidString)
      try data.write(to: tmp, options: .withoutOverwriting)
      defer { try? FileManager.default.removeItem(at: tmp) }
      guard chmod(tmp.path, 0o700) == 0, PhoneReceiver.valid(tmp),
        rename(tmp.path, receiver.path) == 0
      else { throw Issue.receiver }
    } catch { throw Issue.receiver }
  }
}
