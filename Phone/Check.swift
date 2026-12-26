import AppKit
import CryptoKit

@main struct LinkTests {
  static func run(_ path: String, _ args: [String], dir: URL) throws -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.currentDirectoryURL = dir
    p.environment = ["SSH_ASKPASS_REQUIRE":"force", "SSH_ASKPASS":dir.appendingPathComponent("ask").path,
                     "DISPLAY":"test", "PATH":"/usr/bin:/bin"]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus == 0
  }

  static func send(_ data: Data, dir: URL, binary: Bool) async throws -> Bool {
    try await Task.detached {
      let input = dir.appendingPathComponent("in")
      try (binary ? data : data.base64EncodedData()).write(to: input)
      let p = Process()
      p.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
      p.arguments = ["-F","/dev/null","-T","-o","UserKnownHostsFile=./known","-o","GlobalKnownHostsFile=/dev/null",
                     "-o","StrictHostKeyChecking=yes","-o","PreferredAuthentications=password",
                     "-o","ConnectTimeout=3","-p","52397","tray@127.0.0.1",binary ? "tray-image-v2" : "tray-image-v1"]
      p.currentDirectoryURL = dir
      p.environment = ["SSH_ASKPASS_REQUIRE":"force","SSH_ASKPASS":dir.appendingPathComponent("ask").path,
                       "DISPLAY":"test","PATH":"/usr/bin:/bin"]
      let f = try FileHandle(forReadingFrom: input)
      defer { try? f.close() }
      p.standardInput = f
      p.standardOutput = FileHandle.nullDevice
      try p.run()
      p.waitUntilExit()
      return p.terminationStatus == 0
    }.value
  }

  @MainActor static func main() async throws {
    _ = NSApplication.shared
    let fm = FileManager.default, board = NSPasteboard.withUniqueName()
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let downloads = dir.appendingPathComponent("Downloads", isDirectory:true)
    try fm.createDirectory(at: downloads, withIntermediateDirectories:true)
    defer { try? fm.removeItem(at: dir); board.releaseGlobally() }
    let key = try run("/usr/bin/ssh-keygen",["-q","-t","ecdsa","-b","256","-N","","-f","host"],dir:dir)
    precondition(key)
    let host = try String(contentsOf:dir.appendingPathComponent("host.pub"), encoding:.utf8)
    try ("[127.0.0.1]:52397 " + host).write(to:dir.appendingPathComponent("known"),atomically:false,encoding:.utf8)
    let password = UUID().uuidString
    try Data(SHA256.hash(data:Data(password.utf8))).write(to:dir.appendingPathComponent("pair.digest"))
    let ask = dir.appendingPathComponent("ask")
    try ("#!/bin/sh\necho "+password+"\n").write(to:ask,atomically:false,encoding:.utf8)
    chmod(ask.path,0o700)
    let model = Model()
    model.clipboard = board
    model.autoCopy = true
    let link = PhoneLink(directory:dir,helper:URL(fileURLWithPath:CommandLine.arguments[1]),destination:downloads,verified:{_ in true}) {
      model.receive([$0],phone:true)
    }
    let folders = Folders(mac:dir, downloads:downloads)
    link.start()
    defer {link.stop()}
    try await Task.sleep(for:.milliseconds(400))
    for binary in [false, true] {
      let bad = try await send(Data("invalid".utf8),dir:dir,binary:binary)
      precondition(!bad && model.groups.isEmpty)
    }
    let bmp = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1206,pixelsHigh:2622,bitsPerSample:8,
      samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let pixels = bmp.bitmapData!
    for y in 0..<2622 { arc4random_buf(pixels.advanced(by:y*bmp.bytesPerRow),2400) }
    let png = bmp.representation(using:.png,properties:[:])!
    let jpg = bmp.representation(using:.jpeg,properties:[.compressionFactor:0.9])!
    let samples = [png,jpg,png,png]
    for (i,data) in (samples + samples).enumerated() {
      let binary = i >= samples.count
      let start=Date()
      model.autoCopy = i % samples.count != 3
      let before = board.changeCount
      let ok = try await send(data,dir:dir,binary:binary)
      precondition(ok, "SSH transfer failed")
      for _ in 0..<250 where model.autoCopy && model.autoCopiedIDs != model.floating?.shots.map(\.id) {
        try await Task.sleep(for:.milliseconds(5))
      }
      let current = model.floating!.shots.first!
      precondition(model.groups.count == i+1 && current.phone && current.file.current)
      let received = try Data(contentsOf:current.file.url)
      precondition(received == data)
      precondition(folders.classify(current.file.url,in:downloads) == nil)
      if model.autoCopy {
        precondition(board.changeCount != before && board.data(forType:i % samples.count == 1 ? .init("public.jpeg") : .png)==data)
      } else {
        try await Task.sleep(for:.milliseconds(200))
        precondition(board.changeCount==before)
      }
      print("PASS encrypted loopback",binary ? "binary" : "base64","sticky phone, Auto-Copy",model.autoCopy,"bytes",data.count,"ms",Int(Date().timeIntervalSince(start)*1000))
    }
    let files = try fm.contentsOfDirectory(atPath:downloads.path)
    precondition(files.count==2*samples.count)
    print("PASS originals intact, independent retakes, no duplicate AirDrop, no invalid files")
  }
}
