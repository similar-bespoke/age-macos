import AppKit

final class MainViewController: NSViewController, NSTextViewDelegate, NSTextFieldDelegate {
    private var binaries = BinaryPaths.discover()
    private var pendingOutdatedStatus: HomebrewUpdateStatus?
    private var isBusy = false {
        didSet { updateControlStates() }
    }

    // Sidebar Navigation & Engine / Updater
    private var navButtons: [SidebarNavButton] = []
    private var pages: [NSView] = []
    private var activePageIndex = 0
    private let engineDot = NordicSurfaceView(fillColor: NordicTheme.emerald, cornerRadius: 4)
    private let engineLabel = NSTextField(labelWithString: "age ready")
    private lazy var recoveryGuideBtn = NordicButton(title: "Recovery Guide", symbolName: "lifepreserver", style: .sidebarGhost) { [weak self] in
        self?.showRecoveryGuideDialog()
    }
    private lazy var checkUpdateBtn = NordicButton(title: "Check Updates", symbolName: "arrow.triangle.2.circlepath", style: .sidebarGhost) { [weak self] in
        self?.handleSidebarUpdateButton()
    }
    private lazy var locateAgeBtn = NordicButton(title: "Locate…", style: .sidebarGhost) { [weak self] in
        self?.locateAgeTapped()
    }

    // Status Banner (Workspace Bottom)
    private let bannerCard = NordicSurfaceView(
        fillColor: NordicTheme.successBg,
        borderColor: NordicTheme.successBorder,
        cornerRadius: 10
    )
    private let bannerSpinner = NSProgressIndicator()
    private let bannerIcon = NSImageView()
    private let bannerLabel = NSTextField(wrappingLabelWithString: "")

    // MARK: - Encrypt State & Controls (Post-Quantum Default)
    private let encSourceToggle = NordicPillToggle(items: ["File Input", "Direct Text (No Disk)"])
    private let encFileSection = NSStackView()
    private lazy var encDropWell = NordicDropWell(
        placeholder: "Drop a file here or click Browse…",
        symbolName: "doc.fill"
    ) { [weak self] in
        self?.chooseEncryptInput()
    }
    private let encTextSection = NSStackView()
    private let encPlaintextScroll = NSTextView.scrollableTextView()
    private var encPlaintextView: NSTextView { encPlaintextScroll.documentView as! NSTextView }
    private lazy var encPasteTextBtn = NordicButton(title: "Paste", symbolName: "doc.on.clipboard", style: .secondary) { [weak self] in
        self?.pasteIntoEncryptText()
    }
    private lazy var encClearTextBtn = NordicButton(title: "Clear Text", symbolName: "xmark", style: .dangerSubtle) { [weak self] in
        self?.clearEncryptText()
        self?.showSuccess("Plaintext buffer cleared from memory.")
    }
    private let encOutputField = NSTextField()
    private var encConfirmedOverwritePath: String?
    private let encArmorToggle = NordicPillToggle(items: ["Binary (.age)", "ASCII Armor (-a PEM)"])

    // Index 0 = Post-Quantum Key (Default), Index 1 = Passphrase (scrypt)
    private let encMethodToggle = NordicPillToggle(items: ["Post-Quantum / Key (Default)", "Passphrase (scrypt)"], selectedIndex: 0)
    private let encPublicKeySection = NSStackView()
    private let encRecipientsFileField = NSTextField()
    private lazy var encQuickPQKeyBtn = NordicButton(title: "New PQ Key…", symbolName: "sparkles", style: .secondary) { [weak self] in
        self?.quickCreatePQKeyForEncryption()
    }
    private let encRecipientsScroll = NSTextView.scrollableTextView()
    private var encRecipientsTextView: NSTextView { encRecipientsScroll.documentView as! NSTextView }

    private let encPassphraseSection = NSStackView()
    private let encPassphraseField = NSSecureTextField()
    private let encConfirmPassphraseField = NSSecureTextField()
    private var encConfirmPassBox: NordicFieldBox?
    private let encPassMismatchLabel = NSTextField(labelWithString: "Passphrases do not match")
    private let encStrengthMeter = NordicStrengthMeter()
    private var encPassphraseIsGeneratedBIP39 = false
    private lazy var encGenerateBIP39Btn = NordicButton(title: "Generate 24-Word", symbolName: "sparkles", style: .secondary) { [weak self] in
        self?.generateBIP39PassphraseTapped()
    }
    private lazy var encDiceBIP39Btn = NordicButton(title: "Dice Roll…", symbolName: "die.face.6.fill", style: .secondary) { [weak self] in
        self?.diceRollBIP39Tapped()
    }
    private let encMnemonicBox = NSStackView()
    private let encMnemonicTimerPill = NordicSurfaceView(fillColor: NordicTheme.amberBg, cornerRadius: 10)
    private let encMnemonicTimerLabel = NSTextField(labelWithString: "")
    private let encMnemonicOfflineWarning = NSTextField(wrappingLabelWithString: "")
    private lazy var encNoClipboardCheck: NSButton = {
        let btn = NSButton(checkboxWithTitle: "Display only (no clipboard)", target: self, action: #selector(noClipboardToggled))
        btn.font = .systemFont(ofSize: 11, weight: .medium)
        btn.state = .off
        return btn
    }()
    private lazy var encCopyMnemonicBtn = NordicButton(title: "Copy", symbolName: "doc.on.doc", style: .secondary) { [weak self] in
        self?.copyActiveMnemonicPhrase()
    }
    private lazy var encHideMnemonicBtn = NordicButton(title: "Hide Phrase", symbolName: "eye.slash", style: .dangerSubtle) { [weak self] in
        self?.clearGeneratedMnemonicDisplay(clearFieldsToo: false)
    }
    private let encMnemonicScroll = NSTextView.scrollableTextView()
    private var encMnemonicTextView: NSTextView { encMnemonicScroll.documentView as! NSTextView }
    private var encMnemonicIndices: [Int] = []
    private var encMnemonicTimer: Timer?
    private var encMnemonicRemainingSeconds = 0
    private var sensitiveClipboardTimer: Timer?
    private var sensitiveClipboardChangeCount: Int?

    private let encCipherBox = NordicCipherSummaryBox(sectionTitle: "ACTIVE CRYPTOGRAPHY (PRE-ENCRYPT)")
    private lazy var encPrimaryBtn = NordicButton(title: "Encrypt (Post-Quantum)", symbolName: "lock.fill", style: .primary) { [weak self] in
        self?.encryptTapped()
    }

    // MARK: - Decrypt State & Controls
    private let decDestinationToggle = NordicPillToggle(items: ["RAM Viewer (No Disk)", "Decrypt from File"])
    private lazy var decDropWell = NordicDropWell(
        placeholder: "Drop an .age file here or click Browse…",
        symbolName: "lock.doc.fill"
    ) { [weak self] in
        self?.chooseDecryptInput()
    }
    private let decCipherBox = NordicCipherSummaryBox(sectionTitle: "DETECTED HEADER METADATA (AGE-INSPECT)")
    private var decryptInspectEpoch: UInt64 = 0
    private var lastInspectedPath: String?
    private var lastInspectedReport: EncryptionCipherReport?
    private let decOutputSection = NSStackView()
    private let decOutputField = NSTextField()
    private var decConfirmedOverwritePath: String?

    // Index 0 = Identity Key File (PQ / X25519), Index 1 = Passphrase (scrypt)
    private let decMethodToggle = NordicPillToggle(items: ["Identity Key File (PQ / X25519)", "Passphrase (scrypt)"], selectedIndex: 0)
    private let decIdentitySection = NSStackView()
    private let decIdentityField = NSTextField()
    private let decPassphraseSection = NSStackView()
    private let decPassphraseField = NSSecureTextField()

    private lazy var decPrimaryBtn = NordicButton(title: "Unlock in RAM", symbolName: "lock.open.fill", style: .primary) { [weak self] in
        self?.decryptTapped()
    }
    private struct RAMPreviewSession {
        let sourceFilePath: String
        let isArmored: Bool
        let stanzaCount: Int
        let unlockedWithPassphrase: Bool
        let identityKeyPath: String?
        let identityIsEncrypted: Bool
        let passphraseDigest: EphemeralPassphraseDigest?
    }

    private let decPreviewCard = NordicCard(borderColor: NordicTheme.activePreviewBorder, spacing: 8)
    private let decCountdownPill = NordicSurfaceView(fillColor: NordicTheme.amberBg, cornerRadius: 11)
    private let decCountdownLabel = NSTextField(labelWithString: "")
    private lazy var decEditBtn = NordicButton(title: "Edit", symbolName: "pencil", style: .secondary) { [weak self] in
        self?.enterRAMPreviewEditMode()
    }
    private lazy var decSaveChangesBtn = NordicButton(title: "Save Changes", symbolName: "checkmark", style: .primary) { [weak self] in
        self?.saveEditedRAMPreviewTapped()
    }
    private lazy var decCancelEditBtn = NordicButton(title: "Discard", symbolName: "xmark", style: .secondary) { [weak self] in
        self?.discardRAMPreviewEdits()
    }
    private lazy var decClearNowBtn = NordicButton(title: "Clear Preview", symbolName: "trash", style: .dangerSubtle) { [weak self] in
        self?.clearDecryptedPreview()
        self?.showSuccess("Decrypted preview cleared.")
    }
    private let decPreviewScroll = NSTextView.scrollableTextView()
    private var decPreviewTextView: NSTextView { decPreviewScroll.documentView as! NSTextView }
    private var decClearTimer: Timer?
    private var decRemainingSeconds = 0
    private var decryptPreviewEpoch: UInt64 = 0
    private var ramSession: RAMPreviewSession?
    private var isEditingRAMPreview = false
    private var originalRAMPreviewText = ""

    // MARK: - Keychain State & Controls (Post-Quantum Default)
    private let keyAlgorithmToggle = NordicPillToggle(
        items: ["Post-Quantum Hybrid (ML-KEM-768 + X25519)", "Classic X25519 (Legacy)"],
        selectedIndex: 0
    )
    private lazy var createProtectedKeyBtn = NordicButton(title: "Create Protected PQ Keypair…", symbolName: "lock.shield.fill", style: .primary) { [weak self] in
        self?.createProtectedKeypairTapped()
    }
    private lazy var generateKeyBtn = NordicButton(title: "Raw Key…", symbolName: "key", style: .secondary) { [weak self] in
        self?.generateKeypairTapped()
    }
    private let generatedKeyInfoLabel = NSTextField(wrappingLabelWithString: "")
    private let generatedPubKeyField = NSTextField()
    private var lastGeneratedKeyFilePath: String?
    private lazy var useGeneratedInEncryptBtn = NordicButton(title: "Use in Encrypt", symbolName: "arrow.right.circle", style: .secondary) { [weak self] in
        guard let self, let path = self.lastGeneratedKeyFilePath else { return }
        self.applyKeyFileToEncryptAndDecrypt(path)
    }
    private lazy var copyGeneratedBtn = NordicButton(title: "Copy", symbolName: "doc.on.doc", style: .secondary) { [weak self] in
        self?.copyToPasteboard(self?.generatedPubKeyField.stringValue ?? "")
    }
    private lazy var saveGeneratedPubBtn = NordicButton(title: "Save .txt…", symbolName: "square.and.arrow.down", style: .secondary) { [weak self] in
        guard let self else { return }
        let pub = self.generatedPubKeyField.stringValue
        let defaultName = pub.hasPrefix("age1pq1") ? "pq-public.txt" : "classic-public.txt"
        self.savePublicKeyToFile(pub, defaultName: defaultName)
    }

    private lazy var inspectKeyBtn = NordicButton(title: "Choose Key File…", symbolName: "doc.text.magnifyingglass", style: .secondary) { [weak self] in
        self?.inspectKeyTapped()
    }
    private let inspectedKeyInfoLabel = NSTextField(wrappingLabelWithString: "")
    private let inspectedPubKeyField = NSTextField()
    private lazy var copyInspectedBtn = NordicButton(title: "Copy", symbolName: "doc.on.doc", style: .secondary) { [weak self] in
        self?.copyToPasteboard(self?.inspectedPubKeyField.stringValue ?? "")
    }
    private lazy var saveInspectedPubBtn = NordicButton(title: "Save .txt…", symbolName: "square.and.arrow.down", style: .secondary) { [weak self] in
        guard let self else { return }
        let pub = self.inspectedPubKeyField.stringValue
        let defaultName = pub.hasPrefix("age1pq1") ? "pq-public.txt" : "classic-public.txt"
        self.savePublicKeyToFile(pub, defaultName: defaultName)
    }
    private lazy var locateKeygenBtn = NordicButton(title: "Locate age-keygen…", symbolName: "folder", style: .secondary) { [weak self] in
        self?.locateKeygenTapped()
    }

    // MARK: - Lifecycle

    override func loadView() {
        let root = NordicSurfaceView(fillColor: NordicTheme.workspaceBg)
        root.frame = NSRect(x: 0, y: 0, width: 830, height: 740)
        self.view = root
        setupSplitLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        encRecipientsTextView.delegate = self
        decPreviewTextView.delegate = self
        encOutputField.delegate = self
        decOutputField.delegate = self
        encRecipientsFileField.delegate = self
        encPassphraseField.delegate = self
        encConfirmPassphraseField.delegate = self
        wireCallbacks()
        refreshPlannedEncryptCipherBox()
        selectPage(0)
        refreshBinaryStatus()
    }

    func textDidChange(_ notification: Notification) {
        if (notification.object as? NSTextView) === encRecipientsTextView {
            refreshPlannedEncryptCipherBox()
        } else if (notification.object as? NSTextView) === decPreviewTextView, isEditingRAMPreview {
            // Reset inactivity timer while actively editing so the user isn't cut off mid-sentence.
            decRemainingSeconds = 180
            decCountdownLabel.stringValue = "⏱ Editing in RAM · Auto-clears in \(decRemainingSeconds)s idle"
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === encOutputField {
            if AgeRunner.standardizeAbsolutePath(field.stringValue) != encConfirmedOverwritePath {
                encConfirmedOverwritePath = nil
            }
        } else if field === decOutputField {
            if AgeRunner.standardizeAbsolutePath(field.stringValue) != decConfirmedOverwritePath {
                decConfirmedOverwritePath = nil
            }
        } else if field === encRecipientsFileField {
            refreshPlannedEncryptCipherBox()
        } else if field === encPassphraseField {
            encPassphraseIsGeneratedBIP39 = false
            refreshPassphraseStrengthMeter()
            refreshPassphraseMatchState()
        } else if field === encConfirmPassphraseField {
            refreshPassphraseMatchState()
        }
    }

    // MARK: - Split Architecture Setup

    private func setupSplitLayout() {
        let sidebar = buildSidebar()
        let workspace = buildWorkspace()

        view.addSubview(sidebar)
        view.addSubview(workspace)

        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 224),

            workspace.topAnchor.constraint(equalTo: view.topAnchor),
            workspace.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            workspace.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            workspace.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func buildSidebar() -> NSView {
        let sidebar = NordicSurfaceView(fillColor: NordicTheme.sidebarBg)

        // Brand Lockup (Quantum Icon + SalvAge + v1.1 Version Pill)
        let brandIconTile = NordicSurfaceView(fillColor: NordicTheme.cobalt, cornerRadius: 9)
        brandIconTile.layer?.masksToBounds = true
        let iconImgView = NSImageView()
        iconImgView.translatesAutoresizingMaskIntoConstraints = false
        if let appIcon = NSImage(named: NSImage.applicationIconName), Bundle.main.path(forResource: "AppIcon", ofType: "icns") != nil {
            iconImgView.image = appIcon
            iconImgView.imageScaling = .scaleProportionallyUpOrDown
            brandIconTile.addSubview(iconImgView)
            NSLayoutConstraint.activate([
                brandIconTile.widthAnchor.constraint(equalToConstant: 36),
                brandIconTile.heightAnchor.constraint(equalToConstant: 36),
                iconImgView.topAnchor.constraint(equalTo: brandIconTile.topAnchor),
                iconImgView.bottomAnchor.constraint(equalTo: brandIconTile.bottomAnchor),
                iconImgView.leadingAnchor.constraint(equalTo: brandIconTile.leadingAnchor),
                iconImgView.trailingAnchor.constraint(equalTo: brandIconTile.trailingAnchor)
            ])
        } else {
            iconImgView.image = NSImage(systemSymbolName: "atom", accessibilityDescription: "SalvAge")
            iconImgView.contentTintColor = .white
            iconImgView.symbolConfiguration = .init(pointSize: 17, weight: .semibold)
            brandIconTile.addSubview(iconImgView)
            NSLayoutConstraint.activate([
                brandIconTile.widthAnchor.constraint(equalToConstant: 36),
                brandIconTile.heightAnchor.constraint(equalToConstant: 36),
                iconImgView.centerXAnchor.constraint(equalTo: brandIconTile.centerXAnchor),
                iconImgView.centerYAnchor.constraint(equalTo: brandIconTile.centerYAnchor)
            ])
        }

        let brandTitle = NSTextField(labelWithString: "SalvAge")
        brandTitle.font = .systemFont(ofSize: 15.5, weight: .bold)
        brandTitle.textColor = NordicTheme.sidebarTextPrimary

        let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.3.3"
        let verPill = NordicSurfaceView(
            fillColor: NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 0.20),
            borderColor: NSColor(srgbRed: 0.376, green: 0.647, blue: 0.980, alpha: 0.35),
            cornerRadius: 6
        )
        let verLbl = NSTextField(labelWithString: "v\(appVersion)")
        verLbl.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        verLbl.textColor = NSColor(srgbRed: 0.576, green: 0.773, blue: 0.992, alpha: 1.0)
        verLbl.translatesAutoresizingMaskIntoConstraints = false
        verPill.addSubview(verLbl)
        verPill.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            verPill.heightAnchor.constraint(equalToConstant: 18),
            verLbl.leadingAnchor.constraint(equalTo: verPill.leadingAnchor, constant: 6),
            verLbl.trailingAnchor.constraint(equalTo: verPill.trailingAnchor, constant: -6),
            verLbl.centerYAnchor.constraint(equalTo: verPill.centerYAnchor)
        ])

