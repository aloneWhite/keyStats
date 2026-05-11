import Cocoa

final class LanMergeViewController: NSViewController {
    private let service = LanMergeService.shared
    private var devices: [LanMergeDevice] = []

    private let statusLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let devicePopup = NSPopUpButton()
    private let refreshButton = NSButton(title: NSLocalizedString("lanMerge.refresh", comment: ""), target: nil, action: nil)
    private let requestButton = NSButton(title: NSLocalizedString("lanMerge.request", comment: ""), target: nil, action: nil)

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 380))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        service.onDevicesChanged = { [weak self] devices in
            self?.devices = devices
            self?.reloadDevices()
        }
        service.onIncomingRequest = { [weak self] request, decision in
            self?.showIncomingRequest(request, decision: decision)
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        AppDelegate.trackPageView("lan_merge")
        service.start()
        service.refresh()
        reloadDevices()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        service.stop()
    }

    private func setupUI() {
        let title = NSTextField(labelWithString: NSLocalizedString("lanMerge.title", comment: ""))
        title.font = NSFont.systemFont(ofSize: 20, weight: .semibold)

        let subtitle = NSTextField(wrappingLabelWithString: NSLocalizedString("lanMerge.subtitle", comment: ""))
        subtitle.textColor = .secondaryLabelColor
        subtitle.font = NSFont.systemFont(ofSize: 12)

        statusLabel.textColor = .secondaryLabelColor
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = 3

        refreshButton.target = self
        refreshButton.action = #selector(refreshDevices)
        refreshButton.bezelStyle = .rounded

        requestButton.target = self
        requestButton.action = #selector(requestMerge)
        requestButton.bezelStyle = .rounded

        let topStack = NSStackView(views: [title, subtitle])
        topStack.orientation = .vertical
        topStack.alignment = .leading
        topStack.spacing = 4

        let deviceRow = NSStackView(views: [devicePopup, refreshButton])
        deviceRow.orientation = .horizontal
        deviceRow.alignment = .centerY
        deviceRow.spacing = 8
        devicePopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let actions = NSStackView(views: [requestButton])
        actions.orientation = .horizontal
        actions.alignment = .trailing

        let stack = NSStackView(views: [topStack, statusLabel, deviceRow, messageLabel, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            devicePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            requestButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
    }

    private func reloadDevices() {
        devicePopup.removeAllItems()
        if devices.isEmpty {
            devicePopup.addItem(withTitle: NSLocalizedString("lanMerge.empty", comment: ""))
        } else {
            for device in devices {
                var title = "\(device.displayName) (\(device.platform))"
                if let reason = device.compatibilityMessage, !reason.isEmpty {
                    title += " - \(reason)"
                }
                devicePopup.addItem(withTitle: title)
            }
        }
        statusLabel.stringValue = String(
            format: NSLocalizedString("lanMerge.statusFormat", comment: ""),
            service.localDisplayName,
            devices.count
        )
        messageLabel.stringValue = devices.isEmpty ? NSLocalizedString("lanMerge.empty", comment: "") : ""
        updateRequestButton()
    }

    private func updateRequestButton() {
        guard !devices.isEmpty, devicePopup.indexOfSelectedItem >= 0 else {
            requestButton.isEnabled = false
            return
        }
        requestButton.isEnabled = devices[devicePopup.indexOfSelectedItem].isCompatible
    }

    @objc private func refreshDevices() {
        AppDelegate.trackClick("lan_merge_refresh_devices")
        service.refresh()
        reloadDevices()
    }

    @objc private func requestMerge() {
        guard !devices.isEmpty, devicePopup.indexOfSelectedItem >= 0 else { return }
        let device = devices[devicePopup.indexOfSelectedItem]
        guard device.isCompatible else { return }

        AppDelegate.trackClick("lan_merge_request")
        requestButton.isEnabled = false
        messageLabel.stringValue = NSLocalizedString("lanMerge.requesting", comment: "")

        service.requestMerge(from: device) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success:
                self.messageLabel.stringValue = NSLocalizedString("lanMerge.success", comment: "")
            case .failure(let error):
                AppDelegate.trackEvent("lan_merge_failed")
                self.messageLabel.stringValue = String(
                    format: NSLocalizedString("lanMerge.failedFormat", comment: ""),
                    error.localizedDescription
                )
            }
            self.updateRequestButton()
        }
    }

    private func showIncomingRequest(_ request: LanMergeRequest, decision: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("lanMerge.incoming.title", comment: "")
        alert.informativeText = String(
            format: NSLocalizedString("lanMerge.incoming.messageFormat", comment: ""),
            request.requesterDisplayName,
            request.requesterPlatform
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: NSLocalizedString("lanMerge.incoming.allow", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("lanMerge.incoming.deny", comment: ""))
        let accepted = alert.runModal() == .alertFirstButtonReturn
        AppDelegate.trackClick(accepted ? "lan_merge_accept" : "lan_merge_deny")
        decision(accepted)
    }
}
