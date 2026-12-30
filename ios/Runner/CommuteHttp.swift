import Foundation

enum CommuteHttp {
  static func start(direction: String, completion: @escaping (NSDictionary?) -> Void) {
    let device = CommuteStore.deviceId ?? ""
    rpc(
      "commute_start",
      body: [
        "p_direction": direction,
        "p_event_time": isoNow(),
        "p_device_id": device,
      ],
      completion: completion
    )
  }

  static func sendLocation(
    sessionId: String,
    lat: Double,
    lng: Double,
    accuracy: Double,
    speed: Double,
    completion: @escaping (NSDictionary?) -> Void
  ) {
    rpc(
      "commute_location",
      body: [
        "p_session_id": sessionId,
        "p_lat": lat,
        "p_lng": lng,
        "p_accuracy_m": accuracy,
        "p_speed": speed,
        "p_recorded_at": isoNow(),
      ],
      completion: completion
    )
  }

  static func end(sessionId: String?, reason: String, completion: ((NSDictionary?) -> Void)? = nil) {
    var body: [String: Any] = ["p_reason": reason]
    if let sessionId { body["p_session_id"] = sessionId }
    rpc("commute_end", body: body, completion: completion ?? { _ in })
  }

  static func sendDestLocation(
    tripId: String,
    lat: Double,
    lng: Double,
    accuracy: Double,
    speed: Double,
    completion: @escaping (NSDictionary?) -> Void
  ) {
    rpc(
      "destination_trip_location",
      body: [
        "p_trip_id": tripId,
        "p_lat": lat,
        "p_lng": lng,
        "p_accuracy_m": accuracy,
        "p_speed": speed,
        "p_recorded_at": isoNow(),
      ],
      completion: completion
    )
  }

  static func endDest(tripId: String?, reason: String, completion: ((NSDictionary?) -> Void)? = nil) {
    var body: [String: Any] = ["p_reason": reason]
    if let tripId { body["p_trip_id"] = tripId }
    rpc("destination_trip_end", body: body, completion: completion ?? { _ in })
  }

  private static func rpc(
    _ name: String,
    body: [String: Any],
    completion: @escaping (NSDictionary?) -> Void
  ) {
    ensureToken { token in
      guard let token,
            let urlStr = CommuteStore.supabaseUrl,
            let anon = CommuteStore.anonKey,
            let url = URL(string: "\(urlStr)/rest/v1/rpc/\(name)")
      else {
        completion(nil)
        return
      }
      var req = URLRequest(url: url)
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.setValue(anon, forHTTPHeaderField: "apikey")
      req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      req.httpBody = try? JSONSerialization.data(withJSONObject: body)
      URLSession.shared.dataTask(with: req) { data, response, _ in
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code >= 200, code < 300, let data else {
          completion(nil)
          return
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary
        completion(json ?? [:])
      }.resume()
    }
  }

  private static func ensureToken(completion: @escaping (String?) -> Void) {
    let token = CommuteStore.accessToken
    let expires = CommuteStore.expiresAt
    let now = Int(Date().timeIntervalSince1970)
    if let token, expires == 0 || expires - now > 30 {
      completion(token)
      return
    }
    if CommuteStore.flutterOwnsRefresh {
      completion(token)
      return
    }
    refresh(completion: completion)
  }

  private static func refresh(completion: @escaping (String?) -> Void) {
    guard let urlStr = CommuteStore.supabaseUrl,
          let anon = CommuteStore.anonKey,
          let refresh = CommuteStore.refreshToken,
          let url = URL(string: "\(urlStr)/auth/v1/token?grant_type=refresh_token")
    else {
      completion(nil)
      return
    }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(anon, forHTTPHeaderField: "apikey")
    req.httpBody = try? JSONSerialization.data(withJSONObject: ["refresh_token": refresh])
    URLSession.shared.dataTask(with: req) { data, response, _ in
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      guard code >= 200, code < 300, let data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else {
        completion(nil)
        return
      }
      CommuteStore.applyToken(json)
      completion(json["access_token"] as? String)
    }.resume()
  }

  private static func isoNow() -> String {
    ISO8601DateFormatter().string(from: Date())
  }
}

enum CommuteStore {
  private static let defaults = UserDefaults.standard

  static var supabaseUrl: String? { defaults.string(forKey: "pino.supabase_url") }
  static var anonKey: String? { defaults.string(forKey: "pino.anon_key") }
  static var accessToken: String? { readKeychain("pino.access") }
  static var refreshToken: String? { readKeychain("pino.refresh") }
  static var expiresAt: Int { defaults.integer(forKey: "pino.expires_at") }
  static var deviceId: String? { defaults.string(forKey: "pino.device_id") }
  static var sessionId: String? { defaults.string(forKey: "pino.session_id") }
  static var enabled: Bool { defaults.bool(forKey: "pino.commute_enabled") }
  static var destTripId: String? { defaults.string(forKey: "pino.dest_trip_id") }
  static var destLabel: String? { defaults.string(forKey: "pino.dest_label") }

