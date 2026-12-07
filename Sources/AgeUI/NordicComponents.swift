import AppKit

enum NordicTheme {
    // Sidebar Palette (Midnight Navy)
    static let sidebarBg = NSColor(srgbRed: 0.075, green: 0.110, blue: 0.180, alpha: 1.0)       // #131C2E
    static let sidebarCardBg = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.05)
    static let sidebarCardBorder = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.09)
    static let sidebarHoverBg = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.06)
    static let sidebarTextPrimary = NSColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0) // #F8FAFC
    static let sidebarTextMuted = NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)   // #94A3B8
    static let sidebarTextSubtle = NSColor(srgbRed: 0.392, green: 0.455, blue: 0.545, alpha: 1.0)  // #64748B

    // Workspace Palette (Cool Frost)
    static let workspaceBg = NSColor(srgbRed: 0.957, green: 0.969, blue: 0.984, alpha: 1.0)     // #F4F7FB
    static let cardBg = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)                // #FFFFFF
    static let cardBorder = NSColor(srgbRed: 0.863, green: 0.890, blue: 0.933, alpha: 1.0)      // #DCE3EE
    static let divider = NSColor(srgbRed: 0.914, green: 0.933, blue: 0.961, alpha: 1.0)         // #E9EEF5

    // Input & Surface Wells
    static let wellBg = NSColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0)          // #F8FAFC
    static let wellBorder = NSColor(srgbRed: 0.796, green: 0.835, blue: 0.882, alpha: 1.0)      // #CBD5E1
    static let pillTrackBg = NSColor(srgbRed: 0.886, green: 0.910, blue: 0.941, alpha: 1.0)     // #E2E8F0

    // Typography
    static let inkPrimary = NSColor(srgbRed: 0.059, green: 0.090, blue: 0.165, alpha: 1.0)      // #0F172A
    static let inkSecondary = NSColor(srgbRed: 0.200, green: 0.255, blue: 0.333, alpha: 1.0)    // #334155
    static let inkMuted = NSColor(srgbRed: 0.392, green: 0.455, blue: 0.545, alpha: 1.0)        // #64748B

    // Brand & Status Accents
    static let cobalt = NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)          // #2563EB
    static let cobaltHover = NSColor(srgbRed: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)     // #1D4ED8
    static let cobaltPressed = NSColor(srgbRed: 0.118, green: 0.251, blue: 0.686, alpha: 1.0)   // #1E40AF
    static let cobaltSoftBg = NSColor(srgbRed: 0.937, green: 0.965, blue: 1.0, alpha: 1.0)      // #EFF6FF
    static let cobaltSoftBorder = NSColor(srgbRed: 0.749, green: 0.859, blue: 0.996, alpha: 1.0)// #BFDBFE
    static let activePreviewBorder = NSColor(srgbRed: 0.576, green: 0.773, blue: 0.992, alpha: 1.0) // #93C5FD

    static let emerald = NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)         // #34D399
    static let successBg = NSColor(srgbRed: 0.925, green: 0.992, blue: 0.961, alpha: 1.0)       // #ECFDF5
    static let successBorder = NSColor(srgbRed: 0.431, green: 0.906, blue: 0.718, alpha: 1.0)   // #6EE7B7
    static let successText = NSColor(srgbRed: 0.024, green: 0.373, blue: 0.275, alpha: 1.0)     // #065F46

    static let amberBg = NSColor(srgbRed: 0.996, green: 0.953, blue: 0.780, alpha: 1.0)         // #FEF3C7
    static let amberText = NSColor(srgbRed: 0.706, green: 0.325, blue: 0.035, alpha: 1.0)       // #B45309

    static let dangerBg = NSColor(srgbRed: 0.996, green: 0.949, blue: 0.949, alpha: 1.0)        // #FEF2F2
    static let dangerHover = NSColor(srgbRed: 0.996, green: 0.886, blue: 0.886, alpha: 1.0)     // #FEE2E2
    static let dangerBorder = NSColor(srgbRed: 0.996, green: 0.792, blue: 0.792, alpha: 1.0)    // #FECACA
    static let dangerText = NSColor(srgbRed: 0.863, green: 0.149, blue: 0.149, alpha: 1.0)      // #DC2626
}

// MARK: - Solid / Rounded Surface View

