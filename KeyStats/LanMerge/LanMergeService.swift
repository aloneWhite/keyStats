import Foundation
import Network
import AppKit

enum LanMergeError: LocalizedError {
    case noHTTPPort
    case invalidURL
    case denied(String?)
    case unsupported(String?)
    case invalidResponse
    case payloadTooLarge
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .noHTTPPort:
            return NSLocalizedString("lanMerge.error.noHTTPPort", comment: "")
        case .invalidURL:
            return NSLocalizedString("lanMerge.error.invalidURL", comment: "")
        case .denied(let message):
            return message ?? NSLocalizedString("lanMerge.error.denied", comment: "")
        case .unsupported(let message):
            return message ?? NSLocalizedString("lanMerge.error.unsupported", comment: "")
        case .invalidResponse:
            return NSLocalizedString("lanMerge.error.invalidResponse", comment: "")
        case .payloadTooLarge:
            return NSLocalizedString("lanMerge.error.payloadTooLarge", comment: "")
        case .invalidPayload:
            return NSLocalizedString("lanMerge.error.invalidPayload", comment: "")
        }
    }
}

final class LanMergeService {
    static let shared = LanMergeService()

    typealias IncomingDecision = (Bool) -> Void
    typealias IncomingRequestHandler = (LanMergeRequest, @escaping IncomingDecision) -> Void

    private let queue = DispatchQueue(label: "com.keystats.lanMerge")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let deviceIdKey = "lanMergeDeviceId"
    private let lock = NSLock()

    private var listener: NWListener?
    private var udpSocket: Int32 = -1
    private var udpReadSource: DispatchSourceRead?
    private var announcementTimer: DispatchSourceTimer?
    private var cleanupTimer: DispatchSourceTimer?
    private var httpPort: Int?
    private var devicesById: [String: LanMergeDevice] = [:]
    private var isRunning = false

    var onDevicesChanged: (([LanMergeDevice]) -> Void)?
    var onIncomingRequest: IncomingRequestHandler?

