import Foundation
import Network
import Observation

/// Native macOS network reachability monitor using Network.framework's NWPathMonitor.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline: Bool = true
    private(set) var interfaceDescription: String = "Conectado"

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.pafleraf.auratube.network-monitor")

    init() {
        self.monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let desc: String
            if !online {
                desc = "Sin conexión"
            } else if path.usesInterfaceType(.wifi) {
                desc = "Wi-Fi"
            } else if path.usesInterfaceType(.wiredEthernet) {
                desc = "Ethernet"
            } else if path.usesInterfaceType(.cellular) {
                desc = "Datos móviles"
            } else {
                desc = "Conectado"
            }

            Task { @MainActor [weak self] in
                self?.isOnline = online
                self?.interfaceDescription = desc
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
