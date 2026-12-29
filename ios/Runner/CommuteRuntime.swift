import CoreLocation
import Flutter
import UIKit

/// Cercas e GPS do trajeto. Configurado em didFinishLaunching, sem depender do Flutter.
final class CommuteRuntime: NSObject, CLLocationManagerDelegate {
  static let shared = CommuteRuntime()

  private let manager = CLLocationManager()
  private var channel: FlutterMethodChannel?
  private var lastSent = Date.distantPast
  private var tripActive = false
  private var pendingAlways: FlutterResult?

  func prepare() {
    manager.delegate = self
    manager.allowsBackgroundLocationUpdates = true
    manager.pausesLocationUpdatesAutomatically = true
    manager.activityType = .automotiveNavigation
    restoreMonitoring()
    if CommuteStore.sessionId != nil {
      beginTripUpdates()
    }
  }

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "br.com.radarfamiliar/commute",
      binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "syncSession":
      let args = call.arguments as? [String: Any] ?? [:]
      CommuteStore.saveSession(
        url: args["supabaseUrl"] as? String ?? "",
        anon: args["anonKey"] as? String ?? "",
        access: args["accessToken"] as? String ?? "",
        refresh: args["refreshToken"] as? String ?? "",
        expiresAt: args["expiresAt"] as? Int ?? 0
      )
      result(nil)
    case "registerGeofences":
      let args = call.arguments as? [String: Any] ?? [:]
      let home = args["home"] as? [String: Any] ?? [:]
      let work = args["work"] as? [String: Any] ?? [:]
      CommuteStore.savePlaces(
        deviceId: args["deviceId"] as? String ?? "",
        homeLat: (home["lat"] as? NSNumber)?.doubleValue ?? 0,
        homeLng: (home["lng"] as? NSNumber)?.doubleValue ?? 0,
        homeRadius: (home["radiusM"] as? NSNumber)?.doubleValue ?? 200,
        workLat: (work["lat"] as? NSNumber)?.doubleValue ?? 0,
        workLng: (work["lng"] as? NSNumber)?.doubleValue ?? 0,
        workRadius: (work["radiusM"] as? NSNumber)?.doubleValue ?? 200
      )
      restoreMonitoring()
      result(nil)
    case "clear":
      stopTripUpdates()
      stopMonitoring()
      CommuteStore.clear()
      result(nil)
    case "isTripActive":
      result(tripActive || CommuteStore.sessionId != nil)
    case "stopTrip":
      CommuteHttp.end(sessionId: CommuteStore.sessionId, reason: "manual_stop")
      CommuteStore.setSession(nil)
      stopTripUpdates()
      result(nil)
    case "manufacturer":
      result("apple")
    case "requestBackgroundLocation":
      requestAlways(result: result)
    case "flutterForeground":
      let args = call.arguments as? [String: Any] ?? [:]
      CommuteStore.flutterForeground(args["active"] as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestAlways(result: @escaping FlutterResult) {
    if manager.authorizationStatus == .authorizedAlways {
      result("always")
      return
    }
    pendingAlways = result
    manager.requestAlwaysAuthorization()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
      guard let self, let pending = self.pendingAlways else { return }
      self.pendingAlways = nil
      pending(self.manager.authorizationStatus == .authorizedAlways ? "always" : "whenInUse")
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if manager.authorizationStatus == .authorizedAlways {
      restoreMonitoring()
    }
    if let pending = pendingAlways, manager.authorizationStatus != .notDetermined {
      pendingAlways = nil
      pending(manager.authorizationStatus == .authorizedAlways ? "always" : "whenInUse")
    }
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    let direction: String
    switch region.identifier {
    case "pino.home": direction = "to_work"
    case "pino.work": direction = "to_home"
    default: return
    }
    CommuteHttp.start(direction: direction) { [weak self] json in
      guard let json, (json["started"] as? Bool) == true else { return }
      CommuteStore.setSession(json["session_id"] as? String)
      DispatchQueue.main.async { self?.beginTripUpdates() }
    }
  }

  func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    guard let session = CommuteStore.sessionId else { return }
    let reason = region.identifier == "pino.home" ? "returned" : "arrived"
    CommuteHttp.end(sessionId: session, reason: reason)
    CommuteStore.setSession(nil)
    DispatchQueue.main.async { self.stopTripUpdates() }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard tripActive, let loc = locations.last, let session = CommuteStore.sessionId else { return }
    let now = Date()
    if now.timeIntervalSince(lastSent) < 30 { return }
    lastSent = now
    CommuteHttp.sendLocation(
      sessionId: session,
      lat: loc.coordinate.latitude,
      lng: loc.coordinate.longitude,
      accuracy: loc.horizontalAccuracy,
      speed: loc.speed
    ) { [weak self] json in
      if (json?["stop"] as? Bool) == true {
        CommuteStore.setSession(nil)
        DispatchQueue.main.async { self?.stopTripUpdates() }
      }
    }
  }

  private func restoreMonitoring() {
    stopMonitoring()
    guard CommuteStore.enabled else { return }
    if let home = CommuteStore.homeRegion() {
      monitor("pino.home", lat: home.lat, lng: home.lng, radius: home.radius)
    }
    if let work = CommuteStore.workRegion() {
      monitor("pino.work", lat: work.lat, lng: work.lng, radius: work.radius)
    }
  }

  private func monitor(_ id: String, lat: Double, lng: Double, radius: Double) {
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
      radius: max(100, radius),
      identifier: id
    )
    region.notifyOnEntry = true
    region.notifyOnExit = true
    manager.startMonitoring(for: region)
  }

  private func stopMonitoring() {
    for region in manager.monitoredRegions {
      manager.stopMonitoring(for: region)
    }
  }

  private func beginTripUpdates() {
    tripActive = true
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    manager.distanceFilter = 150
    manager.startUpdatingLocation()
    manager.startMonitoringSignificantLocationChanges()
  }

  private func stopTripUpdates() {
    tripActive = false
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
  }
}
