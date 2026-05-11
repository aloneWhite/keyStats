using System;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using KeyStats.Helpers;
using KeyStats.Models;
using KeyStats.Services;

namespace KeyStats.Views;

public partial class LanMergeWindow : Window
{
    private readonly LanMergeService _service = LanMergeService.Instance;

    public LanMergeWindow()
    {
        InitializeComponent();
        Loaded += OnLoaded;
        Closed += OnClosed;
        ThemeManager.Instance.ThemeChanged += OnThemeChanged;
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        WindowBackdropHelper.Apply(this, NativeInterop.DwmSystemBackdropType.TransientWindow);
        App.CurrentApp?.TrackPageView("lan_merge");
        _service.DevicesChanged += Service_DevicesChanged;
        _service.IncomingRequest += Service_IncomingRequest;
        _service.Start();
        RefreshDevices();
        _service.Refresh();
    }

    private void OnClosed(object? sender, EventArgs e)
    {
        _service.DevicesChanged -= Service_DevicesChanged;
        _service.IncomingRequest -= Service_IncomingRequest;
        _service.Stop();
        ThemeManager.Instance.ThemeChanged -= OnThemeChanged;
    }

    private void OnThemeChanged()
    {
        Dispatcher.BeginInvoke(new Action(() =>
            WindowBackdropHelper.Apply(this, NativeInterop.DwmSystemBackdropType.TransientWindow)));
    }

    private Task<bool> Service_IncomingRequest(LanMergeRequest request)
    {
        App.CurrentApp?.TrackClick("lan_merge_request_received");
        var message = string.Format(
            KeyStats.Properties.Strings.LanMerge_IncomingMessageFormat,
            request.RequesterDisplayName,
            request.RequesterPlatform);
        var result = MessageBox.Show(
            this,
            message,
            KeyStats.Properties.Strings.LanMerge_IncomingTitle,
            MessageBoxButton.YesNo,
            MessageBoxImage.Question);
        var accepted = result == MessageBoxResult.Yes;
        App.CurrentApp?.TrackClick(accepted ? "lan_merge_accept" : "lan_merge_deny");
        return Task.FromResult(accepted);
    }

    private void Service_DevicesChanged(object? sender, EventArgs e)
    {
        Dispatcher.BeginInvoke(new Action(RefreshDevices));
    }

    private void RefreshDevices()
    {
        var previousId = (DevicesListBox.SelectedItem as LanMergeDevice)?.DeviceId;
        var devices = _service.Devices.ToList();
        DevicesListBox.ItemsSource = devices;
        if (!string.IsNullOrEmpty(previousId))
        {
            DevicesListBox.SelectedItem = devices.FirstOrDefault(d => d.DeviceId == previousId);
        }

        StatusTextBlock.Text = string.Format(
            KeyStats.Properties.Strings.LanMerge_StatusFormat,
            _service.LocalDisplayName,
            devices.Count);
        MessageTextBlock.Text = devices.Count == 0
            ? KeyStats.Properties.Strings.LanMerge_Empty
            : "";
        UpdateRequestButton();
    }

    private void DevicesListBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        UpdateRequestButton();
    }

    private void UpdateRequestButton()
    {
        RequestButton.IsEnabled = DevicesListBox.SelectedItem is LanMergeDevice device && device.IsCompatible;
    }

    private void Refresh_Click(object sender, RoutedEventArgs e)
    {
        App.CurrentApp?.TrackClick("lan_merge_refresh_devices");
        _service.Refresh();
        RefreshDevices();
    }

    private async void Request_Click(object sender, RoutedEventArgs e)
    {
        if (DevicesListBox.SelectedItem is not LanMergeDevice device || !device.IsCompatible)
        {
            return;
        }

        App.CurrentApp?.TrackClick("lan_merge_request");
        RequestButton.IsEnabled = false;
        MessageTextBlock.Text = KeyStats.Properties.Strings.LanMerge_Requesting;

        try
        {
            await _service.RequestMergeAsync(device);
            MessageTextBlock.Text = KeyStats.Properties.Strings.LanMerge_Success;
        }
        catch (Exception ex)
        {
            App.CurrentApp?.TrackEvent("lan_merge_failed");
            MessageTextBlock.Text = string.Format(KeyStats.Properties.Strings.LanMerge_FailedFormat, ex.Message);
        }
        finally
        {
            UpdateRequestButton();
        }
    }

    private void Close_Click(object sender, RoutedEventArgs e)
    {
        App.CurrentApp?.TrackClick("lan_merge_cancel");
        Close();
    }
}
