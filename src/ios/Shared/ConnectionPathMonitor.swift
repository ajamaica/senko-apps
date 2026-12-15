import Foundation
import Network

final class NetworkMonitor: @unchecked Sendable {
    static let shared = NetworkMonitor()
    private let pathMonitor = NWPathMonitor()
    private let delivery = DispatchQueue(label: "senko.connection-path")
    private let startLock = NSLock()
    private var started = false
    private var interfaceTypes = Set<NWInterface.InterfaceType>()

    private init() {}

    func start() {
        startLock.lock()
        defer { startLock.unlock() }
        guard !started else { return }
        started = true
        SandboxKernel.shared.refreshDNS()
        interfaceTypes = Set(pathMonitor.currentPath.availableInterfaces.map(\.type))
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            SandboxKernel.shared.refreshDNS()
            let next = Set(path.availableInterfaces.map(\.type))
            guard next != self.interfaceTypes else { return }
            self.interfaceTypes = next
            LLMSessionRegistry.shared.evictAllConnections(reason: path.status == .satisfied ? "interface-change" : "connectivity-lost")
        }
        pathMonitor.start(queue: delivery)
    }
}
