#if !targetEnvironment(simulator)
import Foundation
import idevice
import UIKit
import UserNotifications

/// Makes this iPad's control key on the iPad itself, with no Mac: OpenPad offers itself as a computer to pair with,
/// and the owner types a code in the Settings app. Only the owner can start it, from OpenPad's settings; the AI has no tool for it.
/// The code and the key never go to a file or the log.
@MainActor final class ControlPairing: ObservableObject {
    enum Step: Equatable {
        case idle
        /// Offered. The owner types this code in the Settings app.
        case waiting(code: String)
        case checking
        case done
        case failed(String)
    }

    static let shared = ControlPairing()
    @Published private(set) var step = Step.idle

    private var attempt: Attempt?
    private var service: NetService?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var staysAwake = false
    private let log = AppLogger(category: "ControlPairing")

    /// What the waiting thread and the main thread share.
    private final class Attempt: @unchecked Sendable {
        let host: OpaquePointer
        let code: String
        private let lock = NSLock()
        private var listening: Int32
        private var talking: Int32 = -1
        private var cancelled = false

        init(host: OpaquePointer, code: String, listening: Int32) { (self.host, self.code, self.listening) = (host, code, listening) }

        var isCancelled: Bool { lock.withLock { cancelled } }
        var socket: Int32 { lock.withLock { listening } }
        func talk(on fd: Int32) { lock.withLock { talking = fd } }

        /// Wakes the waiting thread wherever it is. The library reads its own copy of the socket, so closing is not enough.
        func cancel() {
            lock.withLock {
                cancelled = true
                if talking >= 0 { shutdown(talking, SHUT_RDWR) }
                if listening >= 0 { shutdown(listening, SHUT_RDWR); close(listening); listening = -1 }
            }
        }
    }

    func start() {
        switch step {
        case .waiting, .checking: return
        default: break
        }
        guard !ScreenControl.shared.isWorking else {
            step = .failed("A task is using the control connection. Try again when it has finished.")
            return
        }
        do {
            var host: OpaquePointer?
            var name: UnsafeMutablePointer<CChar>?
            var records: UnsafeMutablePointer<UInt8>?
            var length: UInt = 0
            // A computer's model on purpose: iPadOS only pairs with what looks like a computer. Never without a code.
            if let ffiError = pairable_host_prepare("OpenPad", nil, false, &host, &name, &records, &length, nil) {
                throw DeviceSession.shared.error(from: ffiError, fallback: "Pairing could not be prepared")
            }
            guard let host, let name, let records else { throw DeviceSession.shared.makeError("Pairing could not be prepared") }
            defer { idevice_string_free(name); idevice_data_free(records, length) }
            let plist = try PropertyListSerialization.propertyList(from: Data(bytes: records, count: Int(length)), format: nil)
            guard let texts = plist as? [String: String] else {
                pairable_host_free(host)
                throw DeviceSession.shared.makeError("Pairing could not be prepared")
            }
            let (socket, port): (Int32, Int32)
            do { (socket, port) = try Self.listen() } catch { pairable_host_free(host); throw error }

            let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
            let attempt = Attempt(host: host, code: code, listening: socket)
            self.attempt = attempt
            let service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.", name: String(cString: name), port: port)
            service.setTXTRecord(NetService.data(fromTXTRecord: texts.mapValues { Data($0.utf8) }))
            service.publish()
            self.service = service
            // The owner leaves for the Settings app. iPadOS would stop OpenPad after half a minute there,
            // which is too short to find the screen and type a code, so OpenPad stays awake the way a backup does.
            KeepAlive.Backup.begin()
            staysAwake = true
            background = UIApplication.shared.beginBackgroundTask(withName: "Pairing") { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.background != .invalid else { return }
                    UIApplication.shared.endBackgroundTask(self.background)
                    self.background = .invalid
                }
            }
            step = .waiting(code: code)
            log.info("offered on port \(port)")
            Thread.detachNewThread { [weak self] in
                let key = Self.wait(attempt)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.arrived(key, from: attempt) } }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                guard let self, self.attempt === attempt, case .waiting = self.step else { return }
                self.stop(.failed("No code was typed for five minutes, so pairing stopped. Nothing was changed."))
            }
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    func cancel() { stop(.idle) }

    private func stop(_ next: Step) {
        attempt?.cancel()
        attempt = nil
        service?.stop()
        service = nil
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
        if staysAwake { KeepAlive.Backup.end() }
        staysAwake = false
        step = next
    }

    /// A dual-stack socket on a free port.
    nonisolated private static func listen() throws -> (socket: Int32, port: Int32) {
        let fd = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DeviceSession.shared.makeError("Pairing could not open a connection") }
        var (off, on): (Int32, Int32) = (0, 1)
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        var size = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && Darwin.listen(fd, 4) == 0 && getsockname(fd, $0, &size) == 0 }
        }
        guard bound else {
            close(fd)
            throw DeviceSession.shared.makeError("Pairing could not open a connection")
        }
        return (fd, Int32(UInt16(bigEndian: address.sin6_port)))
    }

    /// Waits for this iPad to connect and for the owner to type the code. Returns the new key, or nil when cancelled.
    nonisolated private static func wait(_ attempt: Attempt) -> Data? {
        defer { pairable_host_free(attempt.host) }
        while !attempt.isCancelled {
            let fd = accept(attempt.socket, nil, nil)
            guard fd >= 0 else { break }
            attempt.talk(on: fd)
            var file: OpaquePointer?
            let ffiError = pairable_host_accept_fd_with_code(attempt.host, fd, attempt.code, nil, &file)
            attempt.talk(on: -1)
            close(fd)
            // A wrong code, or a visit that only looked: wait for the next one.
            if let ffiError { idevice_error_free(ffiError); continue }
            guard let file else { continue }
            defer { rp_pairing_file_free(file) }
            var bytes: UnsafeMutablePointer<UInt8>?
            var length: UInt = 0
            if let ffiError = rp_pairing_file_to_bytes(file, &bytes, &length) { idevice_error_free(ffiError); return nil }
            guard let bytes else { return nil }
            defer { idevice_data_free(bytes, length) }
            return Data(bytes: bytes, count: Int(length))
        }
        return nil
    }

    /// The new key is used once before it replaces the old one, so a key that does not work never costs a working one.
    private func arrived(_ key: Data?, from finished: Attempt) {
        guard attempt === finished else { return }
        guard let key else { return stop(.failed("Pairing did not finish. Nothing was changed.")) }
        attempt?.cancel()
        attempt = nil
        service?.stop()
        service = nil
        step = .checking
        Task {
            var problem: String?
            await ControlConnection.close()
            ControlKey.trying = key
            do {
                try await ControlConnection.open(forScreen: false)
                _ = try await ControlConnection.offMain { try DeviceSession.shared.batteryRegistry() }
                if !ControlKey.save(key) { problem = "The new key could not be stored." }
            } catch {
                problem = "The new key did not work: \(error.localizedDescription)"
            }
            ControlKey.trying = nil
            await ControlConnection.close()
            log.info(problem == nil ? "paired" : "pairing failed the check")
            let hadKey = ControlKey.isSetUp
            stop(problem.map { .failed($0 + (hadKey ? " Your old key was kept." : "")) } ?? .done)
            Self.tell(problem == nil ? "Pairing worked. Come back to OpenPad." : "Pairing did not work. Come back to OpenPad.")
        }
    }

    /// The owner is in the Settings app when this ends. Shown only if notifications are allowed.
    private static func tell(_ message: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.body = message
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "control-pairing", content: content, trigger: nil))
    }
}
#endif
