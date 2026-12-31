#if !targetEnvironment(simulator)
//
//  DeviceSession.swift
//  iPhoneUse
//
//  The CoreDevice tunnel to this iPhone's own developer services, reached through
//  the loopback VPN (TunnelProvider) and the imported RP pairing file.
//

import Foundation
import idevice
import Darwin

private let appLog = AppLogger(category: "ScreenControl")

/// Finds the port remotepairingd listens on (it is not always 49152).
final class RemotePairingPortResolver: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    static let fallback: UInt16 = 49152
    private static let stateLock = NSLock()
    private static var selectedEndpoint = "Not attempted yet"

    /// The port and discovery method used for the latest connection attempt.
    static var lastAttemptDescription: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return selectedEndpoint
    }

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var resolvedPort: UInt16?

    static func resolve(timeout: TimeInterval = 5) -> UInt16 {
        let worker = RemotePairingPortResolver()
        let completion = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            worker.search(timeout: timeout)
            completion.signal()
        }
        let found = completion.wait(timeout: .now() + timeout + 1) == .success ? worker.resolvedPort : nil
        let port = found ?? fallback
        stateLock.lock()
        selectedEndpoint = "\(DeviceSession.peerIP):\(port) (\(found == nil ? "fallback" : "Bonjour"))"
        stateLock.unlock()
        return port
    }

    private func search(timeout: TimeInterval) {
        browser.delegate = self
        browser.schedule(in: .current, forMode: .default)
        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        let deadline = Date().addingTimeInterval(timeout)
        while resolvedPort == nil && Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }
        browser.stop()
        services.forEach { $0.stop() }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        if (1...65535).contains(sender.port), resolvedPort == nil {
            resolvedPort = UInt16(sender.port)
        }
    }
}

final class DeviceSession {
    static let shared = DeviceSession()
    /// The loopback VPN's peer address; packets to it come back to this phone.
    static let peerIP = "10.7.0.1"

    fileprivate struct TunnelHandles {
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?

        mutating func free() {
            if let handshake {
                rsd_handshake_free(handshake)
                self.handshake = nil
            }
            if let adapter {
                adapter_free(adapter)
                self.adapter = nil
            }
        }
    }

    private var tunnel = TunnelHandles()
    private let tunnelLock = NSLock()
    private var tunnelConnecting = false
    private var tunnelSemaphore: DispatchSemaphore?
    private var lastTunnelError: NSError?
    private var heartbeat: Heartbeat?

    var adapterHandle: OpaquePointer? { tunnel.adapter }
    var handshakeHandle: OpaquePointer? { tunnel.handshake }

    private init() {
        // Console only, and only problems: a log file could end up holding what was typed or seen.
        _ = idevice_init_logger(Warn, Disabled, nil)
    }

    func stopTunnel() {
        stopHeartbeat()
        tunnelLock.lock()
        tunnel.free()
        tunnelLock.unlock()
    }

    /// Forgets a connection a stuck call still uses. Freeing it under that call would crash the app.
    func abandonTunnel() {
        stopHeartbeat()
        tunnelLock.lock()
        tunnel = TunnelHandles()
        tunnelLock.unlock()
    }

