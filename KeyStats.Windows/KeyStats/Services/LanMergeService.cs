using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using KeyStats.Models;

namespace KeyStats.Services;

public sealed class LanMergeService : IDisposable
{
    public static LanMergeService Instance { get; } = new();

    private readonly object _lock = new();
    private readonly Dictionary<string, LanMergeDevice> _devices = new();
    private readonly JsonSerializerOptions _jsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true
    };

    private UdpClient? _udpClient;
    private TcpListener? _tcpListener;
    private CancellationTokenSource? _cts;
    private Task? _udpReceiveTask;
    private Task? _httpTask;
    private Timer? _announcementTimer;
    private Timer? _cleanupTimer;
    private int _httpPort;
    private bool _running;

    private LanMergeService() { }

    public event EventHandler? DevicesChanged;
    public event Func<LanMergeRequest, Task<bool>>? IncomingRequest;

    public string LocalDeviceId
    {
        get
        {
            var settings = StatsManager.Instance.Settings;
            if (Guid.TryParse(settings.LanMergeDeviceId, out _))
            {
                return settings.LanMergeDeviceId!;
            }

            settings.LanMergeDeviceId = Guid.NewGuid().ToString();
            StatsManager.Instance.SaveSettings();
            return settings.LanMergeDeviceId;
        }
    }

    public string LocalDisplayName
    {
        get
        {
            var name = Environment.MachineName;
            return string.IsNullOrWhiteSpace(name)
                ? "Windows PC"
                : (name.Length > 80 ? name.Substring(0, 80) : name);
        }
    }

    public IReadOnlyList<LanMergeDevice> Devices
    {
        get
        {
            lock (_lock)
            {
                return _devices.Values
                    .OrderBy(d => d.DisplayName, StringComparer.CurrentCultureIgnoreCase)
                    .ToList();
            }
        }
    }

    public void Start()
    {
        lock (_lock)
        {
            if (_running) return;
            _running = true;
            _cts = new CancellationTokenSource();
        }

        StartHttpServer();
        StartUdpDiscovery();
        _announcementTimer = new Timer(_ => SendAnnouncement(), null, TimeSpan.Zero, TimeSpan.FromSeconds(5));
        _cleanupTimer = new Timer(_ => EvictStaleDevices(), null, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(2));
    }

    public void Stop()
    {
        lock (_lock)
        {
            if (!_running) return;
            _running = false;
            _devices.Clear();
        }

        _cts?.Cancel();
        _announcementTimer?.Dispose();
        _cleanupTimer?.Dispose();
        _announcementTimer = null;
        _cleanupTimer = null;
        _udpClient?.Close();
        _udpClient?.Dispose();
        _udpClient = null;
        _tcpListener?.Stop();
        _tcpListener = null;
        _httpPort = 0;
        DevicesChanged?.Invoke(this, EventArgs.Empty);
    }

    public void Refresh() => SendAnnouncement();

    public async Task RequestMergeAsync(LanMergeDevice device)
    {
        var request = new LanMergeRequest
        {
            RequestId = Guid.NewGuid().ToString(),
            ProtocolVersion = LanMergeConstants.ProtocolVersion,
            RequesterDeviceId = LocalDeviceId,
            RequesterDisplayName = LocalDisplayName,
            RequesterPlatform = "Windows",
            RequesterAppVersion = typeof(App).Assembly.GetName().Version?.ToString() ?? "0.0.0",
            RequestedImportMode = "merge",
            RequestedAt = DateTime.UtcNow
        };

        using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(LanMergeConstants.RequestTimeoutSeconds + 5) };
        var json = JsonSerializer.Serialize(request, _jsonOptions);
        using var content = new StringContent(json, Encoding.UTF8, "application/json");
        using var response = await client.PostAsync($"http://{device.Host}:{device.Port}/v1/merge-requests", content);
        var bytes = await response.Content.ReadAsByteArrayAsync();
        if (bytes.Length > LanMergeConstants.MaxPayloadBytes)
        {
            throw new InvalidDataException(KeyStats.Properties.Strings.LanMerge_ErrorPayloadTooLarge);
        }

        var mergeResponse = JsonSerializer.Deserialize<LanMergeResponse>(bytes, _jsonOptions)
            ?? throw new InvalidDataException(KeyStats.Properties.Strings.LanMerge_ErrorInvalidResponse);

        switch (mergeResponse.Status)
        {
            case "accepted":
                if (string.IsNullOrWhiteSpace(mergeResponse.ExportPayloadBase64))
                {
                    throw new InvalidDataException(KeyStats.Properties.Strings.LanMerge_ErrorInvalidPayload);
                }
                var payload = Convert.FromBase64String(mergeResponse.ExportPayloadBase64);
                if (payload.Length > LanMergeConstants.MaxPayloadBytes)
                {
                    throw new InvalidDataException(KeyStats.Properties.Strings.LanMerge_ErrorPayloadTooLarge);
                }
                StatsManager.Instance.ImportStatsData(payload, StatsManager.ImportMode.Merge);
                App.CurrentApp?.TrackEvent("lan_merge_completed");
                return;
            case "denied":
                throw new InvalidOperationException(mergeResponse.Message ?? KeyStats.Properties.Strings.LanMerge_ErrorDenied);
            case "unsupported":
                throw new InvalidOperationException(mergeResponse.Message ?? KeyStats.Properties.Strings.LanMerge_ErrorUnsupported);
            default:
                throw new InvalidDataException(mergeResponse.Message ?? KeyStats.Properties.Strings.LanMerge_ErrorInvalidResponse);
        }
    }

    private void StartHttpServer()
    {
        _tcpListener = new TcpListener(IPAddress.Any, 0);
        _tcpListener.Start();
        _httpPort = ((IPEndPoint)_tcpListener.LocalEndpoint).Port;
        _httpTask = Task.Run(() => RunHttpLoopAsync(_cts!.Token));
    }

    private async Task RunHttpLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested && _tcpListener != null)
        {
            try
            {
                var client = await _tcpListener.AcceptTcpClientAsync();
                _ = Task.Run(() => HandleTcpClientAsync(client), token);
            }
            catch when (token.IsCancellationRequested)
            {
                return;
            }
            catch
            {
                return;
            }
        }
    }

    private async Task HandleTcpClientAsync(TcpClient client)
    {
        using (client)
        {
            var stream = client.GetStream();
            using var ms = new MemoryStream();
            var buffer = new byte[8192];
            var headerComplete = false;
            var total = 0;
            while (total <= LanMergeConstants.MaxPayloadBytes)
            {
                var read = await stream.ReadAsync(buffer, 0, buffer.Length);
                if (read <= 0) break;
                ms.Write(buffer, 0, read);
                total += read;
                var rawSoFar = Encoding.UTF8.GetString(ms.ToArray());
                if (rawSoFar.Contains("\r\n\r\n"))
                {
                    headerComplete = true;
                    if (TryReadContentLength(rawSoFar, out var contentLength))
                    {
                        var bodyStart = rawSoFar.IndexOf("\r\n\r\n", StringComparison.Ordinal) + 4;
                        var bodyBytes = total - Encoding.UTF8.GetByteCount(rawSoFar.Substring(0, bodyStart));
                        if (bodyBytes >= contentLength) break;
                    }
                    else
                    {
                        break;
                    }
                }
            }

            if (!headerComplete || total > LanMergeConstants.MaxPayloadBytes)
            {
                await WriteResponseAsync(stream, LanMergeResponse.Error("", KeyStats.Properties.Strings.LanMerge_ErrorPayloadTooLarge), 413);
                return;
            }

            var raw = Encoding.UTF8.GetString(ms.ToArray());
            if (!raw.StartsWith("POST /v1/merge-requests ", StringComparison.Ordinal))
            {
                await WriteResponseAsync(stream, LanMergeResponse.Error("", "Invalid endpoint"), 404);
                return;
            }

            var bodyIndex = raw.IndexOf("\r\n\r\n", StringComparison.Ordinal) + 4;
            var body = raw.Substring(bodyIndex);
            var request = JsonSerializer.Deserialize<LanMergeRequest>(body, _jsonOptions);
            if (!IsValidRequest(request))
            {
                await WriteResponseAsync(stream, LanMergeResponse.Unsupported(request?.RequestId ?? "", "Unsupported LAN merge request"), 200);
                return;
            }

            var accepted = false;
            if (IncomingRequest != null)
            {
                accepted = await Application.Current.Dispatcher.InvokeAsync(() => IncomingRequest.Invoke(request!)).Task.Unwrap();
            }

            if (!accepted)
            {
                await WriteResponseAsync(stream, LanMergeResponse.Denied(request!.RequestId, "Request denied"), 200);
                return;
            }

            try
            {
                var payload = StatsManager.Instance.ExportStatsData();
                await WriteResponseAsync(stream, LanMergeResponse.Accepted(request!.RequestId, LocalDeviceId, LocalDisplayName, payload), 200);
            }
            catch (Exception ex)
            {
                await WriteResponseAsync(stream, LanMergeResponse.Error(request!.RequestId, ex.Message), 500);
            }
        }
    }

    private static bool IsValidRequest(LanMergeRequest? request)
    {
        return request != null &&
            request.ProtocolVersion == LanMergeConstants.ProtocolVersion &&
            request.RequestedImportMode == "merge" &&
            Guid.TryParse(request.RequestId, out _) &&
            Guid.TryParse(request.RequesterDeviceId, out _);
    }

    private static bool TryReadContentLength(string rawHeaders, out int length)
    {
        length = 0;
        foreach (var line in rawHeaders.Split(new[] { "\r\n" }, StringSplitOptions.None))
        {
            if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase))
            {
                return int.TryParse(line.Substring("Content-Length:".Length).Trim(), out length);
            }
        }
        return false;
    }

    private async Task WriteResponseAsync(NetworkStream stream, LanMergeResponse response, int statusCode)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(response, _jsonOptions);
        var statusText = statusCode == 200 ? "OK" : "Error";
        var header = Encoding.UTF8.GetBytes(
            $"HTTP/1.1 {statusCode} {statusText}\r\nContent-Type: application/json\r\nContent-Length: {bytes.Length}\r\nConnection: close\r\n\r\n");
        await stream.WriteAsync(header, 0, header.Length);
        await stream.WriteAsync(bytes, 0, bytes.Length);
    }

    private void StartUdpDiscovery()
    {
        _udpClient = new UdpClient();
        _udpClient.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
        _udpClient.Client.Bind(new IPEndPoint(IPAddress.Any, LanMergeConstants.UdpPort));
        _udpClient.JoinMulticastGroup(IPAddress.Parse(LanMergeConstants.MulticastHost));
        _udpReceiveTask = Task.Run(() => RunUdpReceiveLoopAsync(_cts!.Token));
    }

    private async Task RunUdpReceiveLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested && _udpClient != null)
        {
            try
            {
                var result = await _udpClient.ReceiveAsync();
                HandleAnnouncement(result.Buffer, result.RemoteEndPoint.Address.ToString());
            }
            catch when (token.IsCancellationRequested)
            {
                return;
            }
            catch
            {
                return;
            }
        }
    }

    private void SendAnnouncement()
    {
        if (_httpPort <= 0) return;
        try
        {
            var announcement = new LanMergeAnnouncement
            {
                DeviceId = LocalDeviceId,
                DisplayName = LocalDisplayName,
                Platform = "Windows",
                AppVersion = typeof(App).Assembly.GetName().Version?.ToString() ?? "0.0.0",
                HttpPort = _httpPort,
                SentAt = DateTime.UtcNow
            };
            var bytes = JsonSerializer.SerializeToUtf8Bytes(announcement, _jsonOptions);
            using var sender = new UdpClient();
            sender.Send(bytes, bytes.Length, new IPEndPoint(IPAddress.Parse(LanMergeConstants.MulticastHost), LanMergeConstants.UdpPort));
        }
        catch
        {
            // Discovery is best-effort; UI exposes failure through lack of devices.
        }
    }

    private void HandleAnnouncement(byte[] data, string host)
    {
        LanMergeAnnouncement? announcement;
        try
        {
            announcement = JsonSerializer.Deserialize<LanMergeAnnouncement>(data, _jsonOptions);
        }
        catch
        {
            return;
        }

        if (announcement == null ||
            announcement.Type != "keystats.announce" ||
            announcement.Protocol != LanMergeConstants.ProtocolName ||
            announcement.DeviceId == LocalDeviceId)
        {
            return;
        }

        lock (_lock)
        {
            _devices[announcement.DeviceId] = LanMergeDevice.FromAnnouncement(announcement, host);
        }
        DevicesChanged?.Invoke(this, EventArgs.Empty);
    }

    private void EvictStaleDevices()
    {
        var cutoff = DateTime.UtcNow.AddSeconds(-LanMergeConstants.DeviceTtlSeconds);
        var changed = false;
        lock (_lock)
        {
            foreach (var id in _devices.Where(kvp => kvp.Value.LastSeenAt < cutoff).Select(kvp => kvp.Key).ToList())
            {
                _devices.Remove(id);
                changed = true;
            }
        }
        if (changed)
        {
            DevicesChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    public void Dispose() => Stop();
}
