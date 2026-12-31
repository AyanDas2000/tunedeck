import SwiftUI

/// Shown once, the first time Tunedeck opens: where it lives, and what macOS is about to ask.
struct Welcome: View {
  let devices: Devices
  @ObservedObject var access: Access
  @StateObject private var askedSound = Box(false)
  let done: () -> Void
  var body: some View {
    VStack(spacing: Theme.Space.l) {
      VStack(spacing: Theme.Space.s) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).accessibilityHidden(true)
        Text("Welcome to Tunedeck").font(.title.weight(.semibold))
        HStack(spacing: Theme.Space.xs) {
          Text("It lives in the menu bar, at the top of your screen. Look for")
          Image(nsImage: MenuIcon.image).accessibilityLabel("the wave")
        }
        .foregroundStyle(Theme.quiet)
      }
      Card {
        row("Bluetooth", "wave.3.right", "Finds your headphones and speakers, and changes their settings.") {
          switch access.bluetooth {
          case .unasked: ask("Allow") { access.askBluetooth() }
          case .refused: ask("Open Settings") { Access.settings("Privacy_Bluetooth") }
          case .allowed: tick("Allowed")
          }
        }
        row("Sound on this Mac", "waveform", "For the live view, the Mac equalizer, wide stereo and app volumes. macOS calls it recording, but nothing is saved.") {
          if askedSound.value { tick("Asked") } else { ask("Allow") { askedSound.value = true; devices.askSound() } }
        }
        row("Open at login", "power", "Ready when your Mac starts, so each device gets its volume back.") { LoginSwitch(access: access) }
        LoginNote(access: access)
      }
      Text("You can change your mind later in System Settings, under Privacy & Security.").font(.caption).foregroundStyle(Theme.quiet)
      Button(action: done) { Text("Open Tunedeck").fontWeight(.semibold).frame(maxWidth: .infinity).frame(height: 38) }
        .buttonStyle(PickStyle(on: true)).keyboardShortcut(.defaultAction)
    }
    .padding(Theme.Space.l * 1.5)
    .frame(width: 480)
    .modifier(Themed(look: devices.look))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in access.refresh() }
  }
  private func row(_ title: String, _ icon: String, _ about: String, @ViewBuilder _ action: () -> some View) -> some View {
    HStack(spacing: Theme.Space.m) {
      Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).fontWeight(.semibold)
        Text(about).font(.callout).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: Theme.Space.s)
      action()
    }
  }
  private func ask(_ name: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) { Text(name).fontWeight(.medium).padding(.horizontal, Theme.Space.m).frame(height: 30) }.buttonStyle(PickStyle(on: false)).fixedSize()
  }
  private func tick(_ name: String) -> some View { Label(name, systemImage: "checkmark").fontWeight(.medium).foregroundStyle(Theme.accent).fixedSize() }
}

struct LoginSwitch: View {
  @ObservedObject var access: Access
  var body: some View {
    Toggle("Open at login", isOn: Binding(get: { access.login == .enabled || access.login == .requiresApproval }, set: { access.openAtLogin($0) }))
      .labelsHidden().toggleStyle(SwitchStyle())
  }
}
/// Only there when macOS wants something more, or said no.
struct LoginNote: View {
  @ObservedObject var access: Access
  var body: some View {
    if access.login == .requiresApproval {
      Text("macOS needs a yes for this: System Settings, General, Login Items & Extensions.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    } else if let problem = access.loginProblem {
      Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// In the panel while Bluetooth is off limits, because without it no headphones can appear.
struct BluetoothNote: View {
  @ObservedObject var access: Access
  var body: some View {
    if access.bluetooth != .allowed {
      let refused = access.bluetooth == .refused
      Card {
        Label("Tunedeck can't see your headphones", systemImage: "headphones").fontWeight(.semibold)
        Text(refused ? "Bluetooth is switched off for Tunedeck. Turn it on in System Settings, under Privacy & Security, Bluetooth." : "It needs your OK to use Bluetooth. The Mac's own sound works without it.")
          .font(.callout).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        Button { refused ? Access.settings("Privacy_Bluetooth") : access.askBluetooth() } label: {
          Text(refused ? "Open System Settings" : "Allow Bluetooth").fontWeight(.medium).frame(maxWidth: .infinity).frame(height: 32)
        }
        .buttonStyle(PickStyle(on: true))
      }
    }
  }
}

final class WelcomeWindow: NSWindow, NSWindowDelegate {
  static var seen: Bool {
    get {
      // Anyone who used Tunedeck before this window existed has these.
      let d = UserDefaults.standard
      return d.bool(forKey: "welcomed") || d.object(forKey: "panel.height") != nil
    }
    set { UserDefaults.standard.set(newValue, forKey: "welcomed") }
  }
  init(_ devices: Devices, then: @escaping () -> Void) {
    super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    (title, titleVisibility, titlebarAppearsTransparent, isReleasedWhenClosed, delegate) = ("Welcome to Tunedeck", .hidden, true, false, self)
    isMovableByWindowBackground = true
    contentViewController = NSHostingController(rootView: Welcome(devices: devices, access: devices.access) { [weak self] in self?.close(); then() })
  }
  func show() {
    if !isVisible { center() }
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }
  func windowWillClose(_ note: Notification) { Self.seen = true }
}