    private init() {
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    var localDeviceId: String {
        if let stored = UserDefaults.standard.string(forKey: deviceIdKey), UUID(uuidString: stored) != nil {
            return stored
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: deviceIdKey)
        return generated
    }

    var localDisplayName: String {
        let name = Host.current().localizedName ?? Host.current().name ?? "Mac"
        return String(name.prefix(80))
    }

    var currentDevices: [LanMergeDevice] {
        lock.lock()
        let devices = Array(devicesById.values).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        lock.unlock()
        return devices
    }

    func start() {
        queue.async { [weak self] in
            guard let self = self, !self.isRunning else { return }
            self.isRunning = true
            self.startHTTPServer()
            self.startUDPListener()
            self.startAnnouncementTimer()
            self.startCleanupTimer()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isRunning = false
            self.announcementTimer?.cancel()
            self.cleanupTimer?.cancel()
            self.announcementTimer = nil
            self.cleanupTimer = nil
            self.udpReadSource?.cancel()
            self.udpReadSource = nil
            self.udpSocket = -1
            self.listener?.cancel()
            self.listener = nil
            self.httpPort = nil
            self.lock.lock()
            self.devicesById.removeAll()
            self.lock.unlock()
            self.publishDevices()
        }
    }

    func refresh() {
        queue.async { [weak self] in
            self?.sendAnnouncement()
        }
    }

    func requestMerge(from device: LanMergeDevice, completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let request = LanMergeRequest(
                requestId: UUID().uuidString,
                protocolVersion: LanMergeConstants.protocolVersion,
                requesterDeviceId: self.localDeviceId,
                requesterDisplayName: self.localDisplayName,
                requesterPlatform: LanMergePlatform.macOS.rawValue,
                requesterAppVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
                requestedImportMode: "merge",
                requestedAt: Date()
            )
            guard var components = URLComponents(string: "http://\(device.host):\(device.port)/v1/merge-requests") else {
                DispatchQueue.main.async { completion(.failure(LanMergeError.invalidURL)) }
                return
            }
            components.percentEncodedPath = "/v1/merge-requests"
            guard let url = components.url else {
                DispatchQueue.main.async { completion(.failure(LanMergeError.invalidURL)) }
                return
            }

            do {
                var urlRequest = URLRequest(url: url, timeoutInterval: LanMergeConstants.requestTimeout + 5)
                urlRequest.httpMethod = "POST"
                urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                urlRequest.httpBody = try self.encoder.encode(request)

                URLSession.shared.dataTask(with: urlRequest) { data, _, error in
                    if let error {
                        DispatchQueue.main.async { completion(.failure(error)) }
                        return
                    }
                    guard let data = data, data.count <= LanMergeConstants.maxPayloadBytes else {
                        DispatchQueue.main.async { completion(.failure(LanMergeError.payloadTooLarge)) }
                        return
                    }
                    self.handleMergeResponseData(data, completion: completion)
                }.resume()
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func handleMergeResponseData(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        do {
            let response = try decoder.decode(LanMergeResponse.self, from: data)
            switch response.status {
            case .accepted:
                guard let base64 = response.exportPayloadBase64,
                      let payload = Data(base64Encoded: base64),
                      payload.count <= LanMergeConstants.maxPayloadBytes else {
                    DispatchQueue.main.async { completion(.failure(LanMergeError.invalidPayload)) }
                    return
                }
                try StatsManager.shared.importStatsData(from: payload, mode: .merge)
                DispatchQueue.main.async {
                    AppDelegate.trackEvent("lan_merge_completed")
                    completion(.success(()))
                }
            case .denied:
                DispatchQueue.main.async { completion(.failure(LanMergeError.denied(response.message))) }
            case .unsupported:
                DispatchQueue.main.async { completion(.failure(LanMergeError.unsupported(response.message))) }
            case .error:
                DispatchQueue.main.async { completion(.failure(LanMergeError.invalidResponse)) }
            }
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
        }
    }

    private func startHTTPServer() {
        do {
            let parameters = NWParameters.tcp
            let listener = try NWListener(using: parameters, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = listener.port {
                    self?.httpPort = Int(port.rawValue)
                    self?.sendAnnouncement()
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("[LanMergeService] HTTP listener failed: \(error)")
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: LanMergeConstants.maxPayloadBytes) { [weak self] data, _, _, error in
            guard let self = self else { return }
            if let error {
                NSLog("[LanMergeService] HTTP receive failed: \(error)")
                connection.cancel()
                return
            }
            guard let data = data, let request = self.parseHTTPRequest(data) else {
                self.sendHTTPResponse(.error(requestId: "", message: "Invalid request"), on: connection, statusCode: 400)
                return
            }
            self.handleIncomingMergeRequest(request, on: connection)
        }
    }

    private func parseHTTPRequest(_ data: Data) -> LanMergeRequest? {
        guard let raw = String(data: data, encoding: .utf8),
              raw.hasPrefix("POST /v1/merge-requests"),
              let range = raw.range(of: "\r\n\r\n") else { return nil }
        let bodyStart = raw[range.upperBound...]
        guard let body = String(bodyStart).data(using: .utf8) else { return nil }
        return try? decoder.decode(LanMergeRequest.self, from: body)
    }

    private func handleIncomingMergeRequest(_ request: LanMergeRequest, on connection: NWConnection) {
        guard request.protocolVersion == LanMergeConstants.protocolVersion,
              request.requestedImportMode == "merge",
              UUID(uuidString: request.requestId) != nil,
              UUID(uuidString: request.requesterDeviceId) != nil else {
            sendHTTPResponse(.unsupported(requestId: request.requestId, message: "Unsupported LAN merge request"), on: connection, statusCode: 200)
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let complete: IncomingDecision = { [weak self] accepted in
                guard let self = self else { return }
                self.queue.async {
                    if accepted {
                        do {
                            let payload = try StatsManager.shared.exportStatsData()
                            self.sendHTTPResponse(.accepted(
                                requestId: request.requestId,
                                responderDeviceId: self.localDeviceId,
                                responderDisplayName: self.localDisplayName,
                                payload: payload
                            ), on: connection, statusCode: 200)
                        } catch {
                            self.sendHTTPResponse(.error(requestId: request.requestId, message: error.localizedDescription), on: connection, statusCode: 500)
                        }
                    } else {
                        self.sendHTTPResponse(.denied(requestId: request.requestId, message: "Request denied"), on: connection, statusCode: 200)
                    }
                }
            }

            if let handler = self.onIncomingRequest {
                handler(request, complete)
            } else {
                complete(false)
            }
        }
    }

    private func sendHTTPResponse(_ response: LanMergeResponse, on connection: NWConnection, statusCode: Int) {
        let statusText = statusCode == 200 ? "OK" : "Error"
        let body = (try? encoder.encode(response)) ?? Data()
        let header = """
        HTTP/1.1 \(statusCode) \(statusText)\r
        Content-Type: application/json\r
        Content-Length: \(body.count)\r
        Connection: close\r
        \r

        """
        var data = Data(header.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func startUDPListener() {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sock, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = LanMergeConstants.udpPort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(sock, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(sock)
            return
        }

        var group = ip_mreq()
        inet_pton(AF_INET, LanMergeConstants.multicastHost, &group.imr_multiaddr)
        group.imr_interface.s_addr = INADDR_ANY.bigEndian
        setsockopt(sock, IPPROTO_IP, IP_ADD_MEMBERSHIP, &group, socklen_t(MemoryLayout<ip_mreq>.size))

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.readUDPDatagram(from: sock)
        }
        source.setCancelHandler {
            close(sock)
        }
        udpSocket = sock
        udpReadSource = source
        source.resume()
    }

    private func readUDPDatagram(from sock: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var addr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                recvfrom(sock, &buffer, buffer.count, 0, sockaddrPtr, &addrLen)
            }
        }
        guard count > 0 else { return }

        var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var sourceAddr = addr.sin_addr
        inet_ntop(AF_INET, &sourceAddr, &hostBuffer, socklen_t(INET_ADDRSTRLEN))
        let host = String(cString: hostBuffer)
        let data = Data(buffer.prefix(count))
        handleAnnouncementData(data, host: host)
    }

    private func handleAnnouncementData(_ data: Data, host: String) {
        guard let announcement = try? decoder.decode(LanMergeAnnouncement.self, from: data),
              announcement.type == "keystats.announce",
              announcement.`protocol` == LanMergeConstants.protocolName,
              announcement.deviceId != localDeviceId else { return }
        let device = LanMergeDevice(announcement: announcement, host: host)
        lock.lock()
        devicesById[device.deviceId] = device
        lock.unlock()
        publishDevices()
    }

    private func startAnnouncementTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 5)
        timer.setEventHandler { [weak self] in
            self?.sendAnnouncement()
        }
        timer.resume()
        announcementTimer = timer
    }

    private func startCleanupTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            self?.evictStaleDevices()
        }
        timer.resume()
        cleanupTimer = timer
    }

