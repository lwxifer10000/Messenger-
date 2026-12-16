import CoreLocation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = Notifier.shared
    MeshEngine.shared.startIfStored()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ChatLocationPlugin") {
      ChatLocationPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RipploMeshPlugin") {
      RipploMeshPlugin.register(with: registrar)
    }
  }
}

private final class ChatLocationPlugin: NSObject, FlutterPlugin, CLLocationManagerDelegate {
  private var manager: CLLocationManager?
  private var pending: FlutterResult?
  private var deadline: Timer?
  private var started = Date.distantFuture

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "messenger/chat_location", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(ChatLocationPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "cancel":
      finish(error("cancelled"))
      result(nil)
    case "current":
      guard pending == nil else { result(error("unavailable")); return }
      pending = result
      let location = CLLocationManager()
      manager = location
      location.desiredAccuracy = kCLLocationAccuracyBest
      location.delegate = self
      if location.authorizationStatus == .notDetermined {
        location.requestWhenInUseAuthorization()
      } else {
        locationManagerDidChangeAuthorization(location)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func locationManagerDidChangeAuthorization(_ location: CLLocationManager) {
    guard location === manager, pending != nil else { return }
    switch location.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      guard deadline == nil else { return }
      started = Date()
      deadline = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { [weak self] _ in
        self?.finish(FlutterError(code: "timeout", message: nil, details: nil))
      }
      location.startUpdatingLocation()
    case .notDetermined: break
    default: finish(error("permission"))
    }
  }

  func locationManager(_ location: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
    guard location === manager, let fix = fixes.last, fix.timestamp >= started,
          fix.horizontalAccuracy >= 0 else { return }
    finish([fix.coordinate.latitude, fix.coordinate.longitude, fix.horizontalAccuracy])
  }

  func locationManager(_ location: CLLocationManager, didFailWithError failure: Error) {
    guard location === manager else { return }
    if (failure as? CLError)?.code != .locationUnknown { finish(error("unavailable")) }
  }

  private func error(_ code: String) -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  private func finish(_ value: Any) {
    manager?.stopUpdatingLocation()
    manager?.delegate = nil
    manager = nil
    deadline?.invalidate()
    deadline = nil
    let callback = pending
    pending = nil
    callback?(value)
  }
}
