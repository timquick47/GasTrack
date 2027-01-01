import CoreLocation
import UIKit
import GasTrackCore
import SwiftUI
import UserNotifications

@MainActor
final class Tracking: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = Tracking()
    @Published private(set) var drafts: [Trip] = []
    @Published private(set) var enabled = false
    @Published private(set) var driving = false
    @Published private(set) var permission = "Off"
    @Published private(set) var issue: String?
    private let location = CLLocationManager()
    private var engine = TripEngine()
    private var scope: String?
    private var stationaryTimer: Timer?
    private var newestMoving: Date?
    private var lastCheck: Date?
    private struct Snapshot: Codable { let active: TripEngine.Active?; let drafts: [Trip] }

    private override init() {
        super.init()
        location.activityType = .automotiveNavigation
        location.allowsBackgroundLocationUpdates = true
        location.pausesLocationUpdatesAutomatically = false
        location.distanceFilter = kCLDistanceFilterNone
        location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        location.showsBackgroundLocationIndicator = true
        location.delegate = self
    }
    func bind(_ account: UUID?, family: UUID?) {
        let next = account.flatMap { u in family.map { "\(u.uuidString).\($0.uuidString)" } }
        guard next != scope else { return }
        disable(preserveOptIn: true)
        scope = next
        drafts = []
        engine = TripEngine()
        if let next {
            if let data = UserDefaults.standard.data(forKey:"tracking.state." + next),
               let snapshot = try? JSONDecoder().decode(Snapshot.self, from:data) {
                engine = TripEngine(restore:snapshot.active)
                drafts = snapshot.drafts
                driving = engine.active != nil
            }
            enabled = UserDefaults.standard.bool(forKey:"tracking.enabled." + next)
            configure()
        }
    }
    func enable() {
        guard let scope else { return }
        enabled = true
        UserDefaults.standard.set(true, forKey:"tracking.enabled." + scope)
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) }
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        } else if location.authorizationStatus == .authorizedWhenInUse {
            location.requestAlwaysAuthorization()
        }
        configure()
    }
    func disable(preserveOptIn: Bool = false) {
        if !preserveOptIn, let scope {
            UserDefaults.standard.set(false, forKey:"tracking.enabled." + scope)
            if let trip = engine.finish() { add(trip, notify:false) }
            engine = TripEngine()
            persist()
        }
        enabled = false
        driving = false
        stationaryTimer?.invalidate()
        stationaryTimer = nil
        newestMoving = nil
        lastCheck = nil
        location.stopUpdatingLocation()
        location.stopMonitoringSignificantLocationChanges()
        permission = "Off"
    }
    func remove(_ id: UUID) {
        drafts.removeAll { $0.id == id }
        persist()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[id.uuidString])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[id.uuidString])
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { configure() }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code != .locationUnknown { issue = "Location tracking is temporarily unavailable." }
    }
    private func configure() {
        guard enabled else { return }
        switch location.authorizationStatus {
        case .authorizedAlways:
            permission = location.accuracyAuthorization == .fullAccuracy ? "On" : "Turn on Precise Location"
            if CLLocationManager.significantLocationChangeMonitoringAvailable() {
                location.startMonitoringSignificantLocationChanges()
            }
            location.startUpdatingLocation()
        case .authorizedWhenInUse:
            permission = "Allow Always for background tracking"
            location.startUpdatingLocation()
        case .denied, .restricted: permission = "Location access is off in Settings"
        case .notDetermined: permission = "Waiting for permission"
        @unknown default: permission = "Check location access in Settings"
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
        guard enabled, scope != nil else { return }
        issue = nil
        for p in fixes where abs(p.timestamp.timeIntervalSinceNow) < 120 && (0...40).contains(p.horizontalAccuracy) {
            if let lastCheck, p.timestamp <= lastCheck { continue }
            lastCheck = p.timestamp
            let fix = Fix(time:p.timestamp, accuracy:p.horizontalAccuracy, speed:p.speed < 0 ? nil : p.speed,
                          lat:p.coordinate.latitude, lon:p.coordinate.longitude)
            if let trip = engine.accept(fix) { add(trip) }
            driving = engine.active != nil
            if let speed = fix.speed, speed > TripEngine.drivingStartSpeed {
                location.desiredAccuracy = kCLLocationAccuracyBest
                newestMoving = p.timestamp
            }
            if driving {
                location.desiredAccuracy = kCLLocationAccuracyBest
                if let speed = fix.speed, speed >= TripEngine.movingTripSpeed {
                    newestMoving = p.timestamp
                    stationaryTimer?.invalidate()
                    stationaryTimer = nil
                } else if let speed = fix.speed, speed < TripEngine.movingTripSpeed, stationaryTimer == nil {
                    let wait = max(5, engine.parkingSeconds - p.timestamp.timeIntervalSince(newestMoving ?? p.timestamp))
                    stationaryTimer = Timer.scheduledTimer(withTimeInterval:wait, repeats:false) { [weak self] _ in
                        Task { @MainActor in self?.finishStationary() }
                    }
                }
            } else if (newestMoving?.timeIntervalSinceNow ?? -60) < -20 {
                stationaryTimer?.invalidate()
                stationaryTimer = nil
                // Keep enough accuracy to start short trips; validate battery on real drives.
                location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            }
            persist()
        }
    }
    private func finishStationary() {
        stationaryTimer = nil
        guard enabled, driving else { return }
        // Don't treat a vanished location feed as parking.
        guard let lastCheck, Date().timeIntervalSince(lastCheck) < 45 else { return }
        if let trip = engine.finish() { add(trip) }
        driving = false
        persist()
    }
    private func persist() {
        guard let scope, let data = try? JSONEncoder().encode(Snapshot(active:engine.active, drafts:drafts)) else { return }
        UserDefaults.standard.set(data, forKey:"tracking.state." + scope)
    }
    private func add(_ trip: Trip, notify: Bool = true) {
        guard !drafts.contains(where: { $0.id == trip.id }) else { return }
        drafts.append(trip)
        persist()
        guard notify else { return }
        let content = UNMutableNotificationContent()
        content.title = "Review your GasTrack trip"
        content.body = "Were you driving? Open GasTrack to confirm or discard the trip."
        content.sound = .default
        Task { try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:trip.id.uuidString, content:content, trigger:nil)) }
    }
}

@MainActor
final class GasTrackDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions opts: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        if let uid = TokenStore.read()?.user.id,
           let value = UserDefaults.standard.string(forKey:"family." + uid.uuidString),
           let family = UUID(uuidString:value) {
            Tracking.shared.bind(uid, family:family)
        }
        return true
    }
}
