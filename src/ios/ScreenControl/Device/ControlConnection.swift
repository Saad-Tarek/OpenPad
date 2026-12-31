#if !targetEnvironment(simulator)
import Foundation
import NetworkExtension

/// The private connection from this iPad to itself. On only while a control task runs:
/// iPadOS allows one VPN at a time, so leaving it on would push out the user's own.
enum ControlConnection {
    private static let tunnelID = (Bundle.main.bundleIdentifier ?? "") + ".ControlTunnel"

    /// Connects. Seeing and touching the screen also needs Apple's developer file, which is loaded if missing (after a restart).
    static func open(forScreen: Bool = true) async throws {
        try await startVPN()
        let device = DeviceSession.shared
        try await offMain { try device.startTunnel() }
        guard forScreen else { return }
        if try await !offMain({ try device.isDeveloperDiskImageMounted() }) {
            if !DeveloperDiskImageService.filesAreReady { try await DeveloperDiskImageService.shared.downloadMissingFiles() }
            try await offMain { try loadDeveloperFile(device) }
            // The list of services was read before the file was loaded; read it again.
            try await offMain { try device.startTunnel() }
        }
        device.startHeartbeat()
    }

    static func close() async {
        try? await offMain { DeviceSession.shared.stopTunnel() }
        try? await manager()?.connection.stopVPNTunnel()
    }

    /// Runs a blocking call away from the main thread, and gives up after a while so Stop always works.
    static func offMain<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            DispatchQueue.global(qos: .userInitiated).async { once.finish(Result { try body() }) }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) {
                guard once.finish(.failure(DeviceSession.shared.makeError("This iPad did not answer for 30 seconds"))) else { return }
                DeviceSession.shared.abandonTunnel()
            }
        }
    }

    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

        /// False when the other side finished first.
        @discardableResult func finish(_ result: Result<T, Error>) -> Bool {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
            return waiting != nil
        }
    }

    private static func loadDeveloperFile(_ device: DeviceSession) throws {
        let folder = DeveloperDiskImageService.directoryURL
        if DeveloperDiskImageService.usesCryptexDDI {
            try device.installCryptexDDI(from: folder.path)
        } else {
            try device.mountPersonalDDI(
                withImagePath: folder.appendingPathComponent("Image.dmg").path,
                trustcachePath: folder.appendingPathComponent("Image.dmg.trustcache").path,
                manifestPath: folder.appendingPathComponent("BuildManifest.plist").path
            )
        }
    }

    private static func manager() async throws -> NETunnelProviderManager? {
        try await NETunnelProviderManager.loadAllFromPreferences().first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelID
        }
    }

    private static func startVPN() async throws {
        let existing = try await manager()
        let vpn = existing ?? NETunnelProviderManager()
        if existing == nil || !vpn.isEnabled {
            let configuration = NETunnelProviderProtocol()
            configuration.providerBundleIdentifier = tunnelID
            configuration.serverAddress = "This iPad"
            vpn.protocolConfiguration = configuration
            vpn.localizedDescription = "OpenPad (this iPad only)"
            vpn.isEnabled = true
            try await vpn.saveToPreferences()
            try await vpn.loadFromPreferences()
        }
        if vpn.connection.status == .connected { return }
        try vpn.connection.startVPNTunnel()
        for _ in 0..<50 where vpn.connection.status != .connected { try await Task.sleep(for: .milliseconds(200)) }
        guard vpn.connection.status == .connected else {
            throw DeviceSession.shared.makeError("The private connection did not start")
        }
    }
}
#endif