final class NordicSurfaceView: NSView {
    var fillColor: NSColor { didSet { needsDisplay = true; syncLayer() } }
    var borderColor: NSColor? { didSet { needsDisplay = true; syncLayer() } }
    var cornerRadius: CGFloat { didSet { syncLayer() } }
    var borderWidth: CGFloat { didSet { syncLayer() } }

    init(
        fillColor: NSColor,
        borderColor: NSColor? = nil,
        cornerRadius: CGFloat = 0,
        borderWidth: CGFloat = 1
    ) {
        self.fillColor = fillColor
        self.borderColor = borderColor
        self.cornerRadius = cornerRadius
        self.borderWidth = borderWidth
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        syncLayer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        syncLayer()
    }

    private func syncLayer() {
        guard let layer else { return }
        layer.backgroundColor = fillColor.cgColor
        layer.cornerRadius = cornerRadius
        if let borderColor {
            layer.borderColor = borderColor.cgColor
            layer.borderWidth = borderWidth
        } else {
            layer.borderWidth = 0
        }
    }
}

// MARK: - Workspace Card Container

final class NordicCard: NSView {
    let contentStack = NSStackView()

    init(
        borderColor: NSColor = NordicTheme.cardBorder,
        padding: NSEdgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18),
        spacing: CGFloat = 12
    ) {
        self.cardBorderColor = borderColor
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = spacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: padding.top),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding.bottom),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding.left),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding.right)
        ])
        syncStyle()
    }

    var cardBorderColor: NSColor {
        didSet { syncStyle() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func addFullWidth(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    override func updateLayer() {
        syncStyle()
    }

    private func syncStyle() {
        guard let layer else { return }
        layer.backgroundColor = NordicTheme.cardBg.cgColor
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = cardBorderColor.cgColor
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.035
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: -1)
    }
}

// MARK: - Custom Tactile Button

final class NordicButton: NSView {
    enum Style {
        case primary
        case secondary
        case dangerSubtle
        case sidebarGhost
    }

    var title: String {
        didSet { titleLabel.stringValue = title }
    }

    var symbolName: String? {
        didSet {
            if let symbolName {
                iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
                iconView.isHidden = false
            } else {
                iconView.isHidden = true
            }
        }
    }

    var isEnabled: Bool = true {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.5
            syncColors()
        }
    }

    var onTap: (() -> Void)?

    private let style: Style
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, symbolName: String? = nil, style: Style = .secondary, onTap: (() -> Void)? = nil) {
        self.title = title
        self.symbolName = symbolName
        self.style = style
        self.onTap = onTap
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false

        iconView.symbolConfiguration = .init(pointSize: style == .primary ? 12.5 : 11.5, weight: .semibold)
        if let symbolName {
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        } else {
            iconView.isHidden = true
        }

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: style == .dangerSubtle ? 11.5 : 12.5, weight: .semibold)

        row.addArrangedSubview(iconView)
        row.addArrangedSubview(titleLabel)
        addSubview(row)

        let hPad: CGFloat
        let height: CGFloat
        switch style {
        case .primary:
            hPad = 18
            height = 36
        case .secondary:
            hPad = 14
            height = 34
        case .dangerSubtle, .sidebarGhost:
            hPad = 11
            height = 28
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: hPad),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -hPad),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        syncColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
        syncColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        syncColors()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        syncColors()
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        syncColors()
        if inside {
            onTap?()
        }
    }

    override func updateLayer() {
        syncColors()
    }

    private func syncColors() {
        guard let layer else { return }
        layer.cornerRadius = (style == .dangerSubtle || style == .sidebarGhost) ? 7 : 8

        switch style {
        case .primary:
            let bg: NSColor
            if !isEnabled {
                bg = NordicTheme.cobalt
            } else if isPressed {
                bg = NordicTheme.cobaltPressed
            } else if isHovered {
                bg = NordicTheme.cobaltHover
            } else {
                bg = NordicTheme.cobalt
            }
            layer.backgroundColor = bg.cgColor
            layer.borderWidth = 0
            titleLabel.textColor = .white
            iconView.contentTintColor = .white

        case .secondary:
            let bg = isPressed
                ? NordicTheme.pillTrackBg
                : (isHovered ? NSColor(srgbRed: 0.910, green: 0.933, blue: 0.961, alpha: 1.0) : NSColor(srgbRed: 0.945, green: 0.961, blue: 0.976, alpha: 1.0))
            layer.backgroundColor = bg.cgColor
            layer.borderWidth = 1
            layer.borderColor = NordicTheme.wellBorder.cgColor
            titleLabel.textColor = NordicTheme.inkSecondary
            iconView.contentTintColor = NordicTheme.inkSecondary

        case .dangerSubtle:
            let bg = isHovered ? NordicTheme.dangerHover : NordicTheme.dangerBg
            layer.backgroundColor = bg.cgColor
            layer.borderWidth = 1
            layer.borderColor = NordicTheme.dangerBorder.cgColor
            titleLabel.textColor = NordicTheme.dangerText
            iconView.contentTintColor = NordicTheme.dangerText

        case .sidebarGhost:
            let bg = isHovered ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14) : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
            layer.backgroundColor = bg.cgColor
            layer.borderWidth = 1
            layer.borderColor = NordicTheme.sidebarCardBorder.cgColor
            titleLabel.textColor = NordicTheme.sidebarTextPrimary
            iconView.contentTintColor = NordicTheme.sidebarTextPrimary
        }
    }
}

