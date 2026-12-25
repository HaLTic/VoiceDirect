import CryptoKit
import Foundation

let fm = FileManager.default
let label = "local.voicedirect.agent"
let domain = "gui/\(getuid())"
let job = domain + "/" + label
let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/voice-direct")
let archive = Bundle.main.resourceURL!.appendingPathComponent("Redirector.tar")
// Retain compatibility with the first local 0.1.2 build. The build script
// generates helperSHA from the exact executable packaged with the app.
let originalHelperSHA = "39cfeb13ed5f0080aaac9002602363b84ff07f6ed30a53b7a45268232ad405b6"
let tarSHA = "4d74001deba4b866e9089a5d423adbcd9bf864dfdb1845706e912c5469d82209"
struct Failure: LocalizedError {
  let detail: String
  init(_ text: String) { detail = text }
  var errorDescription: String? { detail }
}
func digest(_ url: URL) throws -> String {
  SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}
@discardableResult func run(_ path: String, _ args: [String], check: Bool = true) throws -> String {
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: path)
  p.arguments = args
  p.standardOutput = pipe
  p.standardError = pipe
  p.standardInput = FileHandle.nullDevice
  p.environment = [
    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path,
    "LC_ALL": "C",
  ]
  try p.run()
  let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  p.waitUntilExit()
  if p.terminationStatus != 0 {
    if !check { return "" }
    throw Failure(
      String(out.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines).nonempty
        ?? "macOS returned error \(p.terminationStatus) for \(path).")
  }
  return out
}
extension String { var nonempty: String? { isEmpty ? nil : self } }
func exists(_ u: URL) -> Bool {
  fm.fileExists(atPath: u.path) || (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil
}
func noLinks(_ paths: [URL]) throws {
  for u in paths where (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil {
    throw Failure("A symbolic link at \(u.path) prevents safe setup.")
  }
}
func validateApp(_ u: URL) throws {
  try noLinks([u])
  try run(
    "/usr/bin/codesign",
    [
      "--verify", "--deep", "--strict", "-R",
      "=anchor apple generic and identifier \"org.mitmproxy.macos-redirector\" and certificate leaf[subject.OU] = \"S8XHQB96PW\"",
      u.path,
    ])
  try run("/usr/sbin/spctl", ["--assess", "--type", "execute", u.path])
}
struct Setup {
  let home: URL
  let apps: URL
  init(
    home: URL = fm.homeDirectoryForCurrentUser, apps: URL = URL(fileURLWithPath: "/Applications")
  ) {
    self.home = home
    self.apps = apps
  }
  var base: URL { home.appendingPathComponent("Library/Application Support/VoiceDirect") }
  var marker: URL { base.appendingPathComponent(".voice-direct") }
  var agent: URL { base.appendingPathComponent("voice-direct") }
  var status: URL { base.appendingPathComponent("status") }
  var plist: URL { home.appendingPathComponent("Library/LaunchAgents/" + label + ".plist") }
  var redirector: URL { apps.appendingPathComponent("Mitmproxy Redirector.app") }
  var config: NSDictionary {
    [
      "Label": label, "ProgramArguments": [agent.path, "--agent"], "WorkingDirectory": base.path,
      "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 20,
      "LimitLoadToSessionType": "Aqua",
    ]
  }
  var owns: Bool {
    exists(marker) && exists(agent) && (NSDictionary(contentsOf: plist)?.isEqual(config) ?? false)
  }
  var fresh: Bool { !exists(base) && !exists(plist) }
  func validateFiles() throws {
    try noLinks([
      base, marker, agent, status, base.appendingPathComponent("status.tmp"), plist,
      plist.deletingLastPathComponent(), redirector,
    ])
    guard owns, try [helperSHA, originalHelperSHA].contains(digest(agent)) else {
      throw Failure(
        "The existing helper or its login settings differ from this build. They were left unchanged."
      )
    }
    try run("/usr/bin/codesign", ["--verify", "--strict", agent.path])
  }
  func ensureRedirector() throws {
    guard try digest(archive) == tarSHA else {
      throw Failure("The bundled Redirector archive failed its integrity check.")
    }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temp) }
    try run("/usr/bin/tar", ["-xf", archive.path, "-C", temp.path])
    let source = temp.appendingPathComponent(redirector.lastPathComponent)
    try validateApp(source)
    if !exists(redirector) {
      do { try fm.copyItem(at: source, to: redirector) } catch {
        throw Failure(
          "Could not install Mitmproxy Redirector in Applications. Use an account with permission to install apps. "
            + error.localizedDescription)
      }
    }
    try validateApp(redirector)
    do { try run("/usr/bin/diff", ["-qr", "-x", ".DS_Store", source.path, redirector.path]) } catch
    {
      throw Failure(
        "A different Redirector is already in Applications. VoiceDirect left it unchanged.")
    }
  }
  func prepare() throws {
    guard getuid() != 0, fresh, try digest(bundled) == helperSHA else {
      throw Failure(
        "Setup stopped because an installation already exists or the bundled helper changed.")
    }
    try noLinks([plist.deletingLastPathComponent(), base, plist])
    try ensureRedirector()
    try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var created: [URL] = []
    do {
      try Data().write(to: marker, options: .withoutOverwriting)
      created.append(marker)
      try fm.copyItem(at: bundled, to: agent)
      created.append(agent)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agent.path)
      let data = try PropertyListSerialization.data(
        fromPropertyList: config, format: .xml, options: 0)
      try data.write(to: plist, options: .withoutOverwriting)
      created.append(plist)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: plist.path)
      try validateFiles()
    } catch {
      for f in created.reversed() { try? fm.removeItem(at: f) }
      _ = rmdir(base.path)
      throw error
    }
  }
  func info() throws -> String { try run("/bin/launchctl", ["print", job], check: false) }
  func running(_ s: String) -> Bool {
    s.contains("\n\tstate = running\n") && s.contains("\n\tpid = ")
  }
  func start() throws {
    guard home == fm.homeDirectoryForCurrentUser, getuid() != 0 else {
      throw Failure("Use your regular macOS account.")
    }
    let state = try info()
    if running(state) { return }
    if fresh {
      guard state.isEmpty else { throw Failure("A login service with this name already exists.") }
      try prepare()
    } else {
      try validateFiles()
      try ensureRedirector()
    }
    if state.isEmpty {
      try run("/bin/launchctl", ["bootstrap", domain, plist.path])
    } else {
      try run("/bin/launchctl", ["kickstart", job])
    }
    for _ in 0..<40 {
      Thread.sleep(forTimeInterval: 0.15)
      if try running(info()), exists(status),
        (try? String(contentsOf: status, encoding: .utf8).contains("Stopped.")) == false
      {
        return
      }
    }
    throw Failure(
      "The helper has not reported startup. Check that VoiceDirect is allowed in Login Items & Extensions, then try again."
    )
  }
  func pause() throws {
    try validateFiles()
    guard home == fm.homeDirectoryForCurrentUser, try info().contains(agent.path) else {
      throw Failure("No matching login agent is loaded.")
    }
    try run("/bin/launchctl", ["bootout", job])
  }
}
