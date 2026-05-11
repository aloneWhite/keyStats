import Foundation

enum LanMergeConstants {
    static let protocolName = "keystats-lan-merge"
    static let protocolVersion = 1
    static let exportVersion = 1
    static let multicastHost = "239.255.42.88"
    static let udpPort: UInt16 = 44888
    static let deviceTTL: TimeInterval = 15
    static let requestTimeout: TimeInterval = 60
    static let maxPayloadBytes = 10_485_760
}

enum LanMergePlatform: String, Codable {
    case macOS
    case windows = "Windows"
}

enum LanMergeResponseStatus: String, Codable {
    case accepted
    case denied
    case unsupported
    case error
}

struct LanMergeAnnouncement: Codable {
    let type: String
    let `protocol`: String
    let protocolVersion: Int
    let deviceId: String
    let displayName: String
    let platform: String
    let appVersion: String
    let exportVersion: Int
    let httpPort: Int
    let capabilities: [String]
    let sentAt: Date
}

struct LanMergeDevice: Identifiable, Equatable {
    let id: String
    let deviceId: String
    var displayName: String
    var platform: String
    var appVersion: String
    var protocolVersion: Int
    var exportVersion: Int
    var host: String
    var port: Int
    var lastSeenAt: Date

    var isCompatible: Bool {
        protocolVersion == LanMergeConstants.protocolVersion &&
            exportVersion == LanMergeConstants.exportVersion
    }

    var compatibilityMessage: String? {
        if protocolVersion != LanMergeConstants.protocolVersion {
            return NSLocalizedString("lanMerge.compatibility.protocol", comment: "")
        }
        if exportVersion != LanMergeConstants.exportVersion {
            return NSLocalizedString("lanMerge.compatibility.export", comment: "")
        }
        return nil
    }

    init(announcement: LanMergeAnnouncement, host: String, lastSeenAt: Date = Date()) {
        self.id = announcement.deviceId
        self.deviceId = announcement.deviceId
        self.displayName = announcement.displayName
        self.platform = announcement.platform
        self.appVersion = announcement.appVersion
        self.protocolVersion = announcement.protocolVersion
        self.exportVersion = announcement.exportVersion
        self.host = host
        self.port = announcement.httpPort
        self.lastSeenAt = lastSeenAt
    }
}

struct LanMergeRequest: Codable {
    let requestId: String
    let protocolVersion: Int
    let requesterDeviceId: String
    let requesterDisplayName: String
    let requesterPlatform: String
    let requesterAppVersion: String
    let requestedImportMode: String
    let requestedAt: Date
}

struct LanMergeResponse: Codable {
    let status: LanMergeResponseStatus
    let requestId: String
    let responderDeviceId: String?
    let responderDisplayName: String?
    let exportVersion: Int?
    let exportPayloadBase64: String?
    let exportedAt: Date?
    let message: String?

    static func accepted(requestId: String,
                         responderDeviceId: String,
                         responderDisplayName: String,
                         payload: Data) -> LanMergeResponse {
        LanMergeResponse(
            status: .accepted,
            requestId: requestId,
            responderDeviceId: responderDeviceId,
            responderDisplayName: responderDisplayName,
            exportVersion: LanMergeConstants.exportVersion,
            exportPayloadBase64: payload.base64EncodedString(),
            exportedAt: Date(),
            message: nil
        )
    }

    static func denied(requestId: String, message: String) -> LanMergeResponse {
        LanMergeResponse(
            status: .denied,
            requestId: requestId,
            responderDeviceId: nil,
            responderDisplayName: nil,
            exportVersion: nil,
            exportPayloadBase64: nil,
            exportedAt: nil,
            message: message
        )
    }

    static func unsupported(requestId: String, message: String) -> LanMergeResponse {
        LanMergeResponse(
            status: .unsupported,
            requestId: requestId,
            responderDeviceId: nil,
            responderDisplayName: nil,
            exportVersion: nil,
            exportPayloadBase64: nil,
            exportedAt: nil,
            message: message
        )
    }

    static func error(requestId: String, message: String) -> LanMergeResponse {
        LanMergeResponse(
            status: .error,
            requestId: requestId,
            responderDeviceId: nil,
            responderDisplayName: nil,
            exportVersion: nil,
            exportPayloadBase64: nil,
            exportedAt: nil,
            message: message
        )
    }
}