// MARK: - Sidebar Navigation Pill Button

final class SidebarNavButton: NSView {
    var isSelected: Bool = false {
        didSet { syncStyle() }
    }
    var onSelect: (() -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, subtitle: String, symbolName: String, onSelect: @escaping () -> Void) {
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 11
        row.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        iconView.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        row.addArrangedSubview(iconView)
        row.addArrangedSubview(textStack)
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        syncStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        syncStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        syncStyle()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func updateLayer() {
        syncStyle()
    }

    private func syncStyle() {
        guard let layer else { return }
        layer.cornerRadius = 10
        if isSelected {
            layer.backgroundColor = NordicTheme.cobalt.cgColor
            titleLabel.textColor = .white
            subtitleLabel.textColor = NSColor(srgbRed: 0.859, green: 0.918, blue: 0.996, alpha: 1.0) // #DBEAFE
            iconView.contentTintColor = .white
        } else {
            layer.backgroundColor = isHovered ? NordicTheme.sidebarHoverBg.cgColor : NSColor.clear.cgColor
            titleLabel.textColor = NordicTheme.sidebarTextPrimary
            subtitleLabel.textColor = NordicTheme.sidebarTextSubtle
            iconView.contentTintColor = NordicTheme.sidebarTextMuted
        }
    }
}

// MARK: - Recessed Pill Segmented Control

final class NordicPillToggle: NSView {
    var selectedIndex: Int = 0 {
        didSet { syncSegments() }
    }
    var onSelectionChanged: ((Int) -> Void)?

    private var segmentViews: [SegmentPill] = []

    init(items: [String], selectedIndex: Int = 0) {
        self.selectedIndex = selectedIndex
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.backgroundColor = NordicTheme.pillTrackBg.cgColor
        layer?.cornerRadius = 9

        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false

        for (idx, item) in items.enumerated() {
            let seg = SegmentPill(title: item) { [weak self] in
                guard let self, self.selectedIndex != idx else { return }
                self.selectedIndex = idx
                self.onSelectionChanged?(idx)
            }
            segmentViews.append(seg)
            row.addArrangedSubview(seg)
        }

        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3)
        ])

        syncSegments()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        layer?.backgroundColor = NordicTheme.pillTrackBg.cgColor
        syncSegments()
    }

    private func syncSegments() {
        for (idx, seg) in segmentViews.enumerated() {
            seg.setActive(idx == selectedIndex)
        }
    }

    private final class SegmentPill: NSView {
        private let label = NSTextField(labelWithString: "")
        private let onClick: () -> Void
        private var isActive = false

        init(title: String, onClick: @escaping () -> Void) {
            self.onClick = onClick
            super.init(frame: .zero)
            wantsLayer = true
            translatesAutoresizingMaskIntoConstraints = false

            label.stringValue = title
            label.alignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)

            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                label.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func setActive(_ active: Bool) {
            isActive = active
            guard let layer else { return }
            layer.cornerRadius = 7
            if active {
                layer.backgroundColor = NordicTheme.cardBg.cgColor
                layer.shadowColor = NSColor.black.cgColor
                layer.shadowOpacity = 0.08
                layer.shadowRadius = 2
                layer.shadowOffset = CGSize(width: 0, height: -1)
                label.font = .systemFont(ofSize: 12, weight: .semibold)
                label.textColor = NordicTheme.inkPrimary
            } else {
                layer.backgroundColor = NSColor.clear.cgColor
                layer.shadowOpacity = 0
                label.font = .systemFont(ofSize: 12, weight: .medium)
                label.textColor = NordicTheme.inkMuted
            }
        }

        override func mouseDown(with event: NSEvent) {
            onClick()
        }
    }
}

