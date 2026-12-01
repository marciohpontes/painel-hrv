import Foundation
import CoreLocation

/// Posição do iPad para o mapa 3D (o carro andando na cidade).
/// Atenção: o iPad Pro 12,9" só Wi-Fi (A1584) não tem GPS. Sem Wi-Fi conhecido por perto,
/// a posição costuma não vir, e o mapa usa a cidade escolhida no clima.
final class Localizacao: NSObject, CLLocationManagerDelegate {
    private let gerente = CLLocationManager()
    private let trava = NSLock()
    private var ultima: CLLocation?

    func iniciar() {
        gerente.delegate = self
        gerente.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        gerente.distanceFilter = 3
        gerente.requestWhenInUseAuthorization()
        gerente.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        m.startUpdatingLocation()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locais: [CLLocation]) {
        trava.lock(); ultima = locais.last; trava.unlock()
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    /// Última posição boa (de até 30 s atrás), ou nil.
    func atual() -> [String: Any]? {
        trava.lock(); defer { trava.unlock() }
        guard let l = ultima, l.horizontalAccuracy > 0, Date().timeIntervalSince(l.timestamp) < 30 else { return nil }
        return ["lat": l.coordinate.latitude, "lng": l.coordinate.longitude,
                "precisao": l.horizontalAccuracy,
                "rumo": l.course >= 0 ? l.course : -1,
                "vel": l.speed >= 0 ? l.speed * 3.6 : -1]
    }
}