        let titleAndVersionRow = NSStackView(views: [brandTitle, verPill])
        titleAndVersionRow.orientation = .horizontal
        titleAndVersionRow.alignment = .centerY
        titleAndVersionRow.spacing = 6

        let brandSub = NSTextField(labelWithString: "Post-Quantum age Vault")
        brandSub.font = .systemFont(ofSize: 11, weight: .regular)
        brandSub.textColor = NordicTheme.sidebarTextSubtle

        let brandTextStack = NSStackView(views: [titleAndVersionRow, brandSub])
        brandTextStack.orientation = .vertical
        brandTextStack.alignment = .leading
        brandTextStack.spacing = 2

        let brandRow = NSStackView(views: [brandIconTile, brandTextStack])
        brandRow.orientation = .horizontal
        brandRow.alignment = .centerY
        brandRow.spacing = 10
        brandRow.translatesAutoresizingMaskIntoConstraints = false

        // Navigation Items
        let encNav = SidebarNavButton(title: "Encrypt", subtitle: "PQ ML-KEM + ChaCha20", symbolName: "lock.fill") { [weak self] in
            self?.selectPage(0)
        }
        let decNav = SidebarNavButton(title: "Decrypt", subtitle: "Zero-disk & inspect", symbolName: "lock.open.fill") { [weak self] in
            self?.selectPage(1)
        }
        let keyNav = SidebarNavButton(title: "Keychain", subtitle: "PQ & X25519 identities", symbolName: "key.fill") { [weak self] in
            self?.selectPage(2)
        }
        navButtons = [encNav, decNav, keyNav]

        let navStack = NSStackView(views: navButtons)
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 6
        navStack.translatesAutoresizingMaskIntoConstraints = false
        for btn in navButtons {
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        // Bottom Engine & Updater Card
        let engineBox = NordicSurfaceView(
            fillColor: NordicTheme.sidebarCardBg,
            borderColor: NordicTheme.sidebarCardBorder,
            cornerRadius: 10
        )
        NSLayoutConstraint.activate([
            engineDot.widthAnchor.constraint(equalToConstant: 8),
            engineDot.heightAnchor.constraint(equalToConstant: 8)
        ])
        engineLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        engineLabel.textColor = NordicTheme.sidebarTextPrimary
        engineLabel.lineBreakMode = .byTruncatingTail

        let topEngineRow = NSStackView(views: [engineDot, engineLabel, makeFlexSpacer()])
        topEngineRow.orientation = .horizontal
        topEngineRow.alignment = .centerY
        topEngineRow.distribution = .fill
        topEngineRow.spacing = 8

        let recoveryRow = NSStackView(views: [recoveryGuideBtn, makeFlexSpacer()])
        recoveryRow.orientation = .horizontal
        recoveryRow.alignment = .centerY
        recoveryRow.distribution = .fill
        recoveryRow.spacing = 6

        let actionEngineRow = NSStackView(views: [checkUpdateBtn, locateAgeBtn, makeFlexSpacer()])
        actionEngineRow.orientation = .horizontal
        actionEngineRow.alignment = .centerY
        actionEngineRow.distribution = .fill
        actionEngineRow.spacing = 6

        let engineOuter = NSStackView(views: [topEngineRow, recoveryRow, actionEngineRow])
        engineOuter.orientation = .vertical
        engineOuter.alignment = .leading
        engineOuter.spacing = 8
        engineOuter.translatesAutoresizingMaskIntoConstraints = false
        engineBox.addSubview(engineOuter)

        NSLayoutConstraint.activate([
            engineOuter.topAnchor.constraint(equalTo: engineBox.topAnchor, constant: 10),
            engineOuter.bottomAnchor.constraint(equalTo: engineBox.bottomAnchor, constant: -10),
            engineOuter.leadingAnchor.constraint(equalTo: engineBox.leadingAnchor, constant: 12),
            engineOuter.trailingAnchor.constraint(equalTo: engineBox.trailingAnchor, constant: -10),
            topEngineRow.widthAnchor.constraint(equalTo: engineOuter.widthAnchor),
            recoveryRow.widthAnchor.constraint(equalTo: engineOuter.widthAnchor),
            actionEngineRow.widthAnchor.constraint(equalTo: engineOuter.widthAnchor)
        ])

        sidebar.addSubview(brandRow)
        sidebar.addSubview(navStack)
        sidebar.addSubview(engineBox)

        NSLayoutConstraint.activate([
            brandRow.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 48),
            brandRow.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 18),
            brandRow.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -18),