// MARK: - Styled Text Field Well

final class NordicFieldBox: NSView {
    let textField: NSTextField
    private var isErrorHighlighted = false

    init(field: NSTextField, placeholder: String, monospaced: Bool = false) {
        self.textField = field
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = placeholder
        field.textColor = NordicTheme.inkPrimary
        field.font = monospaced
            ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : .systemFont(ofSize: 12.5, weight: .regular)
        field.lineBreakMode = .byTruncatingMiddle
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(field)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        syncLayer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setErrorHighlight(_ isError: Bool) {
        guard isErrorHighlighted != isError else { return }
        isErrorHighlighted = isError
        syncLayer()
    }

    override func updateLayer() {
        syncLayer()
    }

    private func syncLayer() {
        layer?.cornerRadius = 8
        if isErrorHighlighted {
            layer?.backgroundColor = NordicTheme.dangerBg.cgColor
            layer?.borderWidth = 1.5
            layer?.borderColor = NordicTheme.dangerText.cgColor
        } else {
            layer?.backgroundColor = NordicTheme.wellBg.cgColor
            layer?.borderWidth = 1
            layer?.borderColor = NordicTheme.wellBorder.cgColor
        }
    }
}

// MARK: - Interactive File Drop Well

final class NordicDropWell: NSView {
    let pathField = NSTextField()
    var onFileSelected: ((String) -> Void)?

    private let iconBadge = NordicSurfaceView(
        fillColor: NordicTheme.cobaltSoftBg,
        borderColor: NordicTheme.cobaltSoftBorder,
        cornerRadius: 9
    )
    private let browseButton: NordicButton
    private var isDragTargeted = false {
        didSet { syncLayer() }
    }

    init(placeholder: String, symbolName: String, buttonTitle: String = "Browse…", onBrowse: @escaping () -> Void) {
        self.browseButton = NordicButton(title: buttonTitle, symbolName: "folder", style: .secondary, onTap: onBrowse)
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        registerForDraggedTypes([.fileURL])

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        icon.contentTintColor = NordicTheme.cobalt
        icon.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(icon)

        NSLayoutConstraint.activate([
            iconBadge.widthAnchor.constraint(equalToConstant: 36),
            iconBadge.heightAnchor.constraint(equalToConstant: 36),
            icon.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor)
        ])

        pathField.isBordered = false
        pathField.drawsBackground = false
        pathField.focusRingType = .none
        pathField.placeholderString = placeholder
        pathField.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        pathField.textColor = NordicTheme.inkPrimary
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [iconBadge, pathField, browseButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 56),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        syncLayer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            isDragTargeted = true
            return .copy
        }
        return []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDragTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragTargeted = false
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], let first = urls.first else {
            return false
        }
        onFileSelected?(first.path)
        return true
    }

    override func updateLayer() {
        syncLayer()
    }

    private func syncLayer() {
        guard let layer else { return }
        layer.cornerRadius = 10
        layer.borderWidth = isDragTargeted ? 1.5 : 1
        layer.backgroundColor = (isDragTargeted ? NordicTheme.cobaltSoftBg : NordicTheme.wellBg).cgColor
        layer.borderColor = (isDragTargeted ? NordicTheme.cobalt : NordicTheme.wellBorder).cgColor
    }
}

// MARK: - Cryptographic Methods Telemetry Box

final class NordicCipherSummaryBox: NSView {
    private let headerTitle = NSTextField(labelWithString: "")
    private let badgePill = NordicSurfaceView(fillColor: NordicTheme.successBg, borderColor: NordicTheme.successBorder, cornerRadius: 10)
    private let badgeLabel = NSTextField(labelWithString: "")
    private let wrappingLabel = NSTextField(labelWithString: "")
    private let payloadLabel = NSTextField(labelWithString: "")

    init(sectionTitle: String) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.backgroundColor = NordicTheme.wellBg.cgColor
        layer?.borderColor = NordicTheme.cardBorder.cgColor

        headerTitle.stringValue = sectionTitle
        headerTitle.font = .systemFont(ofSize: 10, weight: .bold)
        headerTitle.textColor = NordicTheme.inkMuted

        badgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgePill.addSubview(badgeLabel)
        badgePill.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            badgePill.heightAnchor.constraint(equalToConstant: 21),
            badgeLabel.leadingAnchor.constraint(equalTo: badgePill.leadingAnchor, constant: 9),
            badgeLabel.trailingAnchor.constraint(equalTo: badgePill.trailingAnchor, constant: -9),
            badgeLabel.centerYAnchor.constraint(equalTo: badgePill.centerYAnchor)
        ])

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let topRow = NSStackView(views: [headerTitle, spacer, badgePill])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.distribution = .fill

        wrappingLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
        wrappingLabel.textColor = NordicTheme.inkPrimary
        wrappingLabel.lineBreakMode = .byTruncatingTail

        payloadLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        payloadLabel.textColor = NordicTheme.inkMuted
        payloadLabel.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [topRow, wrappingLabel, payloadLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            wrappingLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            payloadLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(sectionTitle: String? = nil, report: EncryptionCipherReport) {
        if let sectionTitle {
            headerTitle.stringValue = sectionTitle
        }
        wrappingLabel.stringValue = "Key Wrap:  \(report.keyWrappingDetail)"
        payloadLabel.stringValue = "Payload:   \(report.payloadCipherDetail)  ·  \(report.encodingDetail)"

        switch report.quantumSafety {
        case .postQuantum:
            badgePill.fillColor = NordicTheme.successBg
            badgePill.borderColor = NordicTheme.successBorder
            badgeLabel.textColor = NordicTheme.successText
            badgeLabel.stringValue = "● \(report.badgeTitle)"
            layer?.borderColor = NordicTheme.successBorder.cgColor
        case .legacyNonPQ:
            badgePill.fillColor = NordicTheme.amberBg
            badgePill.borderColor = NSColor(srgbRed: 0.988, green: 0.827, blue: 0.302, alpha: 1.0)
            badgeLabel.textColor = NordicTheme.amberText
            badgeLabel.stringValue = "▲ \(report.badgeTitle)"
            layer?.borderColor = NSColor(srgbRed: 0.988, green: 0.827, blue: 0.302, alpha: 1.0).cgColor
        case .unknown:
            badgePill.fillColor = NordicTheme.cobaltSoftBg
            badgePill.borderColor = NordicTheme.cobaltSoftBorder
            badgeLabel.textColor = NordicTheme.cobaltHover
            badgeLabel.stringValue = "● \(report.badgeTitle)"
            layer?.borderColor = NordicTheme.cobaltSoftBorder.cgColor
        }
    }
}

// MARK: - Offline Passphrase Strength Meter

final class NordicStrengthMeter: NSView {
    private var segments: [NordicSurfaceView] = []
    private let badgeLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        let barRow = NSStackView()
        barRow.orientation = .horizontal
        barRow.distribution = .fillEqually
        barRow.spacing = 5
        barRow.translatesAutoresizingMaskIntoConstraints = false
        for _ in 0..<4 {
            let seg = NordicSurfaceView(fillColor: NordicTheme.pillTrackBg, cornerRadius: 2.5)
            seg.heightAnchor.constraint(equalToConstant: 5).isActive = true
            segments.append(seg)
            barRow.addArrangedSubview(seg)
        }

        badgeLabel.font = .systemFont(ofSize: 11, weight: .bold)
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)

        detailLabel.font = .systemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = NordicTheme.inkMuted
        detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textRow = NSStackView(views: [badgeLabel, detailLabel])
        textRow.orientation = .horizontal
        textRow.alignment = .firstBaseline
        textRow.distribution = .fill
        textRow.spacing = 8

        let stack = NSStackView(views: [barRow, textRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            barRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            textRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ assessment: PassphraseAssessment) {
        let filledCount: Int
        let accent: NSColor
        switch assessment.tier {
        case .weak:
            filledCount = 1
            accent = NordicTheme.dangerText
        case .moderate:
            filledCount = 2
            accent = NordicTheme.amberText
        case .strong:
            filledCount = 3
            accent = NordicTheme.cobalt
        case .cryptographic:
            filledCount = 4
            accent = NordicTheme.emerald
        }

        for (idx, seg) in segments.enumerated() {
            seg.fillColor = (idx < filledCount) ? accent : NordicTheme.pillTrackBg
        }
        badgeLabel.textColor = accent
        badgeLabel.stringValue = assessment.label
        detailLabel.stringValue = assessment.detail
    }

    func reset() {
        for seg in segments {
            seg.fillColor = NordicTheme.pillTrackBg
        }
        badgeLabel.stringValue = ""
        detailLabel.stringValue = ""
    }
}
