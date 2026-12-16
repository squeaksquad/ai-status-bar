import AppKit
import AIStatusBarCore
import Foundation

@MainActor
final class FloatingBarPanel: NSPanel {
    private enum DefaultsKey {
        static let originX = "aiStatusBar.floatingBarOriginX"
        static let originY = "aiStatusBar.floatingBarOriginY"
        static let hasSavedOrigin = "aiStatusBar.floatingBarHasSavedOrigin"
    }

    private let containerView = NSView()
    private let textLabel = NSTextField(labelWithString: "")
    private let refreshButton = NSButton()
    private let closeButton = NSButton()
    private var moveObserver: NSObjectProtocol?

    var onRefresh: (() -> Void)?
    var onClose: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true

        setupViews()
        restoreOrCenterPosition()

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.persistOrigin()
            }
        }
    }

    deinit {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
    }

    private func setupViews() {
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor(srgbRed: 0.078, green: 0.082, blue: 0.094, alpha: 0.94).cgColor
        containerView.layer?.cornerRadius = 9
        containerView.layer?.borderWidth = 1
        containerView.layer?.borderColor = NSColor(srgbRed: 0.176, green: 0.192, blue: 0.227, alpha: 1).cgColor
        containerView.translatesAutoresizingMaskIntoConstraints = false

        textLabel.isEditable = false
        textLabel.isSelectable = false
        textLabel.drawsBackground = false
        textLabel.isBezeled = false
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.maximumNumberOfLines = 1
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.translatesAutoresizingMaskIntoConstraints = false

        configureButton(refreshButton, title: "↻", tooltip: "Refresh quotas and worker status", action: #selector(refreshButtonClicked))
        configureButton(closeButton, title: "×", tooltip: "Hide floating bar", action: #selector(closeButtonClicked))

        let stack = NSStackView(views: [textLabel, refreshButton, closeButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        containerView.addSubview(stack)
        contentView = containerView

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -5),
            refreshButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
        ])
    }

    private func configureButton(_ button: NSButton, title: String, tooltip: String, action: Selector) {
        button.title = title
        button.toolTip = tooltip
        button.isBordered = false
        button.bezelStyle = .inline
        button.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        button.contentTintColor = NSColor(srgbRed: 0.612, green: 0.639, blue: 0.686, alpha: 1)
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc private func refreshButtonClicked() {
        onRefresh?()
    }

    @objc private func closeButtonClicked() {
        onClose?()
    }

    func update(snapshot: AppSnapshot, localityLabels: [String: String]?, isRefreshing: Bool) {
        let segments = Formatting.formatFloatingBarSegments(snapshot, localityLabels: localityLabels)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let separatorColor = NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1)
        let attributed = ProviderIcons.attributedBar(
            segments,
            separator: "  |  ",
            font: font,
            separatorColor: separatorColor,
            monoColor: color(for: .normal),
            // Provider readouts color each number on its own; other segments keep their overall tone.
            color: { [unowned self] in color(for: $0.provider == nil ? $0.tone : .normal) },
            spanColor: { [unowned self] in color(for: $0) }
        )

        textLabel.attributedStringValue = attributed
        refreshButton.contentTintColor = isRefreshing
            ? NSColor(srgbRed: 0.984, green: 0.749, blue: 0.141, alpha: 1)
            : NSColor(srgbRed: 0.612, green: 0.639, blue: 0.686, alpha: 1)

        resizeToFitContent()
    }

    private func color(for tone: StatusTone) -> NSColor {
        switch tone {
        case .success:
            return NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1) // #34D399
        case .warning:
            return NSColor(srgbRed: 0.984, green: 0.749, blue: 0.141, alpha: 1) // #FBBF24
        case .danger:
            return NSColor(srgbRed: 0.973, green: 0.443, blue: 0.443, alpha: 1) // #F87171
        case .caution, .pending:
            return NSColor(srgbRed: 0.992, green: 0.878, blue: 0.278, alpha: 1) // #FDE047
        case .info:
            return NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 1) // #60A5FA
        case .muted:
            return NSColor(srgbRed: 0.612, green: 0.639, blue: 0.686, alpha: 1) // #9CA3AF
        case .normal:
            return NSColor(srgbRed: 0.898, green: 0.906, blue: 0.922, alpha: 1) // #E5E7EB
        }
    }

    private func resizeToFitContent() {
        containerView.layoutSubtreeIfNeeded()
        var fitting = containerView.fittingSize
        fitting.height = max(28, fitting.height)
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        fitting.width = min(fitting.width, max(320, screenFrame.width - 32))

        var newFrame = frame
        let oldWidth = newFrame.width
        newFrame.size = fitting
        if oldWidth > 0 {
            newFrame.origin.x += (oldWidth - fitting.width) / 2
        }
        newFrame.origin.x = min(max(newFrame.origin.x, screenFrame.minX + 8), screenFrame.maxX - fitting.width - 8)
        newFrame.origin.y = min(max(newFrame.origin.y, screenFrame.minY + 8), screenFrame.maxY - fitting.height - 8)
        setFrame(newFrame, display: true)
    }

    private func restoreOrCenterPosition() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        if UserDefaults.standard.bool(forKey: DefaultsKey.hasSavedOrigin) {
            let x = UserDefaults.standard.double(forKey: DefaultsKey.originX)
            let y = UserDefaults.standard.double(forKey: DefaultsKey.originY)
            setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            let x = visible.midX - frame.width / 2
            let y = visible.minY + 18
            setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func persistOrigin() {
        UserDefaults.standard.set(true, forKey: DefaultsKey.hasSavedOrigin)
        UserDefaults.standard.set(frame.origin.x, forKey: DefaultsKey.originX)
        UserDefaults.standard.set(frame.origin.y, forKey: DefaultsKey.originY)
    }
}
