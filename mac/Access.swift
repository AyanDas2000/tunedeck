import AppKit
import CoreBluetooth
import ServiceManagement

/// What macOS lets Tunedeck do: use Bluetooth, and open when you log in.
final class Access: NSObject, ObservableObject, CBCentralManagerDelegate {
  enum Bluetooth { case unasked, refused, allowed }
  @Published private(set) var bluetooth = Access.now
  @Published private(set) var login = SMAppService.mainApp.status
  @Published private(set) var loginProblem: String?
  /// Called once Bluetooth may be used.
  var onBluetooth: () -> Void = {}
  private var asking: CBCentralManager?

  private static var now: Bluetooth {
    if CommandLine.arguments.contains("--pretend-refused") { return .refused }
    switch CBCentralManager.authorization {
    case .allowedAlways: return .allowed
    case .notDetermined: return .unasked
    default: return .refused
    }
  }
  /// Starting a Bluetooth session is what makes macOS ask.
  func askBluetooth() {
    if asking == nil { asking = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    refresh()
    if bluetooth != .unasked { asking = nil }
  }
  func refresh() {
    let (now, status) = (Self.now, SMAppService.mainApp.status)
    if status != login { login = status }
    guard now != bluetooth else { return }
    bluetooth = now
    if now == .allowed { onBluetooth() }
  }

  func openAtLogin(_ on: Bool) {
    loginProblem = nil
    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
    catch { loginProblem = "macOS did not accept that. Move Tunedeck to Applications and try again." }
    login = SMAppService.mainApp.status
    if on, login == .requiresApproval { loginProblem = nil }
  }

  static func settings(_ page: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
  }
}
