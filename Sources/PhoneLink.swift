import AppKit
import ImageIO

// The SSH helper never has a shell or a path
// chosen by the sender. The app owns file validation, placement and delivery.
@MainActor final class PhoneLink {
  private var receiver: Process?
  private var retry: Task<Void, Never>?
  private let directory: URL
  private let helper: URL
  private let destination: URL
  private let address: String?
  private let verified: (URL) -> Bool
  private let deliver: (Incoming) -> Void
  private var enabled = false
  var unavailable: (() -> Void)?

  init(
    directory: URL, helper: URL, destination: URL, address: String? = nil,
    verified: @escaping (URL) -> Bool,
    deliver: @escaping (Incoming) -> Void
  ) {
    self.directory = directory
    self.helper = helper
    self.destination = destination
    self.address = address
    self.verified = verified
    self.deliver = deliver
  }

  func start() {
    guard receiver == nil,
      FileManager.default.fileExists(atPath: directory.appendingPathComponent("pair.digest").path)
    else { return }
    guard verified(helper) else {
      unavailable?()
      return
    }
    enabled = true
    let task = Process()
    let input = Pipe()
    let output = Pipe()
    task.executableURL = helper
    task.arguments = [directory.path] + (address.map { [$0] } ?? [])
    task.standardInput = input
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    task.terminationHandler = { [weak self] process in
      Task { @MainActor in
        guard let self, self.receiver === process else { return }
        self.receiver = nil
        if self.enabled { self.unavailable?() }
        if self.enabled && process.terminationStatus != 3 {
          self.retry = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled && self.enabled { self.start() }
          }
        }
      }
    }
    do { try task.run() } catch {
      unavailable?()
      return
    }
    receiver = task
    let source = output.fileHandleForReading
    let ack = input.fileHandleForWriting
    let folder = destination
    Task.detached(priority: .userInitiated) { [weak self] in
      defer {
        try? ack.close()
        try? source.close()
      }
      while let header = Self.read(source, 4) {
        let n = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...24 * 1024 * 1024).contains(n), let data = Self.read(source, n) else { break }
        let item = autoreleasepool { Self.save(data, to: folder) }
        let delivered = await self?.accept(item, from: task) ?? false
        do { try ack.write(contentsOf: Data([delivered ? 1 : 0])) } catch { break }
      }
      if task.isRunning { task.terminate() }
    }
  }

  private func accept(_ item: Incoming?, from task: Process) -> Bool {
    guard enabled, receiver === task, let item else { return false }
    deliver(item)
    return true
  }

  func stop() {
    enabled = false
    retry?.cancel()
    if let receiver, receiver.isRunning { receiver.terminate() }
    receiver = nil
  }

  nonisolated private static func read(_ file: FileHandle, _ count: Int) -> Data? {
    var bytes = Data()
    bytes.reserveCapacity(count)
    while bytes.count < count {
      guard let more = try? file.read(upToCount: count - bytes.count), !more.isEmpty else {
        return nil
      }
      bytes.append(more)
    }
    return bytes
  }

  nonisolated static func save(_ data: Data, to folder: URL) -> Incoming? {
    let formats = [
      "public.png": "png", "public.jpeg": "jpg", "public.heic": "heic", "public.heif": "heif",
    ]
    guard (1...24 * 1024 * 1024).contains(data.count),
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let type = CGImageSourceGetType(source) as String?, let ext = formats[type],
      CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
      let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
      let width = meta[kCGImagePropertyPixelWidth as String] as? Int,
      let height = meta[kCGImagePropertyPixelHeight as String] as? Int,
      (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000
    else { return nil }
    // A hidden staging file avoids partial files and double delivery via the
    // normal Downloads watcher. Keep the original bytes, including HDR metadata.
    let id = UUID().uuidString
    let staging = folder.appendingPathComponent(".tray-" + id + "." + ext)
    let dest = folder.appendingPathComponent("Tray iPhone " + id + "." + ext)
    do {
      try data.write(to: staging, options: .withoutOverwriting)
      defer { try? FileManager.default.removeItem(at: staging) }
      guard chmod(staging.path, 0o600) == 0, let image = Original(staging)?.thumbnail(),
        renamex_np(staging.path, dest.path, UInt32(RENAME_EXCL)) == 0,
        let original = Original(dest)
      else { return nil }
      return Incoming(file: original, image: image)
    } catch { return nil }
  }
}
