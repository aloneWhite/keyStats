using System;
using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace KeyStats.Models;

public static class LanMergeConstants
{
    public const string ProtocolName = "keystats-lan-merge";
    public const int ProtocolVersion = 1;
    public const int ExportVersion = 1;
    public const string MulticastHost = "239.255.42.88";
    public const int UdpPort = 44888;
    public const int DeviceTtlSeconds = 15;
    public const int RequestTimeoutSeconds = 60;
    public const int MaxPayloadBytes = 10_485_760;
}

public sealed class LanMergeAnnouncement
{
    [JsonPropertyName("type")]
    public string Type { get; set; } = "keystats.announce";

    [JsonPropertyName("protocol")]
    public string Protocol { get; set; } = LanMergeConstants.ProtocolName;

    [JsonPropertyName("protocolVersion")]
    public int ProtocolVersion { get; set; } = LanMergeConstants.ProtocolVersion;

    [JsonPropertyName("deviceId")]
    public string DeviceId { get; set; } = "";

    [JsonPropertyName("displayName")]
    public string DisplayName { get; set; } = "";

    [JsonPropertyName("platform")]
    public string Platform { get; set; } = "Windows";

    [JsonPropertyName("appVersion")]
    public string AppVersion { get; set; } = "";

    [JsonPropertyName("exportVersion")]
    public int ExportVersion { get; set; } = LanMergeConstants.ExportVersion;

    [JsonPropertyName("httpPort")]
    public int HttpPort { get; set; }

    [JsonPropertyName("capabilities")]
    public List<string> Capabilities { get; set; } = new() { "merge-export" };

    [JsonPropertyName("sentAt")]
    public DateTime SentAt { get; set; } = DateTime.UtcNow;
}

public sealed class LanMergeDevice
{
    public string DeviceId { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Platform { get; set; } = "";
    public string AppVersion { get; set; } = "";
    public int ProtocolVersion { get; set; }
    public int ExportVersion { get; set; }
    public string Host { get; set; } = "";
    public int Port { get; set; }
    public DateTime LastSeenAt { get; set; } = DateTime.UtcNow;

    public bool IsCompatible =>
        ProtocolVersion == LanMergeConstants.ProtocolVersion &&
        ExportVersion == LanMergeConstants.ExportVersion;

    public string CompatibilityMessage
    {
        get
        {
            if (ProtocolVersion != LanMergeConstants.ProtocolVersion)
            {
                return KeyStats.Properties.Strings.LanMerge_CompatibilityProtocol;
            }
            if (ExportVersion != LanMergeConstants.ExportVersion)
            {
                return KeyStats.Properties.Strings.LanMerge_CompatibilityExport;
            }
            return "";
        }
    }

    public string DisplayLabel => $"{DisplayName} ({Platform})";

    public static LanMergeDevice FromAnnouncement(LanMergeAnnouncement announcement, string host)
    {
        return new LanMergeDevice
        {
            DeviceId = announcement.DeviceId,
            DisplayName = announcement.DisplayName,
            Platform = announcement.Platform,
            AppVersion = announcement.AppVersion,
            ProtocolVersion = announcement.ProtocolVersion,
            ExportVersion = announcement.ExportVersion,
            Host = host,
            Port = announcement.HttpPort,
            LastSeenAt = DateTime.UtcNow
        };
    }
}

public sealed class LanMergeRequest
{
    [JsonPropertyName("requestId")]
    public string RequestId { get; set; } = "";

    [JsonPropertyName("protocolVersion")]
    public int ProtocolVersion { get; set; } = LanMergeConstants.ProtocolVersion;

    [JsonPropertyName("requesterDeviceId")]
    public string RequesterDeviceId { get; set; } = "";

    [JsonPropertyName("requesterDisplayName")]
    public string RequesterDisplayName { get; set; } = "";

    [JsonPropertyName("requesterPlatform")]
    public string RequesterPlatform { get; set; } = "Windows";

    [JsonPropertyName("requesterAppVersion")]
    public string RequesterAppVersion { get; set; } = "";

    [JsonPropertyName("requestedImportMode")]
    public string RequestedImportMode { get; set; } = "merge";

    [JsonPropertyName("requestedAt")]
    public DateTime RequestedAt { get; set; } = DateTime.UtcNow;
}

public sealed class LanMergeResponse
{
    [JsonPropertyName("status")]
    public string Status { get; set; } = "error";

    [JsonPropertyName("requestId")]
    public string RequestId { get; set; } = "";

    [JsonPropertyName("responderDeviceId")]
    public string? ResponderDeviceId { get; set; }

    [JsonPropertyName("responderDisplayName")]
    public string? ResponderDisplayName { get; set; }

    [JsonPropertyName("exportVersion")]
    public int? ExportVersion { get; set; }

    [JsonPropertyName("exportPayloadBase64")]
    public string? ExportPayloadBase64 { get; set; }

    [JsonPropertyName("exportedAt")]
    public DateTime? ExportedAt { get; set; }

    [JsonPropertyName("message")]
    public string? Message { get; set; }

    public static LanMergeResponse Accepted(string requestId, string responderDeviceId, string responderDisplayName, byte[] payload)
    {
        return new LanMergeResponse
        {
            Status = "accepted",
            RequestId = requestId,
            ResponderDeviceId = responderDeviceId,
            ResponderDisplayName = responderDisplayName,
            ExportVersion = LanMergeConstants.ExportVersion,
            ExportPayloadBase64 = Convert.ToBase64String(payload),
            ExportedAt = DateTime.UtcNow
        };
    }

    public static LanMergeResponse Denied(string requestId, string message) =>
        new() { Status = "denied", RequestId = requestId, Message = message };

    public static LanMergeResponse Unsupported(string requestId, string message) =>
        new() { Status = "unsupported", RequestId = requestId, Message = message };

    public static LanMergeResponse Error(string requestId, string message) =>
        new() { Status = "error", RequestId = requestId, Message = message };
}