            navStack.topAnchor.constraint(equalTo: brandRow.bottomAnchor, constant: 24),
            navStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
            navStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),

            engineBox.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
            engineBox.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
            engineBox.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -16)
        ])

        return sidebar
    }

    private func buildWorkspace() -> NSView {
        let workspace = NordicSurfaceView(fillColor: NordicTheme.workspaceBg)

        let pageHolder = NSView()
        pageHolder.translatesAutoresizingMaskIntoConstraints = false

        let encPage = buildEncryptPage()
        let decPage = buildDecryptPage()
        let keyPage = buildKeychainPage()
        pages = [encPage, decPage, keyPage]

        for page in pages {
            page.translatesAutoresizingMaskIntoConstraints = false
            pageHolder.addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: pageHolder.topAnchor),
                page.leadingAnchor.constraint(equalTo: pageHolder.leadingAnchor),
                page.trailingAnchor.constraint(equalTo: pageHolder.trailingAnchor),
                page.bottomAnchor.constraint(lessThanOrEqualTo: pageHolder.bottomAnchor)
            ])
        }

        bannerCard.isHidden = true
        bannerSpinner.style = .spinning
        bannerSpinner.controlSize = .small
        bannerSpinner.isDisplayedWhenStopped = false
        bannerIcon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        bannerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        bannerLabel.isSelectable = true

        bannerIcon.setContentHuggingPriority(.required, for: .horizontal)
        bannerSpinner.setContentHuggingPriority(.required, for: .horizontal)
        bannerLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let bannerRow = NSStackView(views: [bannerSpinner, bannerIcon, bannerLabel])
        bannerRow.orientation = .horizontal
        bannerRow.alignment = .centerY
        bannerRow.distribution = .fill
        bannerRow.spacing = 8
        bannerRow.translatesAutoresizingMaskIntoConstraints = false
        bannerCard.addSubview(bannerRow)

        NSLayoutConstraint.activate([
            bannerRow.topAnchor.constraint(equalTo: bannerCard.topAnchor, constant: 9),
            bannerRow.bottomAnchor.constraint(equalTo: bannerCard.bottomAnchor, constant: -9),
            bannerRow.leadingAnchor.constraint(equalTo: bannerCard.leadingAnchor, constant: 14),
            bannerRow.trailingAnchor.constraint(equalTo: bannerCard.trailingAnchor, constant: -14)
        ])

        workspace.addSubview(pageHolder)
        workspace.addSubview(bannerCard)

        NSLayoutConstraint.activate([
            pageHolder.topAnchor.constraint(equalTo: workspace.topAnchor, constant: 24),
            pageHolder.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 26),
            pageHolder.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -26),
            pageHolder.bottomAnchor.constraint(equalTo: bannerCard.topAnchor, constant: -10),

            bannerCard.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 26),
            bannerCard.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -26),
            bannerCard.bottomAnchor.constraint(equalTo: workspace.bottomAnchor, constant: -16)
        ])

        return workspace
    }

    // MARK: - Page 1: Encrypt (Post-Quantum Default)

    private func buildEncryptPage() -> NSView {
        let stack = makePageStack()
        addFullWidth(
            makePageHeader(
                title: "Encrypt File or Note",
                subtitle: "Defaults to Post-Quantum ML-KEM-768 + X25519 hybrid encryption.",
                badge: "PQ Default"
            ),
            to: stack
        )

        // Card 1: Source, Output & Armor
        let sourceCard = NordicCard(
            padding: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16),
            spacing: 11
        )
        sourceCard.addFullWidth(encSourceToggle)

        encFileSection.orientation = .vertical
        encFileSection.alignment = .leading
        encFileSection.spacing = 5
        encFileSection.addArrangedSubview(makeSectionLabel("SOURCE FILE"))
        encFileSection.addArrangedSubview(encDropWell)
        encDropWell.widthAnchor.constraint(equalTo: encFileSection.widthAnchor).isActive = true
        sourceCard.addFullWidth(encFileSection)

        encTextSection.orientation = .vertical
        encTextSection.alignment = .leading
        encTextSection.spacing = 6
        let txtHdr = NSStackView(views: [makeSectionLabel("PLAINTEXT RAM BUFFER (NEVER WRITTEN TO DISK)"), makeFlexSpacer(), encPasteTextBtn, encClearTextBtn])
        txtHdr.orientation = .horizontal
        txtHdr.alignment = .centerY
        txtHdr.distribution = .fill
        txtHdr.spacing = 8
        configureSecureTextView(encPlaintextView)
        styleTextScrollView(encPlaintextScroll, height: 84)
        encTextSection.addArrangedSubview(txtHdr)
        encTextSection.addArrangedSubview(encPlaintextScroll)
        txtHdr.widthAnchor.constraint(equalTo: encTextSection.widthAnchor).isActive = true
        encPlaintextScroll.widthAnchor.constraint(equalTo: encTextSection.widthAnchor).isActive = true
        encTextSection.isHidden = true
        sourceCard.addFullWidth(encTextSection)

        encOutputField.target = self
        encOutputField.action = #selector(encryptOutputEdited)
        let outBox = NordicFieldBox(field: encOutputField, placeholder: "Destination .age file path", monospaced: true)
        let saveAsBtn = NordicButton(title: "Save As…", symbolName: "folder", style: .secondary) { [weak self] in
            self?.chooseEncryptOutput()
        }
        sourceCard.addFullWidth(makeFieldWithButtonSection(label: "ENCRYPTED OUTPUT & ENCODING", fieldBox: outBox, button: saveAsBtn))
        sourceCard.addFullWidth(encArmorToggle)
        addFullWidth(sourceCard, to: stack)

        // Card 2: Post-Quantum Key / Passphrase Credential
        let credCard = NordicCard(
            padding: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16),
            spacing: 11
        )
        credCard.addFullWidth(encMethodToggle)

        // Post-Quantum Key / Identity Section (Visible by Default)
        encPublicKeySection.orientation = .vertical
        encPublicKeySection.alignment = .leading
        encPublicKeySection.spacing = 7

        let keyFileLbl = makeSectionLabel("POST-QUANTUM IDENTITY (-i) OR RECIPIENTS FILE (-R)")
        let recFileBox = NordicFieldBox(field: encRecipientsFileField, placeholder: "Select PQ identity (key.txt) or recipients file…", monospaced: true)
        encRecipientsFileField.target = self
        encRecipientsFileField.action = #selector(recipientsFileEdited)
        let recBrowseBtn = NordicButton(title: "Browse…", symbolName: "key", style: .secondary) { [weak self] in
            self?.chooseRecipientsFile()
        }
        let recRow = NSStackView(views: [recFileBox, recBrowseBtn, encQuickPQKeyBtn])
        recRow.orientation = .horizontal
        recRow.alignment = .centerY
        recRow.distribution = .fill
        recRow.spacing = 8

        let pubLbl = makeSectionLabel("OR PASTE PUBLIC RECIPIENT KEY(S) — ONE PER LINE (AGE1PQ1…)")
        configureSecureTextView(encRecipientsTextView)
        styleTextScrollView(encRecipientsScroll, height: 54)

        encPublicKeySection.addArrangedSubview(keyFileLbl)
        encPublicKeySection.addArrangedSubview(recRow)
        encPublicKeySection.addArrangedSubview(pubLbl)
        encPublicKeySection.addArrangedSubview(encRecipientsScroll)
        recRow.widthAnchor.constraint(equalTo: encPublicKeySection.widthAnchor).isActive = true
        encRecipientsScroll.widthAnchor.constraint(equalTo: encPublicKeySection.widthAnchor).isActive = true
        credCard.addFullWidth(encPublicKeySection)

        // Passphrase Section (Hidden until selected)
        encPassphraseSection.orientation = .vertical
        encPassphraseSection.alignment = .leading
        encPassphraseSection.spacing = 8

        let passHdr = NSStackView(views: [
            makeSectionLabel("PASSPHRASE (CUSTOM OR 24-WORD BIP-39 MNEMONIC)"),
            makeFlexSpacer(),
            encGenerateBIP39Btn,
            encDiceBIP39Btn
        ])
        passHdr.orientation = .horizontal
        passHdr.alignment = .centerY
        passHdr.distribution = .fill
        passHdr.spacing = 6

        let passBox1 = NordicFieldBox(field: encPassphraseField, placeholder: "Enter passphrase (or generate 24 words)…")
        let passBox2 = NordicFieldBox(field: encConfirmPassphraseField, placeholder: "Confirm passphrase…")
        encConfirmPassBox = passBox2
        let passRow = NSStackView(views: [passBox1, passBox2])
        passRow.orientation = .horizontal
        passRow.distribution = .fillEqually
        passRow.spacing = 10

        encPassMismatchLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        encPassMismatchLabel.textColor = NordicTheme.dangerText
        encPassMismatchLabel.isHidden = true

        // Ephemeral 24-Word BIP-39 Backup Grid (hidden until generated)
        encMnemonicBox.orientation = .vertical
        encMnemonicBox.alignment = .leading
        encMnemonicBox.spacing = 6

        encMnemonicTimerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        encMnemonicTimerLabel.textColor = NordicTheme.amberText
        encMnemonicTimerLabel.translatesAutoresizingMaskIntoConstraints = false
        encMnemonicTimerPill.addSubview(encMnemonicTimerLabel)
        encMnemonicTimerPill.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            encMnemonicTimerPill.heightAnchor.constraint(equalToConstant: 22),
            encMnemonicTimerLabel.leadingAnchor.constraint(equalTo: encMnemonicTimerPill.leadingAnchor, constant: 9),
            encMnemonicTimerLabel.trailingAnchor.constraint(equalTo: encMnemonicTimerPill.trailingAnchor, constant: -9),
            encMnemonicTimerLabel.centerYAnchor.constraint(equalTo: encMnemonicTimerPill.centerYAnchor)
        ])

        let mnemHdr = NSStackView(views: [encMnemonicTimerPill, makeFlexSpacer(), encNoClipboardCheck, encCopyMnemonicBtn, encHideMnemonicBtn])
        mnemHdr.orientation = .horizontal
        mnemHdr.alignment = .centerY
        mnemHdr.distribution = .fill
        mnemHdr.spacing = 8

        encMnemonicOfflineWarning.font = .systemFont(ofSize: 11, weight: .semibold)
        encMnemonicOfflineWarning.textColor = NordicTheme.amberText
        encMnemonicOfflineWarning.isHidden = true

        configureSecureTextView(encMnemonicTextView)
        encMnemonicTextView.isEditable = false
        styleTextScrollView(encMnemonicScroll, height: 112)

        let mnemFoot = NSTextField(labelWithString: "Write down all 24 words in order (01 to 24). Entropy buffers are pinned in memory with mlock and wiped with memset_s.")
        mnemFoot.font = .systemFont(ofSize: 10.5, weight: .medium)
        mnemFoot.textColor = NordicTheme.amberText

        encMnemonicBox.addArrangedSubview(mnemHdr)
        encMnemonicBox.addArrangedSubview(encMnemonicOfflineWarning)
        encMnemonicBox.addArrangedSubview(encMnemonicScroll)
        encMnemonicBox.addArrangedSubview(mnemFoot)
        mnemHdr.widthAnchor.constraint(equalTo: encMnemonicBox.widthAnchor).isActive = true
        encMnemonicOfflineWarning.widthAnchor.constraint(equalTo: encMnemonicBox.widthAnchor).isActive = true
        encMnemonicScroll.widthAnchor.constraint(equalTo: encMnemonicBox.widthAnchor).isActive = true
        encMnemonicBox.isHidden = true

        let passHint = NSTextField(labelWithString: "Symmetric scrypt KDF via isolated PTY (echo disabled). 24-word BIP-39 provides 256 bits of CSPRNG entropy.")
        passHint.font = .systemFont(ofSize: 11)
        passHint.textColor = NordicTheme.inkMuted

        encStrengthMeter.isHidden = true

        encPassphraseSection.addArrangedSubview(passHdr)
        encPassphraseSection.addArrangedSubview(passRow)
        encPassphraseSection.addArrangedSubview(encPassMismatchLabel)
        encPassphraseSection.addArrangedSubview(encStrengthMeter)
        encPassphraseSection.addArrangedSubview(encMnemonicBox)
        encPassphraseSection.addArrangedSubview(passHint)
        passHdr.widthAnchor.constraint(equalTo: encPassphraseSection.widthAnchor).isActive = true
        passRow.widthAnchor.constraint(equalTo: encPassphraseSection.widthAnchor).isActive = true
        encStrengthMeter.widthAnchor.constraint(equalTo: encPassphraseSection.widthAnchor).isActive = true
        encMnemonicBox.widthAnchor.constraint(equalTo: encPassphraseSection.widthAnchor).isActive = true
        encPassphraseSection.isHidden = true
        credCard.addFullWidth(encPassphraseSection)

        // Live / Verified Cryptographic Methods Telemetry Box
        credCard.addFullWidth(encCipherBox)

        let ctaRow = NSStackView(views: [makeFlexSpacer(), encPrimaryBtn])
        ctaRow.orientation = .horizontal
        ctaRow.distribution = .fill
        credCard.addFullWidth(ctaRow)
        addFullWidth(credCard, to: stack)

        return stack
    }

    // MARK: - Page 2: Decrypt (With Automatic Cipher Inspection)

    private func buildDecryptPage() -> NSView {
        let stack = makePageStack()
        addFullWidth(
            makePageHeader(
                title: "Decrypt Archive",
                subtitle: "Inspects cipher stanzas automatically and streams plaintext straight to RAM.",
                badge: "No SSD Trace"
            ),
            to: stack
        )

        let mainCard = NordicCard(
            padding: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16),
            spacing: 11
        )
        mainCard.addFullWidth(decDestinationToggle)
        mainCard.addFullWidth(decDropWell)

        // Detected Cipher Box (hidden until an .age file is selected/dropped)
        decCipherBox.isHidden = true
        mainCard.addFullWidth(decCipherBox)

        // Optional File Output Row
        decOutputSection.orientation = .vertical
        decOutputSection.alignment = .leading
        decOutputSection.spacing = 5
        decOutputField.target = self
        decOutputField.action = #selector(decryptOutputEdited)
        let decOutBox = NordicFieldBox(field: decOutputField, placeholder: "Decrypted output file path", monospaced: true)
        let decSaveBtn = NordicButton(title: "Save As…", symbolName: "folder", style: .secondary) { [weak self] in
            self?.chooseDecryptOutput()
        }
        let outSec = makeFieldWithButtonSection(label: "DECRYPTED OUTPUT FILE", fieldBox: decOutBox, button: decSaveBtn)
        decOutputSection.addArrangedSubview(outSec)
        outSec.widthAnchor.constraint(equalTo: decOutputSection.widthAnchor).isActive = true
        decOutputSection.isHidden = true
        mainCard.addFullWidth(decOutputSection)

        let div = NordicSurfaceView(fillColor: NordicTheme.divider)
        div.heightAnchor.constraint(equalToConstant: 1).isActive = true
        mainCard.addFullWidth(div)

        // Method + Credential (Defaults to Identity Key File; auto-switches on inspect!)
        mainCard.addFullWidth(decMethodToggle)

        decIdentitySection.orientation = .horizontal
        decIdentitySection.alignment = .centerY
        decIdentitySection.distribution = .fill
        decIdentitySection.spacing = 10
        let idBox = NordicFieldBox(field: decIdentityField, placeholder: "Path to secret key file (AGE-SECRET-KEY-PQ-1… or classic)", monospaced: true)
        let idBrowseBtn = NordicButton(title: "Browse…", symbolName: "key", style: .secondary) { [weak self] in
            self?.chooseIdentityFile()
        }
        decIdentitySection.addArrangedSubview(idBox)
        decIdentitySection.addArrangedSubview(idBrowseBtn)
        mainCard.addFullWidth(decIdentitySection)

        decPassphraseSection.orientation = .horizontal
        decPassphraseSection.alignment = .centerY
        decPassphraseSection.distribution = .fill
        decPassphraseSection.spacing = 10
        let decPassBox = NordicFieldBox(field: decPassphraseField, placeholder: "Enter passphrase to unlock…")
        decPassphraseSection.addArrangedSubview(decPassBox)
        decPassphraseSection.isHidden = true
        mainCard.addFullWidth(decPassphraseSection)

        let decActionRow = NSStackView(views: [makeFlexSpacer(), decPrimaryBtn])
        decActionRow.orientation = .horizontal
        decActionRow.distribution = .fill
        mainCard.addFullWidth(decActionRow)
        addFullWidth(mainCard, to: stack)

        // Ephemeral 60s RAM Readout Card
        decCountdownLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        decCountdownLabel.textColor = NordicTheme.amberText
        decCountdownLabel.translatesAutoresizingMaskIntoConstraints = false
        decCountdownPill.addSubview(decCountdownLabel)
        decCountdownPill.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            decCountdownPill.heightAnchor.constraint(equalToConstant: 24),
            decCountdownLabel.leadingAnchor.constraint(equalTo: decCountdownPill.leadingAnchor, constant: 10),
            decCountdownLabel.trailingAnchor.constraint(equalTo: decCountdownPill.trailingAnchor, constant: -10),
            decCountdownLabel.centerYAnchor.constraint(equalTo: decCountdownPill.centerYAnchor)
        ])

        decSaveChangesBtn.isHidden = true
        decCancelEditBtn.isHidden = true
        let previewHdr = NSStackView(views: [decCountdownPill, makeFlexSpacer(), decEditBtn, decSaveChangesBtn, decCancelEditBtn, decClearNowBtn])
        previewHdr.orientation = .horizontal
        previewHdr.alignment = .centerY
        previewHdr.distribution = .fill
        previewHdr.spacing = 6
        decPreviewCard.addFullWidth(previewHdr)

        configureSecureTextView(decPreviewTextView)
        decPreviewTextView.isEditable = false
        styleTextScrollView(decPreviewScroll, height: 105)
        decPreviewCard.addFullWidth(decPreviewScroll)
        decPreviewCard.isHidden = true
        addFullWidth(decPreviewCard, to: stack)

        return stack
    }

    // MARK: - Page 3: Keychain (Post-Quantum Default)

    private func buildKeychainPage() -> NSView {
        let stack = makePageStack()
        addFullWidth(
            makePageHeader(
                title: "Identity Keychain",
                subtitle: "Generates Post-Quantum Hybrid (ML-KEM-768 + X25519) keys by default.",
                badge: "chmod 0600"
            ),
            to: stack
        )

        // Generate Card
        let genCard = NordicCard(spacing: 11)
        let genTitle = NSTextField(labelWithString: "Generate New Identity Keypair")
        genTitle.font = .systemFont(ofSize: 13.5, weight: .bold)
        genTitle.textColor = NordicTheme.inkPrimary
        let genDesc = NSTextField(wrappingLabelWithString: "Recommended: 'Create Protected PQ Keypair…' saves a cleartext public key (for encrypting anytime) and a passphrase-encrypted private key into one folder—with zero plaintext private key left on disk.")
        genDesc.font = .systemFont(ofSize: 12)
        genDesc.textColor = NordicTheme.inkMuted
        genCard.addFullWidth(genTitle)
        genCard.addFullWidth(genDesc)
        genCard.addFullWidth(keyAlgorithmToggle)

        useGeneratedInEncryptBtn.isHidden = true
        let genBtnRow = NSStackView(views: [createProtectedKeyBtn, generateKeyBtn, useGeneratedInEncryptBtn, makeFlexSpacer()])
        genBtnRow.orientation = .horizontal
        genBtnRow.distribution = .fill
        genBtnRow.spacing = 10
        genCard.addFullWidth(genBtnRow)

        generatedKeyInfoLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        generatedKeyInfoLabel.textColor = NordicTheme.successText
        generatedKeyInfoLabel.isHidden = true
        genCard.addFullWidth(generatedKeyInfoLabel)

        generatedPubKeyField.isEditable = false
        let genPubBox = NordicFieldBox(field: generatedPubKeyField, placeholder: "Generated public key (age1pq1…) will appear here", monospaced: true)
        let genPubRow = NSStackView(views: [genPubBox, copyGeneratedBtn, saveGeneratedPubBtn])
        genPubRow.orientation = .horizontal
        genPubRow.alignment = .centerY
        genPubRow.distribution = .fill
        genPubRow.spacing = 8
        genCard.addFullWidth(genPubRow)
        addFullWidth(genCard, to: stack)

        // Inspect Card
        let inspCard = NordicCard(spacing: 11)
        let inspTitle = NSTextField(labelWithString: "Inspect Existing Identity File")
        inspTitle.font = .systemFont(ofSize: 13.5, weight: .bold)
        inspTitle.textColor = NordicTheme.inkPrimary
        let inspDesc = NSTextField(wrappingLabelWithString: "Derive the public recipient key and detect whether an identity file uses Post-Quantum ML-KEM-768 + X25519 or Legacy X25519.")
        inspDesc.font = .systemFont(ofSize: 12)
        inspDesc.textColor = NordicTheme.inkMuted
        inspCard.addFullWidth(inspTitle)
        inspCard.addFullWidth(inspDesc)

        let inspBtnRow = NSStackView(views: [inspectKeyBtn, locateKeygenBtn, makeFlexSpacer()])
        inspBtnRow.orientation = .horizontal
        inspBtnRow.distribution = .fill
        inspBtnRow.spacing = 10
        inspCard.addFullWidth(inspBtnRow)

        inspectedKeyInfoLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        inspectedKeyInfoLabel.textColor = NordicTheme.inkSecondary
        inspectedKeyInfoLabel.isHidden = true
        inspCard.addFullWidth(inspectedKeyInfoLabel)

        inspectedPubKeyField.isEditable = false
        let inspPubBox = NordicFieldBox(field: inspectedPubKeyField, placeholder: "Derived public key (age1pq1… / age1…) will appear here", monospaced: true)
        let inspPubRow = NSStackView(views: [inspPubBox, copyInspectedBtn, saveInspectedPubBtn])
        inspPubRow.orientation = .horizontal
        inspPubRow.alignment = .centerY
        inspPubRow.distribution = .fill
        inspPubRow.spacing = 8
        inspCard.addFullWidth(inspPubRow)
        addFullWidth(inspCard, to: stack)

        return stack
    }

    // MARK: - Wiring & Callbacks

    private func wireCallbacks() {
        encDropWell.onFileSelected = { [weak self] path in
            self?.setEncryptInput(path)
        }
        decDropWell.onFileSelected = { [weak self] path in
            self?.setDecryptInput(path)
        }

        encSourceToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            let isText = (idx == 1)
            self.encFileSection.isHidden = isText
            self.encTextSection.isHidden = !isText
            self.updateEncryptButtonTitle()
            if isText {
                if self.encOutputField.stringValue.isEmpty {
                    let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
                    let ext = self.encArmorToggle.selectedIndex == 1 ? "secret.txt.age.asc" : "secret.txt.age"
                    self.encOutputField.stringValue = (desktop as NSString).appendingPathComponent(ext)
                    self.encConfirmedOverwritePath = nil
                }
                self.view.window?.makeFirstResponder(self.encPlaintextView)
            } else {
                self.clearEncryptText()
            }
            self.refreshPlannedEncryptCipherBox()
        }

        encArmorToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            let armored = (idx == 1)
            let cur = self.encOutputField.stringValue
            if !cur.isEmpty {
                if armored && cur.hasSuffix(".age") {
                    self.encOutputField.stringValue = cur + ".asc"
                    self.encConfirmedOverwritePath = nil
                } else if !armored && cur.hasSuffix(".age.asc") {
                    self.encOutputField.stringValue = String(cur.dropLast(4))
                    self.encConfirmedOverwritePath = nil
                }
            }
            self.refreshPlannedEncryptCipherBox()
        }

        encMethodToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            let isKeyMode = (idx == 0)
            self.encPublicKeySection.isHidden = !isKeyMode
            self.encPassphraseSection.isHidden = isKeyMode
            if isKeyMode {
                self.clearGeneratedMnemonicDisplay(clearFieldsToo: true)
            }
            self.updateEncryptButtonTitle()
            self.refreshPassphraseMatchState()
            self.refreshPlannedEncryptCipherBox()
        }

        decDestinationToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            let ramOnly = (idx == 0)
            self.decOutputSection.isHidden = ramOnly
            self.decPrimaryBtn.title = ramOnly ? "Unlock in RAM" : "Decrypt to File"
            if !ramOnly {
                self.clearDecryptedPreview()
            }
        }

        decMethodToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            let isIdentity = (idx == 0)
            self.decIdentitySection.isHidden = !isIdentity
            self.decPassphraseSection.isHidden = isIdentity
        }

        keyAlgorithmToggle.onSelectionChanged = { [weak self] idx in
            guard let self else { return }
            self.createProtectedKeyBtn.title = (idx == 0) ? "Create Protected PQ Keypair…" : "Create Protected Classic Keypair…"
        }
    }

    private func updateEncryptButtonTitle() {
        let isText = encSourceToggle.selectedIndex == 1
        let isKeyMode = encMethodToggle.selectedIndex == 0
        if isKeyMode {
            encPrimaryBtn.title = isText ? "Encrypt Text (PQ / Key)" : "Encrypt File (PQ / Key)"
        } else {
            encPrimaryBtn.title = isText ? "Encrypt Text (scrypt)" : "Encrypt File (scrypt)"
        }
    }

    private func refreshPlannedEncryptCipherBox() {
        let isPassphrase = encMethodToggle.selectedIndex == 1
        let recipients = encRecipientsTextView.string.components(separatedBy: .newlines)
        let rf = encRecipientsFileField.stringValue.isEmpty ? nil : encRecipientsFileField.stringValue
        let armor = encArmorToggle.selectedIndex == 1
        let report = AgeRunner.describePlannedEncryption(
            isPassphrase: isPassphrase,
            recipients: recipients,
            recipientsFile: rf,
            armor: armor
        )
        encCipherBox.update(sectionTitle: "ACTIVE CRYPTOGRAPHY (PRE-ENCRYPT)", report: report)
    }

    func navigateToPage(_ index: Int) {
        selectPage(index)
    }

    private func selectPage(_ index: Int) {
        activePageIndex = index
        for (idx, btn) in navButtons.enumerated() {
            btn.isSelected = (idx == index)
        }
        for (idx, page) in pages.enumerated() {
            page.isHidden = (idx != index)
        }
        if index != 1 {
            clearDecryptedPreview()
        }
        if index != 0 {
            clearEncryptText()
            clearGeneratedMnemonicDisplay(clearFieldsToo: true)
        }
        clearStatus()
    }

    // MARK: - Section Builders

    private func makePageStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func addFullWidth(_ child: NSView, to stack: NSStackView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makePageHeader(title: String, subtitle: String, badge: String) -> NSView {
        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 18, weight: .bold)
        titleLbl.textColor = NordicTheme.inkPrimary

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.font = .systemFont(ofSize: 12, weight: .regular)
        subLbl.textColor = NordicTheme.inkMuted

        let left = NSStackView(views: [titleLbl, subLbl])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 2

        let pill = NordicSurfaceView(
            fillColor: NordicTheme.cobaltSoftBg,
            borderColor: NordicTheme.cobaltSoftBorder,
            cornerRadius: 12
        )
        let pillLbl = NSTextField(labelWithString: badge)
        pillLbl.font = .systemFont(ofSize: 11, weight: .semibold)
        pillLbl.textColor = NordicTheme.cobaltHover
        pillLbl.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pillLbl)
        pill.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 24),
            pillLbl.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            pillLbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            pillLbl.centerYAnchor.constraint(equalTo: pill.centerYAnchor)
        ])

        let row = NSStackView(views: [left, makeFlexSpacer(), pill])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        return row
    }

    private func makeFlexSpacer() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    private func makeSectionLabel(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 10.5, weight: .bold)
        lbl.textColor = NordicTheme.inkMuted
        return lbl
    }

    private func makeFieldWithButtonSection(label: String, fieldBox: NordicFieldBox, button: NordicButton) -> NSView {
        let sec = NSStackView()
        sec.orientation = .vertical
        sec.alignment = .leading
        sec.spacing = 5
        let row = NSStackView(views: [fieldBox, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 10
        sec.addArrangedSubview(makeSectionLabel(label))
        sec.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: sec.widthAnchor).isActive = true
        return sec
    }

    private func configureSecureTextView(_ textView: NSTextView) {
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        if #available(macOS 14.0, *) {
            textView.inlinePredictionType = .no
        }
        textView.drawsBackground = true
        textView.backgroundColor = NordicTheme.wellBg
        textView.textColor = NordicTheme.inkPrimary
        textView.insertionPointColor = NordicTheme.cobalt
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
    }

    private func styleTextScrollView(_ scroll: NSScrollView, height: CGFloat) {
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NordicTheme.wellBg
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = NordicTheme.wellBorder.cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    // MARK: - Encryption Operations

    private func chooseEncryptInput() {
        if let url = openFilePanel(title: "Choose File to Encrypt") {
            setEncryptInput(url.path)
        }
    }

    private func setEncryptInput(_ path: String) {
        encDropWell.pathField.stringValue = path
        let suffix = encArmorToggle.selectedIndex == 1 ? ".age.asc" : ".age"
        encOutputField.stringValue = path + suffix
        encConfirmedOverwritePath = nil
        refreshPlannedEncryptCipherBox()
        clearStatus()
    }

    private func chooseEncryptOutput() {
        let defaultExt = encArmorToggle.selectedIndex == 1 ? "encrypted.age.asc" : "encrypted.age"
        let suggested = encOutputField.stringValue.isEmpty ? defaultExt : (encOutputField.stringValue as NSString).lastPathComponent
        if let url = saveFilePanel(title: "Save Encrypted File", defaultName: suggested) {
            encOutputField.stringValue = url.path
            encConfirmedOverwritePath = AgeRunner.standardizeAbsolutePath(url.path)
        }
    }

    @objc private func encryptOutputEdited() {
        if AgeRunner.standardizeAbsolutePath(encOutputField.stringValue) != encConfirmedOverwritePath {
            encConfirmedOverwritePath = nil
        }
    }

    @objc private func recipientsFileEdited() {
        refreshPlannedEncryptCipherBox()
    }

    private func chooseRecipientsFile() {
        if let url = openFilePanel(title: "Choose PQ Identity (key.txt) or Recipients File") {
            encRecipientsFileField.stringValue = url.path
            refreshPlannedEncryptCipherBox()
        }
    }

    private func quickCreatePQKeyForEncryption() {
        guard let keygenPath = binaries.ageKeygen else {
            showError(AgeError.binaryNotFound("age-keygen").localizedDescription)
            return
        }
        guard let url = saveFilePanel(title: "Create Post-Quantum Identity Key (0600)", defaultName: "pq-key.txt") else {
            return
        }

        isBusy = true
        clearStatus()
        let path = url.path

        Task { @MainActor in
            do {
                let pub = try await AgeRunner.generateKeypair(
                    keygenPath: keygenPath,
                    outputPath: path,
                    algorithm: .postQuantumHybrid,
                    allowOverwrite: true
                )
                lastGeneratedKeyFilePath = path
                generatedPubKeyField.stringValue = pub
                generatedKeyInfoLabel.stringValue = "● Post-Quantum Hybrid (ML-KEM-768 + X25519) · 0600 · \(path)"
                generatedKeyInfoLabel.isHidden = false
                useGeneratedInEncryptBtn.isHidden = false
                applyKeyFileToEncryptAndDecrypt(path)
                showSuccess("Created Post-Quantum keypair (0600) and selected it for encryption.")
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    private func applyKeyFileToEncryptAndDecrypt(_ path: String) {
        encRecipientsFileField.stringValue = path
        decIdentityField.stringValue = path
        encMethodToggle.selectedIndex = 0
        encPublicKeySection.isHidden = false
        encPassphraseSection.isHidden = true
        updateEncryptButtonTitle()
        refreshPlannedEncryptCipherBox()
        if activePageIndex == 2 {
            selectPage(0)
            showSuccess("Selected \(path) for encryption & decryption.")
        }
    }

    private func pasteIntoEncryptText() {
        view.window?.makeFirstResponder(encPlaintextView)
        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
            encPlaintextView.insertText(str, replacementRange: encPlaintextView.selectedRange())
        }
    }

    private func generateBIP39PassphraseTapped() {
        do {
            let indices = try BIP39Generator.generate24WordIndices()
            presentGeneratedBIP39(
                indices: indices,
                displayOnly: encNoClipboardCheck.state == .on,
                sourceLabel: "OS CSPRNG (mlock 256-bit)"
            )
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func diceRollBIP39Tapped() {
        final class DiceRollDelegate: NSObject, NSTextFieldDelegate {
            let statusLabel: NSTextField
            let okButton: NSButton
            init(statusLabel: NSTextField, okButton: NSButton) {
                self.statusLabel = statusLabel
                self.okButton = okButton
            }
            func controlTextDidChange(_ obj: Notification) {
                guard let field = obj.object as? NSTextField else { return }
                let stats = BIP39Generator.diceRollStats(for: field.stringValue)
                if stats.invalidCount > 0 {
                    statusLabel.textColor = NordicTheme.dangerText
                    statusLabel.stringValue = "Invalid character detected. Use only digits 1 to 6 (spaces ignored)."
                    okButton.isEnabled = false
                } else if stats.validRolls < BIP39Generator.minimumDiceRolls {
                    statusLabel.textColor = NordicTheme.amberText
                    statusLabel.stringValue = "\(stats.validRolls) / \(BIP39Generator.minimumDiceRolls) rolls (\(Int(stats.estimatedBits)) bits) · Keep rolling"
                    okButton.isEnabled = false
                } else {
                    statusLabel.textColor = NordicTheme.successText
                    statusLabel.stringValue = "● \(stats.validRolls) rolls (\(Int(stats.estimatedBits)) bits) · Ready for 256-bit BIP-39"
                    okButton.isEnabled = true
                }
            }
        }

        let activeIfaces = AgeRunner.activeNetworkInterfaces()
        let alert = NSAlert()
        alert.messageText = "Generate 24-Word BIP-39 from Physical Dice"
        alert.informativeText = "Roll a six-sided die at least 99 times and enter the digits (1 to 6). Pure dice mode uses SHA-256(rolls) for deterministic offline verification; mixed mode hashes your rolls together with Apple's OS CSPRNG."
        alert.alertStyle = .informational
        let okBtn = alert.addButton(withTitle: "Generate 24 Words")
        okBtn.isEnabled = false
        alert.addButton(withTitle: "Cancel")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 158))

        let netLabel = NSTextField(wrappingLabelWithString: activeIfaces.isEmpty
            ? "● Offline: no active network interfaces detected."
            : "▲ Network active (\(activeIfaces.joined(separator: ", "))): disconnect Wi-Fi before generating a high-value seed.")
        netLabel.frame = NSRect(x: 0, y: 124, width: 420, height: 32)
        netLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        netLabel.textColor = activeIfaces.isEmpty ? NordicTheme.successText : NordicTheme.amberText
        container.addSubview(netLabel)

        let rollsField = NSTextField(frame: NSRect(x: 0, y: 74, width: 420, height: 44))
        rollsField.placeholderString = "Enter 99+ digits 1 to 6 (e.g. 426153 162435…)"
        rollsField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        rollsField.usesSingleLineMode = false
        rollsField.lineBreakMode = .byCharWrapping
        container.addSubview(rollsField)

        let statusLabel = NSTextField(labelWithString: "0 / \(BIP39Generator.minimumDiceRolls) rolls (0 bits) · Roll at least 99 times")
        statusLabel.frame = NSRect(x: 0, y: 50, width: 420, height: 18)
        statusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.textColor = NordicTheme.inkMuted
        container.addSubview(statusLabel)

        let mixCheck = NSButton(checkboxWithTitle: "Mix with OS CSPRNG (uncheck for pure deterministic dice)", target: nil, action: nil)
        mixCheck.frame = NSRect(x: 0, y: 24, width: 420, height: 20)
        mixCheck.font = .systemFont(ofSize: 11.5)
        mixCheck.state = .on
        container.addSubview(mixCheck)

        let displayOnlyCheck = NSButton(checkboxWithTitle: "Display only (disable clipboard copy)", target: nil, action: nil)
        displayOnlyCheck.frame = NSRect(x: 0, y: 2, width: 420, height: 20)
        displayOnlyCheck.font = .systemFont(ofSize: 11.5)
        displayOnlyCheck.state = .on
        container.addSubview(displayOnlyCheck)

        let delegate = DiceRollDelegate(statusLabel: statusLabel, okButton: okBtn)
        rollsField.delegate = delegate
        alert.accessoryView = container
        alert.window.initialFirstResponder = rollsField

        guard alert.runModal() == .alertFirstButtonReturn else {
            rollsField.stringValue = ""
            return
        }

        let rawRolls = rollsField.stringValue
        rollsField.stringValue = ""
        let mixOS = (mixCheck.state == .on)
        let displayOnly = (displayOnlyCheck.state == .on)

        do {
            let indices = try BIP39Generator.generate24WordIndicesFromDice(rolls: rawRolls, mixWithOSRandom: mixOS)
            let label = mixOS ? "Dice + OS CSPRNG (256-bit)" : "Pure Dice SHA-256 (deterministic)"
            presentGeneratedBIP39(indices: indices, displayOnly: displayOnly, sourceLabel: label)
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func presentGeneratedBIP39(indices: [Int], displayOnly: Bool, sourceLabel: String) {
        let phrase = BIP39Generator.joinPhrase(indices: indices)
        encPassphraseField.stringValue = phrase
        encConfirmPassphraseField.stringValue = phrase
        encPassphraseIsGeneratedBIP39 = true
        encMnemonicIndices = indices
        encNoClipboardCheck.state = displayOnly ? .on : .off
        encCopyMnemonicBtn.isHidden = displayOnly
        refreshPassphraseStrengthMeter()
        refreshPassphraseMatchState()

        let activeIfaces = AgeRunner.activeNetworkInterfaces()
        if activeIfaces.isEmpty {
            encMnemonicOfflineWarning.isHidden = true
            encMnemonicOfflineWarning.stringValue = ""
        } else {
            encMnemonicOfflineWarning.stringValue = "▲ Network active (\(activeIfaces.joined(separator: ", "))) · Disconnect Wi-Fi before generating a high-value seed."
            encMnemonicOfflineWarning.isHidden = false
        }

        encMnemonicTimer?.invalidate()
        encMnemonicTextView.string = BIP39Generator.formatWalletGrid(indices: indices)
        encMnemonicBox.isHidden = false
        encMnemonicRemainingSeconds = 90
        encMnemonicTimerLabel.stringValue = "⏱ \(sourceLabel) · Auto-hides in \(encMnemonicRemainingSeconds)s"

        encMnemonicTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.encMnemonicRemainingSeconds -= 1
            if self.encMnemonicRemainingSeconds <= 0 {
                self.clearGeneratedMnemonicDisplay(clearFieldsToo: false)
                self.showSuccess("24-word recovery display hidden (passphrase remains armed for encryption).")
            } else {
                self.encMnemonicTimerLabel.stringValue = "⏱ \(sourceLabel) · Auto-hides in \(self.encMnemonicRemainingSeconds)s"
            }
        }
        let clipNote = displayOnly ? " Clipboard disabled (display only)." : ""
        showSuccess("Generated 24-word BIP-39 phrase via \(sourceLabel).\(clipNote) Record all 24 words before encrypting.")
    }

    @objc private func noClipboardToggled() {
        let disabled = (encNoClipboardCheck.state == .on)
        encCopyMnemonicBtn.isHidden = disabled
        if disabled {
            clearClipboardIfUnchanged()
        }
    }

    private func copyActiveMnemonicPhrase() {
        guard encNoClipboardCheck.state != .on, !encMnemonicIndices.isEmpty else { return }
        let phrase = BIP39Generator.joinPhrase(indices: encMnemonicIndices)
        let pb = NSPasteboard.general
        // Prevent Universal Clipboard syncing to other Apple devices and mark as concealed/transient
        // so compatible clipboard managers skip recording the passphrase (SALV-004).
        pb.prepareForNewContents(with: .currentHostOnly)
        pb.setString(phrase, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))

        let expectedCount = pb.changeCount
        sensitiveClipboardChangeCount = expectedCount
        sensitiveClipboardTimer?.invalidate()
        sensitiveClipboardTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: false) { [weak self] _ in
            self?.clearClipboardIfUnchanged()
        }

        showSuccess("Copied 24-word passphrase locally (concealed, Universal Clipboard disabled; auto-clears in 60s).")
    }

    func clearClipboardIfUnchanged() {
        sensitiveClipboardTimer?.invalidate()
        sensitiveClipboardTimer = nil
        if let expected = sensitiveClipboardChangeCount, NSPasteboard.general.changeCount == expected {
            NSPasteboard.general.clearContents()
        }
        sensitiveClipboardChangeCount = nil
    }

    func clearGeneratedMnemonicDisplay(clearFieldsToo: Bool) {
        encMnemonicTimer?.invalidate()
        encMnemonicTimer = nil
        encMnemonicRemainingSeconds = 0
        encMnemonicIndices.removeAll(keepingCapacity: false)
        encMnemonicTextView.string = ""
        encMnemonicTextView.textStorage?.setAttributedString(NSAttributedString(string: ""))
        encMnemonicTimerLabel.stringValue = ""
        encMnemonicOfflineWarning.stringValue = ""
        encMnemonicOfflineWarning.isHidden = true
        encMnemonicBox.isHidden = true
        if clearFieldsToo {
            encPassphraseField.stringValue = ""
            encConfirmPassphraseField.stringValue = ""
            encPassphraseIsGeneratedBIP39 = false
            refreshPassphraseStrengthMeter()
            refreshPassphraseMatchState()
        }
    }

    private func refreshPassphraseMatchState() {
        let pass = encPassphraseField.stringValue
        let confirm = encConfirmPassphraseField.stringValue
        let hasMismatch = !confirm.isEmpty && pass != confirm
        encConfirmPassBox?.setErrorHighlight(hasMismatch)
        encPassMismatchLabel.isHidden = !hasMismatch
        if !hasMismatch && bannerLabel.stringValue == "Passphrases do not match." {
            clearStatus()
        }
        updateControlStates()
    }

    private func refreshPassphraseStrengthMeter() {
        let current = encPassphraseField.stringValue
        if current.isEmpty {
            encStrengthMeter.reset()
            encStrengthMeter.isHidden = true
        } else {
            let assessment = PassphraseStrength.evaluate(current, isGeneratedBIP39: encPassphraseIsGeneratedBIP39)
            encStrengthMeter.update(assessment)
            encStrengthMeter.isHidden = false
        }
    }

    func clearEncryptText() {
        encPlaintextView.string = ""
        encPlaintextView.textStorage?.setAttributedString(NSAttributedString(string: ""))
    }

    private func isOverwriteApproved(for outputPath: String, confirmedPath: String?) -> Bool {
        guard let confirmedPath,
              let resolved = AgeRunner.standardizeAbsolutePath(outputPath) else {
            return false
        }
        return resolved == confirmedPath
    }

    private func encryptTapped() {
        let approved = isOverwriteApproved(for: encOutputField.stringValue, confirmedPath: encConfirmedOverwritePath)
        runEncrypt(allowOverwrite: approved, skipWeakPassphraseWarning: false)
    }

    private func runEncrypt(allowOverwrite: Bool, skipWeakPassphraseWarning: Bool = false) {
        guard let agePath = binaries.age else {
            showError(AgeError.binaryNotFound("age").localizedDescription)
            return
        }

        let isTextMode = encSourceToggle.selectedIndex == 1
        let isPassphrase = encMethodToggle.selectedIndex == 1
        let armor = encArmorToggle.selectedIndex == 1
        let pass = encPassphraseField.stringValue
        let confirm = encConfirmPassphraseField.stringValue
        if isPassphrase && pass != confirm {
            showError("Passphrases do not match.")
            return
        }

        if isPassphrase && !skipWeakPassphraseWarning && !pass.isEmpty {
            let assessment = PassphraseStrength.evaluate(pass, isGeneratedBIP39: encPassphraseIsGeneratedBIP39)
            if assessment.tier == .weak {
                let alert = NSAlert()
                alert.messageText = "Weak Passphrase Warning"
                alert.informativeText = "\(assessment.detail)\n\nA weak passphrase is the easiest part of an encrypted archive to attack offline and weakens the rest of SalvAge's cryptography."
                alert.alertStyle = .warning
                alert.addButton(withTitle: "Use 24-Word BIP-39 Instead")
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Encrypt Anyway")
                let choice = alert.runModal()
                if choice == .alertFirstButtonReturn {
                    generateBIP39PassphraseTapped()
                    return
                } else if choice != .alertThirdButtonReturn {
                    return
                }
            }
        }

        let inputPath = encDropWell.pathField.stringValue
        let plaintext = encPlaintextView.string
        let outputPath = encOutputField.stringValue
        let recipients = encRecipientsTextView.string.components(separatedBy: .newlines)
        let recipientsFile = encRecipientsFileField.stringValue.isEmpty ? nil : encRecipientsFileField.stringValue
        var encryptIdentityPassphrase: String?
        if !isPassphrase, let rf = recipientsFile, AgeRunner.isEncryptedIdentityFile(atPath: rf) {
            guard let idPass = promptPassphraseForEncryptedIdentity(keyPath: rf, actionLabel: "encrypt to its public key") else {
                return
            }
            encryptIdentityPassphrase = idPass
        }

        encPassphraseField.stringValue = ""
        encConfirmPassphraseField.stringValue = ""
        encPassphraseIsGeneratedBIP39 = false
        refreshPassphraseStrengthMeter()
        refreshPassphraseMatchState()
        clearGeneratedMnemonicDisplay(clearFieldsToo: false)

        isBusy = true
        clearStatus()

        Task { @MainActor in
            do {
                if isTextMode {
                    if isPassphrase {
                        try await AgeRunner.encryptTextWithPassphrase(
                            agePath: agePath,
                            plaintext: plaintext,
                            outputPath: outputPath,
                            passphrase: pass,
                            armor: armor,
                            allowOverwrite: allowOverwrite
                        )
                    } else {
                        try await AgeRunner.encryptTextWithRecipients(
                            agePath: agePath,
                            plaintext: plaintext,
                            outputPath: outputPath,
                            recipients: recipients,
                            recipientsFile: recipientsFile,
                            identityPassphrase: encryptIdentityPassphrase,
                            armor: armor,
                            allowOverwrite: allowOverwrite
                        )
                    }
                    clearEncryptText()
                } else {
                    if isPassphrase {
                        try await AgeRunner.encryptWithPassphrase(
                            agePath: agePath,
                            inputPath: inputPath,
                            outputPath: outputPath,
                            passphrase: pass,
                            armor: armor,
                            allowOverwrite: allowOverwrite
                        )
                    } else {
                        try await AgeRunner.encryptWithRecipients(
                            agePath: agePath,
                            inputPath: inputPath,
                            outputPath: outputPath,
                            recipients: recipients,
                            recipientsFile: recipientsFile,
                            identityPassphrase: encryptIdentityPassphrase,
                            armor: armor,
                            allowOverwrite: allowOverwrite
                        )
                    }
                }

                // Inspect the written .age file with `age-inspect` and display detected header metadata.
                if let detected = await AgeRunner.inspectEncryptedFile(atPath: outputPath, inspectBinary: binaries.ageInspect) {
                    encCipherBox.update(sectionTitle: "DETECTED HEADER METADATA (AGE-INSPECT)", report: detected)
                    showSuccess("Encrypted (\(detected.badgeTitle): \(detected.stanzaTypes.joined(separator: ", ")) + ChaCha20-Poly1305) → \(outputPath)")
                } else {
                    showSuccess("Encrypted to \(outputPath)")
                }
                encConfirmedOverwritePath = nil
            } catch AgeError.outputAlreadyExists(let path) {
                confirmOverwrite(path: path) {
                    self.encConfirmedOverwritePath = AgeRunner.standardizeAbsolutePath(path)
                    if isPassphrase {
                        self.showError("File exists. Re-enter passphrase and click Encrypt to overwrite '\((path as NSString).lastPathComponent)'.")
                    } else {
                        self.runEncrypt(allowOverwrite: true)
                    }
                }
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    // MARK: - Decryption & File Cipher Inspection

    private func chooseDecryptInput() {
        if let url = openFilePanel(title: "Choose Encrypted File") {
            setDecryptInput(url.path)
        }
    }

    private func setDecryptInput(_ path: String) {
        decDropWell.pathField.stringValue = path
        if path.hasSuffix(".age.asc") {
            decOutputField.stringValue = String(path.dropLast(8))
        } else if path.hasSuffix(".age") {
            decOutputField.stringValue = String(path.dropLast(4))
        } else {
            decOutputField.stringValue = path + ".decrypted"
        }
        decConfirmedOverwritePath = nil
        lastInspectedPath = nil
        lastInspectedReport = nil
        decCipherBox.isHidden = true
        clearStatus()

        decryptInspectEpoch &+= 1
        let epoch = decryptInspectEpoch
        let resolvedSelection = AgeRunner.standardizeAbsolutePath(path) ?? path

        Task { @MainActor in
            let report = await AgeRunner.inspectEncryptedFile(atPath: resolvedSelection, inspectBinary: binaries.ageInspect)
            // Discard stale inspection results if the user selected another file in the meantime.
            guard epoch == self.decryptInspectEpoch else { return }

            if let report {
                self.lastInspectedPath = resolvedSelection
                self.lastInspectedReport = report
                decCipherBox.update(sectionTitle: "DETECTED HEADER METADATA (AGE-INSPECT)", report: report)
                decCipherBox.isHidden = false

                // Automatically switch credential input to match detected stanza type.
                if report.stanzaTypes == ["scrypt"] {
                    decMethodToggle.selectedIndex = 1
                    decIdentitySection.isHidden = true
                    decPassphraseSection.isHidden = false
                } else {
                    decMethodToggle.selectedIndex = 0
                    decIdentitySection.isHidden = false
                    decPassphraseSection.isHidden = true
                }
            } else {
                decCipherBox.isHidden = true
            }
        }
    }

    private func chooseDecryptOutput() {
        let suggested = decOutputField.stringValue.isEmpty ? "decrypted" : (decOutputField.stringValue as NSString).lastPathComponent
        if let url = saveFilePanel(title: "Save Decrypted File", defaultName: suggested) {
            decOutputField.stringValue = url.path
            decConfirmedOverwritePath = AgeRunner.standardizeAbsolutePath(url.path)
        }
    }

    @objc private func decryptOutputEdited() {
        if AgeRunner.standardizeAbsolutePath(decOutputField.stringValue) != decConfirmedOverwritePath {
            decConfirmedOverwritePath = nil
        }
    }

    private func chooseIdentityFile() {
        if let url = openFilePanel(title: "Choose Identity (Key) File") {
            decIdentityField.stringValue = url.path
            if AgeRunner.isEncryptedIdentityFile(atPath: url.path) {
                showSuccess("Encrypted key file detected — SalvAge will prompt for its passphrase and unlock it in memory.")
            }
        }
    }

    private func promptPassphraseForEncryptedIdentity(keyPath: String, actionLabel: String) -> String? {
        let filename = (keyPath as NSString).lastPathComponent
        let alert = NSAlert()
        alert.messageText = "Unlock Encrypted Key File"
        alert.informativeText = "'\(filename)' is passphrase-encrypted. Enter its passphrase to \(actionLabel) in memory — no plaintext key is written to disk."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Cancel")

        let passField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        passField.placeholderString = "Key file passphrase"
        alert.accessoryView = passField
        alert.window.initialFirstResponder = passField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return nil
        }

        let entered = passField.stringValue
        passField.stringValue = ""
        guard !entered.isEmpty else {
            showError("Key file passphrase cannot be empty.")
            return nil
        }
        return entered
    }

    private func decryptTapped() {
        let approved = isOverwriteApproved(for: decOutputField.stringValue, confirmedPath: decConfirmedOverwritePath)
        runDecrypt(allowOverwrite: approved)
    }

    private func runDecrypt(allowOverwrite: Bool) {
        guard let agePath = binaries.age else {
            showError(AgeError.binaryNotFound("age").localizedDescription)
            return
        }

        let viewInMemory = decDestinationToggle.selectedIndex == 0
        let isPassphrase = decMethodToggle.selectedIndex == 1
        let pass = decPassphraseField.stringValue
        let identityPath = decIdentityField.stringValue
        let inputPath = decDropWell.pathField.stringValue
        let outputPath = decOutputField.stringValue
        let cachedReport = (AgeRunner.standardizeAbsolutePath(inputPath) == lastInspectedPath) ? lastInspectedReport : nil
        let identityIsEncrypted = !isPassphrase && AgeRunner.isEncryptedIdentityFile(atPath: identityPath)
        var identityPassphrase: String?
        if identityIsEncrypted {
            guard let entered = promptPassphraseForEncryptedIdentity(keyPath: identityPath, actionLabel: "decrypt with it") else {
                return
            }
            identityPassphrase = entered
        }

        decPassphraseField.stringValue = ""
        clearDecryptedPreview()
        let previewEpoch = decryptPreviewEpoch

        isBusy = true
        clearStatus()

        Task { @MainActor in
            do {
                if viewInMemory {
                    let plaintext: String
                    if isPassphrase {
                        plaintext = try await AgeRunner.decryptToMemoryWithPassphrase(
                            agePath: agePath,
                            inputPath: inputPath,
                            passphrase: pass
                        )
                    } else {
                        plaintext = try await AgeRunner.decryptToMemoryWithIdentity(
                            agePath: agePath,
                            inputPath: inputPath,
                            identityPath: identityPath,
                            identityPassphrase: identityPassphrase
                        )
                    }
                    // Do not repopulate preview if the user navigated away or wiped while decrypting.
                    guard previewEpoch == self.decryptPreviewEpoch, self.activePageIndex == 1 else {
                        isBusy = false
                        return
                    }
                    let resolvedSource = AgeRunner.standardizeAbsolutePath(inputPath) ?? inputPath
                    let resolvedIdentity = isPassphrase ? nil : (AgeRunner.standardizeAbsolutePath(identityPath) ?? identityPath)
                    let session = RAMPreviewSession(
                        sourceFilePath: resolvedSource,
                        isArmored: cachedReport?.isArmored ?? inputPath.hasSuffix(".asc"),
                        stanzaCount: cachedReport?.stanzaCount ?? 1,
                        unlockedWithPassphrase: isPassphrase,
                        identityKeyPath: resolvedIdentity,
                        identityIsEncrypted: identityIsEncrypted,
                        passphraseDigest: isPassphrase ? EphemeralPassphraseDigest(passphrase: pass) : nil
                    )
                    showDecryptedPreview(plaintext, session: session)
                    let methodNote = cachedReport.map { " [\($0.badgeTitle): \($0.stanzaTypes.joined(separator: ", "))]" } ?? ""
                    showSuccess("Unlocked in RAM preview — nothing written to disk. Click Edit to modify and re-encrypt.\(methodNote)")
                } else {
                    let finalPath: String
                    if isPassphrase {
                        finalPath = try await AgeRunner.decryptWithPassphrase(
                            agePath: agePath,
                            inputPath: inputPath,
                            outputPath: outputPath,
                            passphrase: pass,
                            allowOverwrite: allowOverwrite
                        )
                    } else {
                        finalPath = try await AgeRunner.decryptWithIdentity(
                            agePath: agePath,
                            inputPath: inputPath,
                            outputPath: outputPath,
                            identityPath: identityPath,
                            identityPassphrase: identityPassphrase,
                            allowOverwrite: allowOverwrite
                        )
                    }
                    decOutputField.stringValue = finalPath
                    decConfirmedOverwritePath = nil
                    showSuccess("Decrypted (mode 0600) to \(finalPath)")
                }
            } catch AgeError.outputAlreadyExists(let path) {
                decOutputField.stringValue = path
                confirmOverwrite(path: path) {
                    self.decConfirmedOverwritePath = AgeRunner.standardizeAbsolutePath(path)
                    if isPassphrase {
                        self.showError("File exists. Re-enter passphrase and click Decrypt to File to overwrite '\((path as NSString).lastPathComponent)'.")
                    } else {
                        self.runDecrypt(allowOverwrite: true)
                    }
                }
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    private func showDecryptedPreview(_ text: String, session: RAMPreviewSession) {
        decClearTimer?.invalidate()
        ramSession?.passphraseDigest?.wipe()
        ramSession = session
        originalRAMPreviewText = text
        isEditingRAMPreview = false
        decPreviewTextView.isEditable = false
        decPreviewTextView.string = text
        decEditBtn.isHidden = false
        decSaveChangesBtn.isHidden = true
        decCancelEditBtn.isHidden = true
        decPreviewCard.isHidden = false
        decRemainingSeconds = 60
        decCountdownLabel.stringValue = "⏱ Preview auto-clears in \(decRemainingSeconds)s"

        decClearTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.decRemainingSeconds -= 1
            if self.decRemainingSeconds <= 0 {
                let wasEditing = self.isEditingRAMPreview
                self.clearDecryptedPreview()
                self.showSuccess(wasEditing
                    ? "RAM editor auto-cleared after inactivity (unsaved edits discarded)."
                    : "Decrypted preview auto-cleared after 60s.")
            } else if self.isEditingRAMPreview {
                self.decCountdownLabel.stringValue = "⏱ Editing in RAM · Auto-clears in \(self.decRemainingSeconds)s idle"
            } else {
                self.decCountdownLabel.stringValue = "⏱ Preview auto-clears in \(self.decRemainingSeconds)s"
            }
        }
    }

    func clearDecryptedPreview() {
        decryptPreviewEpoch &+= 1
        decClearTimer?.invalidate()
        decClearTimer = nil
        decRemainingSeconds = 0
        ramSession?.passphraseDigest?.wipe()
        ramSession = nil
        originalRAMPreviewText = ""
        isEditingRAMPreview = false
        decPreviewTextView.isEditable = false
        decPreviewTextView.string = ""
        decPreviewTextView.textStorage?.setAttributedString(NSAttributedString(string: ""))
        decEditBtn.isHidden = false
        decSaveChangesBtn.isHidden = true
        decCancelEditBtn.isHidden = true
        decCountdownLabel.stringValue = ""
        decPreviewCard.isHidden = true
    }

    private func enterRAMPreviewEditMode() {
        guard ramSession != nil, !isBusy else { return }
        isEditingRAMPreview = true
        decPreviewTextView.isEditable = true
        decEditBtn.isHidden = true
        decSaveChangesBtn.isHidden = false
        decCancelEditBtn.isHidden = false
        decRemainingSeconds = 180
        decCountdownLabel.stringValue = "⏱ Editing in RAM · Auto-clears in \(decRemainingSeconds)s idle"
        view.window?.makeFirstResponder(decPreviewTextView)
    }

    private func discardRAMPreviewEdits() {
        guard !isBusy else { return }
        decPreviewTextView.string = originalRAMPreviewText
        isEditingRAMPreview = false
        decPreviewTextView.isEditable = false
        decEditBtn.isHidden = false
        decSaveChangesBtn.isHidden = true
        decCancelEditBtn.isHidden = true
        decRemainingSeconds = 60
        decCountdownLabel.stringValue = "⏱ Preview auto-clears in \(decRemainingSeconds)s"
    }

    private func saveEditedRAMPreviewTapped() {
        guard let session = ramSession, !isBusy else { return }
        let updatedText = decPreviewTextView.string

        if !session.unlockedWithPassphrase {
            if session.stanzaCount > 1 {
                let alert = NSAlert()
                alert.messageText = "Multi-Recipient File Warning"
                alert.informativeText = "This file was originally encrypted for \(session.stanzaCount) recipients. Re-encrypting with your identity key file will replace the recipient list with only your key.\n\nProceed with re-encrypting '\((session.sourceFilePath as NSString).lastPathComponent)'?"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "Re-Encrypt with My Key")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else {
                    decRemainingSeconds = 180
                    return
                }
            }
            var idPass: String?
            if session.identityIsEncrypted, let keyPath = session.identityKeyPath {
                guard let entered = promptPassphraseForEncryptedIdentity(keyPath: keyPath, actionLabel: "re-encrypt in place") else {
                    decRemainingSeconds = 180
                    return
                }
                idPass = entered
            }
            performSaveEditedRAM(session: session, updatedText: updatedText, passphrase: idPass)
        } else {
            promptReenterPassphraseForSave(session: session, updatedText: updatedText)
        }
    }

    private func promptReenterPassphraseForSave(session: RAMPreviewSession, updatedText: String) {
        let filename = (session.sourceFilePath as NSString).lastPathComponent
        let alert = NSAlert()
        alert.messageText = "Re-enter Passphrase to Save"
        alert.informativeText = "SalvAge does not retain your passphrase in memory. Re-enter the passphrase to atomically re-encrypt '\(filename)' in place."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save & Re-Encrypt")
        alert.addButton(withTitle: "Cancel")

        let passField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        passField.placeholderString = "Passphrase"
        alert.accessoryView = passField
        alert.window.initialFirstResponder = passField

        guard alert.runModal() == .alertFirstButtonReturn else {
            decRemainingSeconds = 180
            return
        }

        let entered = passField.stringValue
        passField.stringValue = ""
        guard !entered.isEmpty else {
            showError("Passphrase cannot be empty.")
            decRemainingSeconds = 180
            return
        }

        if session.passphraseDigest?.matches(entered) == true {
            performSaveEditedRAM(session: session, updatedText: updatedText, passphrase: entered)
        } else {
            let warn = NSAlert()
            warn.messageText = "Passphrase Does Not Match Original"
            warn.informativeText = "The passphrase you entered does not match the one used to unlock '\(filename)'.\n\nRe-encrypting with a mistyped passphrase could lock you out of your file."
            warn.alertStyle = .warning
            warn.addButton(withTitle: "Re-enter Passphrase")
            warn.addButton(withTitle: "Use New Passphrase…")
            warn.addButton(withTitle: "Cancel")

            let choice = warn.runModal()
            if choice == .alertFirstButtonReturn {
                promptReenterPassphraseForSave(session: session, updatedText: updatedText)
            } else if choice == .alertSecondButtonReturn {
                promptConfirmNewPassphraseForSave(session: session, updatedText: updatedText, candidatePassphrase: entered)
            } else {
                decRemainingSeconds = 180
            }
        }
    }

    private func promptConfirmNewPassphraseForSave(
        session: RAMPreviewSession,
        updatedText: String,
        candidatePassphrase: String
    ) {
        let filename = (session.sourceFilePath as NSString).lastPathComponent
        let assessment = PassphraseStrength.evaluate(candidatePassphrase, isGeneratedBIP39: false)
        var info = "Type your new passphrase a second time to confirm you want to re-encrypt '\(filename)' with a different passphrase."
        if assessment.tier == .weak {
            info += "\n\nWarning: \(assessment.detail)"
        }

        let alert = NSAlert()
        alert.messageText = "Confirm New Passphrase"
        alert.informativeText = info
        alert.alertStyle = assessment.tier == .weak ? .warning : .informational
        alert.addButton(withTitle: "Confirm & Save")
        alert.addButton(withTitle: "Cancel")

        let confirmField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        confirmField.placeholderString = "Confirm new passphrase"
        alert.accessoryView = confirmField
        alert.window.initialFirstResponder = confirmField

        guard alert.runModal() == .alertFirstButtonReturn else {
            decRemainingSeconds = 180
            return
        }

        let confirmed = confirmField.stringValue
        confirmField.stringValue = ""
        guard confirmed == candidatePassphrase else {
            showError("New passphrase confirmation did not match. Changes were not saved.")
            decRemainingSeconds = 180
            return
        }

        performSaveEditedRAM(session: session, updatedText: updatedText, passphrase: candidatePassphrase)
    }

    private func performSaveEditedRAM(session: RAMPreviewSession, updatedText: String, passphrase: String?) {
        guard let agePath = binaries.age else {
            showError(AgeError.binaryNotFound("age").localizedDescription)
            return
        }

        isBusy = true
        clearStatus()

        Task { @MainActor in
            do {
                if session.unlockedWithPassphrase {
                    guard let pass = passphrase else {
                        throw AgeError.invalidInput("Passphrase is required to re-encrypt this file.")
                    }
                    try await AgeRunner.encryptTextWithPassphrase(
                        agePath: agePath,
                        plaintext: updatedText,
                        outputPath: session.sourceFilePath,
                        passphrase: pass,
                        armor: session.isArmored,
                        allowOverwrite: true
                    )
                } else {
                    guard let keyPath = session.identityKeyPath, !keyPath.isEmpty else {
                        throw AgeError.invalidInput("Identity key file path is unavailable.")
                    }
                    try await AgeRunner.encryptTextWithRecipients(
                        agePath: agePath,
                        plaintext: updatedText,
                        outputPath: session.sourceFilePath,
                        recipients: [],
                        recipientsFile: keyPath,
                        identityPassphrase: session.identityIsEncrypted ? passphrase : nil,
                        armor: session.isArmored,
                        allowOverwrite: true
                    )
                }

                clearDecryptedPreview()
                let filename = (session.sourceFilePath as NSString).lastPathComponent
                if let refreshed = await AgeRunner.inspectEncryptedFile(atPath: session.sourceFilePath, inspectBinary: binaries.ageInspect) {
                    if AgeRunner.standardizeAbsolutePath(decDropWell.pathField.stringValue) == session.sourceFilePath {
                        lastInspectedPath = session.sourceFilePath
                        lastInspectedReport = refreshed
                        decCipherBox.update(sectionTitle: "DETECTED HEADER METADATA (AGE-INSPECT)", report: refreshed)
                        decCipherBox.isHidden = false
                    }
                }
                showSuccess("Saved & atomically re-encrypted '\(filename)' in place. RAM preview cleared.")
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    // MARK: - Keychain Operations

    private func createProtectedKeypairTapped() {
        guard let agePath = binaries.age else {
            showError(AgeError.binaryNotFound("age").localizedDescription)
            return
        }
        guard let keygenPath = binaries.ageKeygen else {
            showError(AgeError.binaryNotFound("age-keygen").localizedDescription)
            return
        }

        let isPQ = keyAlgorithmToggle.selectedIndex == 0
        let algo: KeyAlgorithm = isPQ ? .postQuantumHybrid : .classicX25519
        let prefix = isPQ ? "pq" : "classic"
        let pubName = "\(prefix)-public.txt"
        let encKeyName = "\(prefix)-key-encrypted.age"

        guard let dirURL = openDirectoryPanel(title: "Choose Folder for Your SalvAge Keys") else {
            return
        }
        let dirPath = dirURL.path
        let fm = FileManager.default
        let pubDest = (dirPath as NSString).appendingPathComponent(pubName)
        let encDest = (dirPath as NSString).appendingPathComponent(encKeyName)

        var allowOverwrite = false
        if fm.fileExists(atPath: pubDest) || fm.fileExists(atPath: encDest) {
            let warn = NSAlert()
            warn.messageText = "Overwrite Existing Keys in Folder?"
            warn.informativeText = "'\(pubName)' or '\(encKeyName)' already exists in '\((dirPath as NSString).lastPathComponent)'. Overwriting replaces those key files—make sure you do not still need them to decrypt older archives."
            warn.alertStyle = .warning
            warn.addButton(withTitle: "Cancel")
            warn.addButton(withTitle: "Overwrite")
            guard warn.runModal() == .alertSecondButtonReturn else { return }
            allowOverwrite = true
        }

        guard let passphrase = promptPassphraseForNewProtectedKey(encKeyName: encKeyName) else {
            return
        }

        isBusy = true
        clearStatus()

        Task { @MainActor in
            do {
                let result = try await AgeRunner.generateProtectedKeypair(
                    agePath: agePath,
                    keygenPath: keygenPath,
                    directoryPath: dirPath,
                    passphrase: passphrase,
                    algorithm: algo,
                    allowOverwrite: allowOverwrite
                )
                lastGeneratedKeyFilePath = result.publicKeyPath
                let detectedPQ = result.publicKey.hasPrefix("age1pq1")
                generatedKeyInfoLabel.textColor = detectedPQ ? NordicTheme.successText : NordicTheme.amberText
                generatedKeyInfoLabel.stringValue = detectedPQ
                    ? "● Protected PQ Vault · \(pubName) + \(encKeyName) in \(dirPath)"
                    : "▲ Protected Classic Vault · \(pubName) + \(encKeyName) in \(dirPath)"
                generatedKeyInfoLabel.isHidden = false
                useGeneratedInEncryptBtn.isHidden = true
                generatedPubKeyField.stringValue = result.publicKey

                // Pre-wire Encrypt (cleartext public key) and Decrypt (encrypted private key).
                encRecipientsFileField.stringValue = result.publicKeyPath
                encMethodToggle.selectedIndex = 0
                encPublicKeySection.isHidden = false
                encPassphraseSection.isHidden = true
                updateEncryptButtonTitle()
                refreshPlannedEncryptCipherBox()

                decIdentityField.stringValue = result.encryptedPrivateKeyPath
                decMethodToggle.selectedIndex = 0
                decIdentitySection.isHidden = false
                decPassphraseSection.isHidden = true

                showSuccess("Saved \(pubName) & \(encKeyName) in \((dirPath as NSString).lastPathComponent) (zero plaintext key written). Encrypt & Decrypt are ready!")
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    private func promptPassphraseForNewProtectedKey(encKeyName: String) -> String? {
        while true {
            let alert = NSAlert()
            alert.messageText = "Protect Private Key with a Passphrase"
            alert.informativeText = "Choose a strong, memorable passphrase (e.g., 6–7 random words) to encrypt '\(encKeyName)'. Your public key will be saved alongside it in cleartext."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Create Protected Keypair")
            alert.addButton(withTitle: "Cancel")

            let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 60))
            let passField = NSSecureTextField(frame: NSRect(x: 0, y: 34, width: 340, height: 24))
            passField.placeholderString = "Passphrase"
            let confirmField = NSSecureTextField(frame: NSRect(x: 0, y: 2, width: 340, height: 24))
            confirmField.placeholderString = "Confirm passphrase"
            container.addSubview(passField)
            container.addSubview(confirmField)

            alert.accessoryView = container
            alert.window.initialFirstResponder = passField

            guard alert.runModal() == .alertFirstButtonReturn else {
                return nil
            }

            let pass = passField.stringValue
            let confirm = confirmField.stringValue
            passField.stringValue = ""
            confirmField.stringValue = ""

            guard !pass.isEmpty else {
                showError("Passphrase cannot be empty.")
                continue
            }
            guard pass == confirm else {
                showError("Passphrases did not match. Please try again.")
                continue
            }

            let assessment = PassphraseStrength.evaluate(pass, isGeneratedBIP39: false)
            if assessment.tier == .weak {
                let weakAlert = NSAlert()
                weakAlert.messageText = "Weak Passphrase Warning"
                weakAlert.informativeText = "\(assessment.detail)\n\nBecause this passphrase protects your private key, a weak phrase weakens every file encrypted to this keypair."
                weakAlert.alertStyle = .warning
                weakAlert.addButton(withTitle: "Choose Stronger Passphrase")
                weakAlert.addButton(withTitle: "Cancel")
                weakAlert.addButton(withTitle: "Use Anyway")
                let choice = weakAlert.runModal()
                if choice == .alertFirstButtonReturn {
                    continue
                } else if choice != .alertThirdButtonReturn {
                    return nil
                }
            }
            return pass
        }
    }

    private func savePublicKeyToFile(_ publicKey: String, defaultName: String) {
        let trimmed = publicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showError("No public key available to save yet.")
            return
        }
        guard let url = saveFilePanel(title: "Save Cleartext Public Key", defaultName: defaultName) else {
            return
        }
        do {
            try (trimmed + "\n").write(to: url, atomically: true, encoding: .utf8)
            showSuccess("Saved cleartext public key to \(url.path) — safe to use in Encrypt without your private key.")
        } catch {
            showError("Failed to save public key: \(error.localizedDescription)")
        }
    }

    private func generateKeypairTapped() {
        guard let keygenPath = binaries.ageKeygen else {
            showError(AgeError.binaryNotFound("age-keygen").localizedDescription)
            return
        }
        let isPQ = keyAlgorithmToggle.selectedIndex == 0
        let defaultName = isPQ ? "pq-key.txt" : "classic-key.txt"
        guard let url = saveFilePanel(title: isPQ ? "Save Post-Quantum Private Key (0600)" : "Save Classic X25519 Private Key (0600)", defaultName: defaultName) else {
            return
        }

        isBusy = true
        clearStatus()
        let path = url.path
        let algo: KeyAlgorithm = isPQ ? .postQuantumHybrid : .classicX25519

        Task { @MainActor in
            do {
                let pub = try await AgeRunner.generateKeypair(
                    keygenPath: keygenPath,
                    outputPath: path,
                    algorithm: algo,
                    allowOverwrite: true
                )
                lastGeneratedKeyFilePath = path
                let detectedPQ = pub.hasPrefix("age1pq1")
                generatedKeyInfoLabel.textColor = detectedPQ ? NordicTheme.successText : NordicTheme.amberText
                generatedKeyInfoLabel.stringValue = detectedPQ
                    ? "● Post-Quantum Hybrid (ML-KEM-768 + X25519) · 0600 · \(path)"
                    : "▲ Legacy Classic X25519 · 0600 · \(path)"
                generatedKeyInfoLabel.isHidden = false
                useGeneratedInEncryptBtn.isHidden = false
                generatedPubKeyField.stringValue = pub
                showSuccess("Generated \(detectedPQ ? "Post-Quantum Hybrid" : "Classic X25519") keypair (0600).")
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    private func inspectKeyTapped() {
        guard let keygenPath = binaries.ageKeygen else {
            showError(AgeError.binaryNotFound("age-keygen").localizedDescription)
            return
        }
        guard let url = openFilePanel(title: "Choose Age Key File") else { return }

        isBusy = true
        clearStatus()
        let path = url.path

        Task { @MainActor in
            do {
                let pub = try await AgeRunner.publicKey(keygenPath: keygenPath, identityPath: path)
                let isPQ = pub.hasPrefix("age1pq1")
                inspectedKeyInfoLabel.textColor = isPQ ? NordicTheme.successText : NordicTheme.amberText
                inspectedKeyInfoLabel.stringValue = isPQ
                    ? "● Post-Quantum Hybrid (ML-KEM-768 + X25519) · \(path)"
                    : "▲ Legacy Classic X25519 · \(path)"
                inspectedKeyInfoLabel.isHidden = false
                inspectedPubKeyField.stringValue = pub
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    // MARK: - Offline Recovery & Future Decryptor Guide

    private func showRecoveryGuideDialog() {
        let guideText = """
        SALVAGE — OFFLINE RECOVERY & LONG-TERM DECRYPTOR GUIDE
        ====================================================================

        SalvAge writes standard, unmodified age-encryption.org/v1 files with
        zero proprietary wrapping. You never need SalvAge (or a Mac) to
        decrypt your files.

        --------------------------------------------------------------------
        1. AUTOMATED RECOVERY KIT SCRIPT (IN THE SALVAGE REPO)
        --------------------------------------------------------------------
        To download a self-contained offline kit (C2SP specs, Go source code,
        and static binaries for macOS, Linux, and Windows with SHA-256 sums),
        run the helper script from the SalvAge repository:

          git clone https://github.com/similar-bespoke/age-macos.git
          cd age-macos
          ./scripts/create_recovery_kit.sh --archive

        Store the resulting folder or .tar.gz UNENCRYPTED next to your
        encrypted backups.

        --------------------------------------------------------------------
        2. IF THE SALVAGE GITHUB REPO IS DELETED OR UNAVAILABLE
        --------------------------------------------------------------------
        You can recreate a complete recovery kit directly from upstream:

        A) Pre-built binaries & Go source (macOS, Linux, Windows, BSD):
           • Reference implementation: https://github.com/FiloSottile/age/releases
             Download the static binary for your OS plus age-vX.Y.Z-source.tar.gz
           • Independent Rust implementation: https://github.com/str4d/rage

        B) Decrypting on any platform (CLI):
           • Passphrase file:
               age -d -o output.txt secret.txt.age
           • Key file (Post-Quantum ML-KEM-768+X25519 or Classic X25519):
               age -d -i path/to/your-key.txt -o output.txt secret.txt.age

        C) Rebuilding 'age' from Go source:
             tar -xzf age-vX.Y.Z-source.tar.gz && cd age-*
             go build -o age ./cmd/age

        --------------------------------------------------------------------
        3. REBUILDING A DECRYPTOR FROM SCRATCH (FAR FUTURE / NO BINARIES)
        --------------------------------------------------------------------
        Save the official age v1 specification alongside your backups:
          • https://c2sp.org/age
          • https://raw.githubusercontent.com/C2SP/C2SP/main/age.md

        The age-encryption.org/v1 format is small, frozen, and uses only
        standard cryptographic primitives present in standard libraries:
          • Payload:         STREAM ChaCha20-Poly1305 (64 KiB chunks) + HKDF-SHA-256
          • Passphrase wrap: scrypt KDF -> ChaCha20-Poly1305
          • Post-Quantum:    ML-KEM-768 (NIST FIPS 203) + X25519 hybrid KEM
          • Classic key:     X25519 (RFC 7748)

        Tip: For 20+ year cold storage, a 24-word BIP-39 passphrase (scrypt)
        is quantum-safe and is the simplest stanza in age.md to re-implement.
        """

        let alert = NSAlert()
        alert.messageText = "Offline Recovery & Future Decryptor Guide"
        alert.informativeText = "SalvAge does not download or run remote scripts. Use this offline guide to create a recovery kit or decrypt your .age files on any platform—even if SalvAge is no longer available."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Save Guide as .txt…")
        alert.addButton(withTitle: "Copy Guide")

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 340))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = true

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 544, height: 340))
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.string = guideText
        scroll.documentView = textView

        alert.accessoryView = scroll

        let choice = alert.runModal()
        if choice == .alertSecondButtonReturn {
            if let url = saveFilePanel(title: "Save Offline Recovery Guide", defaultName: "SalvAge-Recovery-Guide.txt") {
                do {
                    try guideText.write(to: url, atomically: true, encoding: .utf8)
                    showSuccess("Saved offline recovery guide to \(url.path)")
                } catch {
                    showError("Failed to save recovery guide: \(error.localizedDescription)")
                }
            }
        } else if choice == .alertThirdButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(guideText, forType: .string)
            showSuccess("Copied offline recovery guide to clipboard.")
        }
    }

    // MARK: - In-App Homebrew Updater (On-Demand Only — SALV-006)

    private func handleSidebarUpdateButton() {
        if let status = pendingOutdatedStatus, status.isOutdated {
            promptAndUpgradeAge(status: status)
        } else {
            checkForAgeUpdatesInteractive()
        }
    }

    func checkForAgeUpdatesInteractive() {
        guard let brewPath = binaries.brew else {
            showError("Homebrew ('brew') not found in /opt/homebrew/bin or /usr/local/bin.")
            return
        }

        isBusy = true
        bannerCard.isHidden = false
        bannerCard.fillColor = NordicTheme.cobaltSoftBg
        bannerCard.borderColor = NordicTheme.cobaltSoftBorder
        bannerLabel.textColor = NordicTheme.cobaltHover
        bannerLabel.stringValue = "Checking Homebrew for upstream age releases…"

        Task { @MainActor in
            do {
                let status = try await AgeRunner.checkHomebrewAgeUpdate(brewPath: brewPath, refreshTapFirst: true)
                isBusy = false
                if status.isOutdated {
                    pendingOutdatedStatus = status
                    checkUpdateBtn.title = "Update to \(status.latestVersion ?? "latest")"
                    checkUpdateBtn.symbolName = "arrow.down.circle.fill"
                    promptAndUpgradeAge(status: status)
                } else {
                    pendingOutdatedStatus = nil
                    checkUpdateBtn.title = "Check Updates"
                    checkUpdateBtn.symbolName = "arrow.triangle.2.circlepath"
                    showSuccess("\(engineLabel.stringValue) is up to date with the latest Homebrew release.")
                }
            } catch {
                isBusy = false
                showError(error.localizedDescription)
            }
        }
    }

    private func promptAndUpgradeAge(status: HomebrewUpdateStatus) {
        guard let brewPath = binaries.brew else { return }
        let current = status.installedVersion ?? engineLabel.stringValue
        let latest = status.latestVersion ?? "latest"

        let alert = NSAlert()
        alert.messageText = "Update age to \(latest)?"
        alert.informativeText = "A newer upstream release of age (\(latest)) is available via Homebrew (installed: \(current))."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Upgrade Now")
        alert.addButton(withTitle: "Later")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        isBusy = true
        bannerCard.isHidden = false
        bannerCard.fillColor = NordicTheme.cobaltSoftBg
        bannerCard.borderColor = NordicTheme.cobaltSoftBorder
        bannerLabel.textColor = NordicTheme.cobaltHover
        bannerLabel.stringValue = "Upgrading age via Homebrew…"

        Task { @MainActor in
            do {
                try await AgeRunner.upgradeHomebrewAge(brewPath: brewPath)
                pendingOutdatedStatus = nil
                checkUpdateBtn.title = "Check Updates"
                checkUpdateBtn.symbolName = "arrow.triangle.2.circlepath"
                refreshBinaryStatus(rediscover: true)
                let newVer = (binaries.age != nil) ? (try? await AgeRunner.version(agePath: binaries.age!)) : nil
                showSuccess("Upgraded age to \(newVer ?? latest) via Homebrew.")
            } catch {
                showError(error.localizedDescription)
            }
            isBusy = false
        }
    }

    private func locateAgeTapped() {
        guard let url = openFilePanel(title: "Locate age Binary") else { return }
        guard BinaryPaths.isExecutableRegularFile(atPath: url.path) else {
            showError("Selected file is not an executable regular file.")
            return
        }
        binaries.age = url.path
        refreshBinaryStatus(rediscover: false)
    }

    private func locateKeygenTapped() {
        guard let url = openFilePanel(title: "Locate age-keygen Binary") else { return }
        guard BinaryPaths.isExecutableRegularFile(atPath: url.path) else {
            showError("Selected file is not an executable regular file.")
            return
        }
        binaries.ageKeygen = url.path
        updateControlStates()
    }

    // MARK: - Status & System Panels

    private func refreshBinaryStatus(rediscover: Bool = true) {
        if rediscover {
            binaries = BinaryPaths.discover()
        }
        updateControlStates()

        if let agePath = binaries.age {
            locateAgeBtn.isHidden = true
            engineDot.fillColor = NordicTheme.emerald
            let resolved = URL(fileURLWithPath: agePath).resolvingSymlinksInPath().path
            engineLabel.toolTip = "Binary: \(agePath)\nResolved: \(resolved)"
            engineLabel.stringValue = "age ready"
            Task { @MainActor in
                if let ver = try? await AgeRunner.version(agePath: agePath) {
                    engineLabel.stringValue = "age \(ver)"
                    engineLabel.toolTip = "age \(ver)\nBinary: \(agePath)\nResolved: \(resolved)"
                }
            }
        } else {
            locateAgeBtn.isHidden = false
            engineDot.fillColor = .systemOrange
            engineLabel.stringValue = "age missing"
            engineLabel.toolTip = nil
        }
    }

    private func updateControlStates() {
        if isBusy {
            bannerSpinner.startAnimation(nil)
            bannerCard.isHidden = false
            bannerCard.fillColor = NordicTheme.cobaltSoftBg
            bannerCard.borderColor = NordicTheme.cobaltSoftBorder
            bannerIcon.isHidden = true
            bannerLabel.textColor = NordicTheme.cobaltHover
            if bannerLabel.stringValue.isEmpty {
                bannerLabel.stringValue = "Running age…"
            }
        } else {
            bannerSpinner.stopAnimation(nil)
            bannerIcon.isHidden = false
        }
        let hasAge = binaries.age != nil
        let hasKeygen = binaries.ageKeygen != nil
        let encryptPassphraseReady: Bool
        if encMethodToggle.selectedIndex == 1 {
            let pass = encPassphraseField.stringValue
            let confirm = encConfirmPassphraseField.stringValue
            encryptPassphraseReady = !pass.isEmpty && pass == confirm
        } else {
            encryptPassphraseReady = true
        }
        encPrimaryBtn.isEnabled = !isBusy && hasAge && encryptPassphraseReady
        encQuickPQKeyBtn.isEnabled = !isBusy && hasKeygen
        decPrimaryBtn.isEnabled = !isBusy && hasAge
        decEditBtn.isEnabled = !isBusy && hasAge
        decSaveChangesBtn.isEnabled = !isBusy && hasAge
        decCancelEditBtn.isEnabled = !isBusy
        createProtectedKeyBtn.isEnabled = !isBusy && hasAge && hasKeygen
        generateKeyBtn.isEnabled = !isBusy && hasKeygen
        inspectKeyBtn.isEnabled = !isBusy && hasKeygen
        checkUpdateBtn.isEnabled = !isBusy && binaries.brew != nil
        checkUpdateBtn.isHidden = binaries.brew == nil
        locateKeygenBtn.isHidden = hasKeygen
    }

    private func showSuccess(_ message: String) {
        bannerCard.isHidden = false
        bannerCard.fillColor = NordicTheme.successBg
        bannerCard.borderColor = NordicTheme.successBorder
        bannerIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        bannerIcon.contentTintColor = NordicTheme.emerald
        bannerLabel.textColor = NordicTheme.successText
        bannerLabel.stringValue = message
    }

    private func showError(_ message: String) {
        bannerCard.isHidden = false
        bannerCard.fillColor = NordicTheme.dangerBg
        bannerCard.borderColor = NordicTheme.dangerBorder
        bannerIcon.image = NSImage(systemSymbolName: "exclamationmark.octagon.fill", accessibilityDescription: nil)
        bannerIcon.contentTintColor = NordicTheme.dangerText
        bannerLabel.textColor = NordicTheme.dangerText
        bannerLabel.stringValue = message
    }

    private func clearStatus() {
        bannerLabel.stringValue = ""
        bannerCard.isHidden = true
    }

    private func confirmOverwrite(path: String, onConfirm: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Overwrite Existing File?"
        alert.informativeText = "'\(path)' already exists. Do you want to replace it?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Overwrite")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            onConfirm()
        }
    }

    private func copyToPasteboard(_ string: String) {
        guard !string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        showSuccess("Public key copied to clipboard.")
    }

    private func openDirectoryPanel(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func openFilePanel(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func saveFilePanel(title: String, defaultName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