  static var flutterOwnsRefresh: Bool {
    let at = defaults.double(forKey: "pino.flutter_active_at")
    return Date().timeIntervalSince1970 - at < 30
  }

  static func saveSession(url: String, anon: String, access: String, refresh: String, expiresAt: Int) {
    defaults.set(url, forKey: "pino.supabase_url")
    defaults.set(anon, forKey: "pino.anon_key")
    defaults.set(expiresAt, forKey: "pino.expires_at")
    writeKeychain("pino.access", access)
    writeKeychain("pino.refresh", refresh)
  }

  static func savePlaces(
    deviceId: String,
    homeLat: Double, homeLng: Double, homeRadius: Double,
    workLat: Double, workLng: Double, workRadius: Double
  ) {
    defaults.set(true, forKey: "pino.commute_enabled")
    defaults.set(deviceId, forKey: "pino.device_id")
    defaults.set(homeLat, forKey: "pino.home_lat")
    defaults.set(homeLng, forKey: "pino.home_lng")
    defaults.set(homeRadius, forKey: "pino.home_radius")
    defaults.set(workLat, forKey: "pino.work_lat")
    defaults.set(workLng, forKey: "pino.work_lng")
    defaults.set(workRadius, forKey: "pino.work_radius")
  }

  static func setSession(_ id: String?) {
    defaults.set(id, forKey: "pino.session_id")
  }

  static func saveDestTrip(
    tripId: String,
    lat: Double,
    lng: Double,
    radius: Double,
    label: String,
    expiresAt: String
  ) {
    defaults.set(tripId, forKey: "pino.dest_trip_id")
    defaults.set(lat, forKey: "pino.dest_lat")
    defaults.set(lng, forKey: "pino.dest_lng")
    defaults.set(radius, forKey: "pino.dest_radius")
    defaults.set(label, forKey: "pino.dest_label")
    defaults.set(expiresAt, forKey: "pino.dest_expires")
  }

  static func clearDestTrip() {
    defaults.removeObject(forKey: "pino.dest_trip_id")
    defaults.removeObject(forKey: "pino.dest_lat")
    defaults.removeObject(forKey: "pino.dest_lng")
    defaults.removeObject(forKey: "pino.dest_radius")
    defaults.removeObject(forKey: "pino.dest_label")
    defaults.removeObject(forKey: "pino.dest_expires")
  }

  static func destRegion() -> (lat: Double, lng: Double, radius: Double)? {
    guard destTripId != nil else { return nil }
    return (
      defaults.double(forKey: "pino.dest_lat"),
      defaults.double(forKey: "pino.dest_lng"),
      defaults.double(forKey: "pino.dest_radius")
    )
  }

  static func clear() {
    defaults.set(false, forKey: "pino.commute_enabled")
    defaults.removeObject(forKey: "pino.session_id")
  }

  static func flutterForeground(_ active: Bool) {
    defaults.set(active ? Date().timeIntervalSince1970 : 0, forKey: "pino.flutter_active_at")
  }

  static func applyToken(_ json: [String: Any]) {
    if let access = json["access_token"] as? String {
      writeKeychain("pino.access", access)
    }
    if let refresh = json["refresh_token"] as? String {
      writeKeychain("pino.refresh", refresh)
    }
    if let exp = json["expires_at"] as? Int {
      defaults.set(exp, forKey: "pino.expires_at")
    }
  }

  static func homeRegion() -> (lat: Double, lng: Double, radius: Double)? {
    guard enabled else { return nil }
    return (
      defaults.double(forKey: "pino.home_lat"),
      defaults.double(forKey: "pino.home_lng"),
      defaults.double(forKey: "pino.home_radius")
    )
  }

  static func workRegion() -> (lat: Double, lng: Double, radius: Double)? {
    guard enabled else { return nil }
    return (
      defaults.double(forKey: "pino.work_lat"),
      defaults.double(forKey: "pino.work_lng"),
      defaults.double(forKey: "pino.work_radius")
    )
  }

  private static func writeKeychain(_ key: String, _ value: String) {
    let data = Data(value.utf8)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccount as String: key,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    SecItemDelete(query as CFDictionary)
    var add = query
    add[kSecValueData as String] = data
    SecItemAdd(add as CFDictionary, nil)
  }

  private static func readKeychain(_ key: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccount as String: key,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var out: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &out)
    guard status == errSecSuccess, let data = out as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }
}