    private func sendAnnouncement() {
        guard let port = httpPort else { return }
        let announcement = LanMergeAnnouncement(
            type: "keystats.announce",
            protocol: LanMergeConstants.protocolName,
            protocolVersion: LanMergeConstants.protocolVersion,
            deviceId: localDeviceId,
            displayName: localDisplayName,
            platform: LanMergePlatform.macOS.rawValue,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
            exportVersion: LanMergeConstants.exportVersion,
            httpPort: port,
            capabilities: ["merge-export"],
            sentAt: Date()
        )
        guard let data = try? encoder.encode(announcement) else { return }
        sendUDP(data)
    }

    private func sendUDP(_ data: Data) {
        data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            defer { close(sock) }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = LanMergeConstants.udpPort.bigEndian
            inet_pton(AF_INET, LanMergeConstants.multicastHost, &addr.sin_addr)

            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                    _ = Darwin.sendto(sock, baseAddress, data.count, 0, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func evictStaleDevices() {
        let cutoff = Date().addingTimeInterval(-LanMergeConstants.deviceTTL)
        lock.lock()
        let before = devicesById.count
        devicesById = devicesById.filter { $0.value.lastSeenAt >= cutoff }
        let changed = before != devicesById.count
        lock.unlock()
        if changed { publishDevices() }
    }

    private func publishDevices() {
        let devices = currentDevices
        DispatchQueue.main.async { [weak self] in
            self?.onDevicesChanged?(devices)
        }
    }
}