    func makeError(_ message: String, code: Int = -1) -> NSError {
        NSError(domain: "iPhoneUse", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    func error(from ffiError: UnsafeMutablePointer<IdeviceFfiError>?, fallback: String) -> NSError {
        guard let ffiError else { return makeError(fallback) }
        let detail = ffiError.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        let error = makeError(detail == fallback ? fallback : "\(fallback): \(detail)", code: Int(ffiError.pointee.code))
        idevice_error_free(ffiError)
        return error
    }

    private func readPairingFile() throws -> OpaquePointer {
        guard let key = ControlKey.load() else { throw makeError("This iPad's control key is not set up", code: -17) }
        var pairingFile: OpaquePointer?
        let ffiError = key.withUnsafeBytes {
            rp_pairing_file_from_bytes($0.bindMemory(to: UInt8.self).baseAddress, UInt(key.count), &pairingFile)
        }
        if let ffiError { throw error(from: ffiError, fallback: "The control key could not be read") }
        guard let pairingFile else { throw makeError("The control key could not be read", code: -17) }
        return pairingFile
    }

    fileprivate func createTunnel(hostname: String) throws -> TunnelHandles {
        let pairingFile = try readPairingFile()
        defer { rp_pairing_file_free(pairingFile) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(RemotePairingPortResolver.resolve()).bigEndian
        _ = Self.peerIP.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        var tunnel = TunnelHandles()
        let ffiError = hostname.withCString { hostname in
            withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    tunnel_create_rppairing(
                        $0,
                        socklen_t(MemoryLayout<sockaddr_in>.stride),
                        hostname,
                        pairingFile,
                        nil,
                        nil,
                        &tunnel.adapter,
                        &tunnel.handshake
                    )
                }
            }
        }

        if let ffiError {
            throw error(from: ffiError, fallback: "Failed to create tunnel")
        }
        guard tunnel.adapter != nil, tunnel.handshake != nil else {
            tunnel.free()
            throw makeError("Tunnel was created without valid handles")
        }
        return tunnel
    }

    func startTunnel() throws {
        tunnelLock.lock()
        if tunnelConnecting {
            let waitSemaphore = tunnelSemaphore
            tunnelLock.unlock()

            if let waitSemaphore {
                guard waitSemaphore.wait(timeout: .now() + .seconds(15)) == .success else {
                    throw makeError("Timed out waiting for the tunnel connection", code: -19)
                }
                waitSemaphore.signal()
            }
            if let lastTunnelError {
                throw lastTunnelError
            }
            return
        }

        tunnelConnecting = true
        let completionSemaphore = DispatchSemaphore(value: 0)
        tunnelSemaphore = completionSemaphore
        tunnelLock.unlock()

        var finalError: NSError?
        defer {
            tunnelLock.lock()
            tunnelConnecting = false
            tunnelSemaphore = nil
            lastTunnelError = finalError
            tunnelLock.unlock()
            completionSemaphore.signal()
        }

        let newTunnel: TunnelHandles
        do {
            newTunnel = try createTunnel(hostname: "iPhoneUse")
        } catch let tunnelError as NSError {
            finalError = tunnelError
            throw tunnelError
        }
        tunnel.free()
        tunnel = newTunnel
    }

    func ensureTunnel() throws {
        if tunnel.adapter == nil || tunnel.handshake == nil {
            try startTunnel()
        }
    }

    /// Keeps the device's CoreDevice services from dropping us during a long agent run.
    func startHeartbeat() {
        guard heartbeat == nil else { return }
        let heartbeat = Heartbeat(session: self)
        self.heartbeat = heartbeat
        DispatchQueue.global(qos: .utility).async {
            do {
                try heartbeat.start()
            } catch {
                appLog.error("Heartbeat failed to start: \(error.localizedDescription)")
            }
        }
    }

    func stopHeartbeat() {
        let heartbeat = self.heartbeat
        self.heartbeat = nil
        DispatchQueue.global(qos: .utility).async { heartbeat?.stop() }
    }
}

/// Heartbeat marco/polo loop on its own tunnel.
private final class Heartbeat {
    private static let defaultInterval: UInt64 = 2
    private static let maxInterval: UInt64 = 3

    private let queue = DispatchQueue(label: "blog.eliot.iphoneuse.heartbeat", qos: .utility)
    private let stateLock = NSLock()
    private let startupSemaphore = DispatchSemaphore(value: 0)
    private let stoppedSemaphore = DispatchSemaphore(value: 0)
    private unowned let session: DeviceSession
    private var startupError: NSError?
    private var stopRequested = false

    init(session: DeviceSession) {
        self.session = session
    }

    func start() throws {
        queue.async { [self] in run() }
        startupSemaphore.wait()
        if let startupError { throw startupError }
    }

    func stop() {
        stateLock.lock()
        stopRequested = true
        stateLock.unlock()
        _ = stoppedSemaphore.wait(timeout: .now() + .seconds(Int(Self.maxInterval + 1)))
    }

    private func shouldStop() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopRequested
    }

    private func run() {
        var tunnel: DeviceSession.TunnelHandles
        var client: OpaquePointer?
        do {
            tunnel = try session.createTunnel(hostname: "iPhoneUseHeartbeat")
            if let ffiError = heartbeat_connect_rsd(tunnel.adapter, tunnel.handshake, &client) {
                tunnel.free()
                throw session.error(from: ffiError, fallback: "Failed to connect heartbeat")
            }
        } catch let error as NSError {
            startupError = error
            startupSemaphore.signal()
            stoppedSemaphore.signal()
            return
        }

        defer {
            if let client { heartbeat_client_free(client) }
            tunnel.free()
            stoppedSemaphore.signal()
        }
        startupSemaphore.signal()

        var interval = Self.defaultInterval
        while !shouldStop(), let client {
            var suggestedInterval: UInt64 = 0
            let ffiError = heartbeat_get_marco(client, interval, &suggestedInterval)
            if shouldStop() { break }

            if let ffiError {
                // idevice's HeartbeatError is code 100; sub_code 1 = SleepyTime, 2 = Timeout.
                let (code, subCode) = (ffiError.pointee.code, ffiError.pointee.sub_code)
                let description = session.error(from: ffiError, fallback: "Heartbeat failed").localizedDescription
                if code == 100, subCode == 2 {
                    interval = Self.defaultInterval
                    continue
                }
                // Anything else ends the loop: a closed connection fails in microseconds, and
                // retrying it busy-loops until iOS kills the app for background CPU use.
                appLog.error("Heartbeat stopped: \(description)")
                break
            }

            interval = min(max(suggestedInterval, 1), Self.maxInterval)
            if let ffiError = heartbeat_send_polo(client) {
                let description = session.error(from: ffiError, fallback: "Failed to reply to heartbeat").localizedDescription
                appLog.error("Heartbeat warning: \(description)")
                interval = Self.defaultInterval
            }
        }
    }
}
#endif
