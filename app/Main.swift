import AppKit
import SwiftUI

enum Mode { case loading, install, start, running, blocked }
struct Snapshot {
  var mode: Mode = .loading
  var title = "Checking VoiceDirect"
  var detail = "Reading the login agent’s status…"
  var event = ""
  var settings = false
  var active = false
  static func read(_ s: Setup) -> Self {
    do {
      let text = try s.info()
      if s.fresh && text.isEmpty {
        return Self(
          mode: .install, title: "Set up VoiceDirect",
          detail:
            "Install the login helper and Mitmproxy Redirector to route Discord traffic locally on this Mac."
        )
      }
      guard s.owns, text.isEmpty || text.contains(s.agent.path) else {
        return Self(
          mode: .blocked, title: "Check installation",
          detail:
            "The login settings differ from this version. Existing files have been left unchanged.")
      }
      guard s.running(text) else {
        return Self(
          mode: .start, title: text.isEmpty ? "Helper paused" : "Helper is starting",
          detail: text.isEmpty
            ? "Resume now or wait until your next login."
            : "macOS has loaded the login item. If it stays here, check the background item in System Settings.",
          settings: !text.isEmpty)
      }
      let status = (try? String(contentsOf: s.status, encoding: .utf8)) ?? ""
      let bits = status.trimmingCharacters(in: .whitespacesAndNewlines).split(
        separator: " ", maxSplits: 1)
      let message = bits.count == 2 ? String(bits[1]) : ""
      let stamp = TimeInterval(bits.first ?? "0") ?? 0
      let date = Date(timeIntervalSince1970: stamp)
      let when =
        stamp > 0
        ? "Last event  ·  "
          + date.formatted(
            date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
        : ""
      let title: String
      let detail: String
      var settings = false
      if message.hasPrefix("Discovery reply") {
        title = "Voice reply received"
        detail = "Discord’s voice server answered the latest connection request."
      } else if message.hasPrefix("Discovery probes") {
        title = "Waiting for a reply"
        detail = "VoiceDirect sent Discord’s connection request."
      } else if message.hasPrefix("Ready") {
        title = "Ready for Discord"
        detail = "Join a voice channel to test your connection."
      } else if message.hasPrefix("Idle") {
        title = "Waiting for Discord"
        detail = "Open the Discord desktop app. VoiceDirect will detect it automatically."
      } else if message.hasPrefix("Extension") || message.hasPrefix("Starting Mitmproxy") {
        title = "Connecting to Redirector"
        detail =
          "If prompted, approve Mitmproxy Redirector in Login Items & Extensions → Network Extensions."
        settings = true
      } else {
        title = "Helper running"
        detail = message.nonempty ?? "Waiting for the first update."
      }
      return Self(
        mode: .running, title: title, detail: detail, event: when, settings: settings,
        active: !settings)
    } catch {
      return Self(mode: .blocked, title: "Status unavailable", detail: error.localizedDescription)
    }
  }
}

final class Manager: ObservableObject {
  @Published var state = Snapshot()
  @Published var busy = false
  private var reading = false
  private var generation = 0
  func refresh() {
    guard !reading && !busy else { return }
    reading = true
    let id = generation
    DispatchQueue.global(qos: .utility).async {
      let next = Snapshot.read(Setup())
      DispatchQueue.main.async {
        if self.generation == id { self.state = next }
        self.reading = false
      }
    }
  }
  func perform() {
    let mode = state.mode
    guard !busy && [.install, .start, .running].contains(mode) else { return }
    if mode != .start {
      let a = NSAlert()
      a.messageText = mode == .running ? "Pause VoiceDirect?" : "Install VoiceDirect?"
      a.informativeText =
        mode == .running
        ? "This may interrupt Discord calls. The helper will start again when you resume it or log in."
        : "This adds a login agent for your account and installs the signed Mitmproxy Redirector in Applications if needed. The network extension has system-level access. VoiceDirect selects Discord and its helpers for TCP and UDP forwarding. No root certificate is installed."
      a.addButton(withTitle: mode == .running ? "Pause" : "Install")
      a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
      guard a.runModal() == .alertFirstButtonReturn else { return }
    }
    busy = true
    generation += 1
    DispatchQueue.global(qos: .userInitiated).async {
      var problem: String?
      do {
        if mode == .running { try Setup().pause() } else { try Setup().start() }
      } catch { problem = error.localizedDescription }
      let msg = problem
      DispatchQueue.main.async {
        self.busy = false
        self.refresh()
        if let msg = msg {
          let a = NSAlert()
          a.messageText = "VoiceDirect needs attention"
          a.informativeText = msg
          a.runModal()
        }
      }
    }
  }
}
struct Panel: View {
  @ObservedObject var model: Manager
  var body: some View {
    let s = model.state
    VStack(alignment: .leading, spacing: 19) {
      HStack(spacing: 12) {
        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
          width: 60, height: 60)
        VStack(alignment: .leading, spacing: 3) {
          Text("VoiceDirect").font(.system(size: 25, weight: .bold, design: .rounded))
          Text("Discord voice  ·  Apple Silicon").font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer()
        Text("0.1.2").font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
      }
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 9) {
          Circle().fill(
            s.active
              ? Color.green : (s.settings || s.mode == .blocked ? Color.orange : Color.secondary)
          ).frame(width: 10, height: 10)
          Text(s.title).font(.system(size: 17, weight: .semibold))
          Spacer()
          if model.busy { ProgressView().controlSize(.small) }
        }
        Text(s.detail).font(.body).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true
        ).lineSpacing(2)
        if !s.event.isEmpty {
          Text(s.event).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
      }.padding(17).frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
      HStack(spacing: 10) {
        if s.settings {
          Button("System Settings") {
            NSWorkspace.shared.open(
              URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
          }
        } else if s.mode == .running {
          Button("Open Discord") {
            let w = NSWorkspace.shared
            if let app = w.runningApplications.first(where: {
              $0.bundleIdentifier == "com.hnc.Discord"
            }) {
              app.activate(options: [.activateAllWindows])
            } else if let u = w.urlForApplication(withBundleIdentifier: "com.hnc.Discord") {
              w.open(u)
            } else {
              let alert = NSAlert()
              alert.messageText = "Discord desktop app not found"
              alert.runModal()
            }
          }.buttonStyle(.borderedProminent)
        }
        Spacer()
        if [.running, .start, .install].contains(s.mode) {
          Button(s.mode == .running ? "Pause…" : (s.mode == .start ? "Resume" : "Install…")) {
            model.perform()
          }
          .disabled(model.busy)
        }
        if s.mode == .blocked { Button("Refresh") { model.refresh() } }
      }.controlSize(.large)
      Divider()
      Text(
        s.mode == .running
          ? "The helper keeps running when you close this window."
          : "VoiceDirect runs in the background after setup."
      ).font(.caption).foregroundStyle(.secondary)
    }.padding(24).frame(width: 448)
  }
}
class Delegate: NSObject, NSApplicationDelegate {
  let manager = Manager()
  var window: NSWindow!
  var timer: Timer?
  func applicationDidFinishLaunching(_ notification: Notification) {
    let bar = NSMenu()
    let root = bar.addItem(withTitle: "VoiceDirect", action: nil, keyEquivalent: "")
    let menu = NSMenu()
    menu.addItem(
      withTitle: "About VoiceDirect",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    menu.addItem(withTitle: "Third-Party Notices", action: #selector(notices), keyEquivalent: "")
      .target = self
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    menu.addItem(
      withTitle: "Quit VoiceDirect", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    root.submenu = menu
    NSApp.mainMenu = bar
    let host = NSHostingController(rootView: Panel(model: manager))
    window = NSWindow(contentViewController: host)
    window.title = "VoiceDirect"
    window.titleVisibility = .hidden
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.setContentSize(host.view.fittingSize)
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    manager.refresh()
    timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      if self?.window.occlusionState.contains(.visible) == true { self?.manager.refresh() }
    }
  }
  @objc func notices() {
    if let u = Bundle.main.url(forResource: "Notices", withExtension: "txt") {
      NSWorkspace.shared.open(u)
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main struct Entry {
  static func main() {
    do { try launch() } catch {
      fputs(error.localizedDescription + "\n", stderr)
      exit(1)
    }
  }
  static func launch() throws {
    if CommandLine.arguments.contains("--verify-only") {
      let dir = fm.temporaryDirectory.appendingPathComponent(
        "VoiceDirect-test-" + UUID().uuidString)
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: dir) }
      let apps = dir.appendingPathComponent("Applications")
      try fm.createDirectory(at: apps, withIntermediateDirectories: true)
      let test = Setup(home: dir, apps: apps)
      try test.prepare()
      try test.ensureRedirector()
      guard test.owns, !test.fresh,
        (NSDictionary(contentsOf: test.plist)?["ProgramArguments"] as? [String]) == [
          test.agent.path, "--agent",
        ]
      else { throw Failure("Invalid launch arguments") }
      do {
        try test.prepare()
        throw Failure("Setup unexpectedly replaced an existing installation.")
      } catch let error as Failure where error.detail.hasPrefix("Setup stopped") {}
      print(
        "Isolated installation, signed dependency, executable, configuration and overwrite protection verified."
      )
      let live = Setup()
      let snap = Snapshot.read(live)
      print("Read-only live status:", snap.title, snap.event)
      if live.owns {
        try live.validateFiles()
        try validateApp(live.redirector)
        print("Live files validated.")
      }
      return
    }
    let app = NSApplication.shared
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
}
