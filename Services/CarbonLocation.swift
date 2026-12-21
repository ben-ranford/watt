import CoreLocation
import Foundation

enum CarbonLocationState: Equatable {
    case idle, detecting, suggested(CarbonRegion), unavailable
}

enum CarbonRegionSuggestion {
    /// Conservative interior rectangles. Boundary, offshore and unsupported fixes
    /// fall back to manual selection; locations are never sent to a geocoder.
    static func region(latitude: Double, longitude: Double, accuracy: Double) -> CarbonRegion? {
        guard latitude.isFinite, longitude.isFinite, accuracy.isFinite,
              abs(latitude) <= 90, abs(longitude) <= 180,
              accuracy >= 0, accuracy <= 25_000 else { return nil }
        let latPadding = accuracy / 110_000
        let lonPadding = accuracy / (110_000 * max(0.1, cos(latitude * .pi / 180)))
        func within(_ south: Double, _ north: Double, _ west: Double, _ east: Double) -> Bool {
            latitude - latPadding > south && latitude + latPadding < north &&
            longitude - lonPadding > west && longitude + lonPadding < east
        }
        // Interior areas of England, Scotland and Wales, excluding Ireland,
        // Northern Ireland, islands and the Channel.
        if within(51.0, 55.7, -2.4, 0.6) || within(53.0, 55.5, -4.0, -2.4) ||
            within(55.7, 58.1, -4.8, -2.2) || within(51.45, 53.1, -4.2, -2.4) {
            return .greatBritain
        }
        let matches: [(CarbonRegion, Bool)] = [
            (.nsw, within(-36.5, -29.1, 142.0, 151.9)),
            (.qld, within(-28.0, -11.0, 139.0, 153.6)),
            (.vic, within(-38.5, -36.0, 141.3, 149.0)),
            (.sa, within(-35.8, -26.2, 130.0, 140.7)),
            (.tas, within(-43.5, -40.7, 144.6, 148.2))
        ]
        let regions = matches.filter(\.1).map(\.0)
        return regions.count == 1 ? regions.first : nil
    }
}

@MainActor
protocol CarbonLocationDetecting: AnyObject {
    func detect() async -> CarbonRegion?
    func cancel()
}

@MainActor
final class SystemCarbonLocationDetector: NSObject, CarbonLocationDetecting, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var continuation: CheckedContinuation<CarbonRegion?, Never>?
    private var timeout: Task<Void, Never>?
    private var requestedLocation = false
    private var requestID: UUID?

    func detect() async -> CarbonRegion? {
        cancel()
        let token = UUID()
        requestID = token
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                self.continuation = continuation
                let manager = CLLocationManager()
                self.manager = manager
                requestedLocation = false
                manager.delegate = self
                manager.desiredAccuracy = kCLLocationAccuracyKilometer
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    self?.cancel(token: token)
                }
                switch manager.authorizationStatus {
                case .notDetermined: manager.requestWhenInUseAuthorization()
                case .authorizedAlways: requestOnce(manager)
                case .denied, .restricted: cancel()
                @unknown default: cancel()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(token: token) }
        }
    }

    private func requestOnce(_ manager: CLLocationManager) {
        guard self.manager === manager, !requestedLocation else { return }
        requestedLocation = true
        manager.requestLocation()
    }

    func cancel() { finish(nil) }

    private func cancel(token: UUID) {
        guard requestID == token else { return }
        cancel()
    }

    private func finish(_ region: CarbonRegion?) {
        timeout?.cancel()
        timeout = nil
        manager?.stopUpdatingLocation()
        manager?.delegate = nil
        manager = nil
        requestID = nil
        let pending = continuation
        continuation = nil
        pending?.resume(returning: region)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways: requestOnce(manager)
        case .denied, .restricted: cancel()
        case .notDetermined: break
        @unknown default: cancel()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager else { return }
        guard let location = locations.last,
              abs(location.timestamp.timeIntervalSinceNow) <= 120 else { cancel(); return }
        let coordinate = location.coordinate
        finish(CarbonRegionSuggestion.region(latitude: coordinate.latitude, longitude: coordinate.longitude,
                                             accuracy: location.horizontalAccuracy))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if self.manager === manager { cancel() }
    }
}
