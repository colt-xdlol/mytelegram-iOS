import UIKit
import AccountContext
import AvatarNode
import Display
import LocalizedPeerData
import AgentCore
import AgentTools
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

public func presentAgentSheet(
    from presenter: UIViewController,
    source: UIView,
    context: AccountContext,
    engine: TelegramEngine,
    presentationData: PresentationData,
    action: AgentAction?
) {
    guard let root = source.window?.rootViewController, root.presentedViewController == nil else {
        return
    }

    let controller = AgentSheet(context: context, engine: engine, presentationData: presentationData, initialAction: action)
    controller.source = source as? AgentButton.View
    controller.modalPresentationStyle = presenter.traitCollection.userInterfaceIdiom == .pad ? .formSheet : .pageSheet
    controller.preferredContentSize = CGSize(width: 520, height: 640)
    if controller.modalPresentationStyle == .pageSheet, let sheet = controller.sheetPresentationController {
        sheet.detents = [.medium(), .large()]
        sheet.prefersGrabberVisible = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = true
    }

    let reduceMotion = UIAccessibility.isReduceMotionEnabled
    if reduceMotion {
        controller.loadViewIfNeeded()
        controller.view.alpha = 0.0
    }

    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    presenter.present(controller, animated: !reduceMotion) {
        if reduceMotion {
            UIView.animate(withDuration: 0.2) {
                controller.view.alpha = 1.0
            }
        }
        controller.openInitialAction()
    }
}

private final class AgentSheet: UIViewController, UITextViewDelegate, UITableViewDataSource, UITableViewDelegate {
    private let engine: TelegramEngine
    private let context: AccountContext
    private var presentationData: PresentationData
    private var strings: AgentStrings
    private let initialAction: AgentAction?
    private let chatRead = MetaDisposable()
    private let network = MetaDisposable()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let input = UITextView()
    private let inputPlaceholder = UILabel()
    private let composer = UIView()
    private var examples: UIStackView?
    private let themeUpdates = MetaDisposable()
    private let chatTable = UITableView(frame: .zero, style: .plain)
    private var chatTableHeight: NSLayoutConstraint?
    private var peers: [EnginePeer] = []
    private var hasArchive = false
    private var broadcastRecipients = Set<EnginePeer.Id>()
    private weak var broadcastSend: UIButton?
    private weak var broadcastCount: UILabel?

    private var currentPreview: AgentChatPreview?
    private var selectedAction: AgentAction?
    private var draft: UITextView?
    private var draftText: String?

    private let send = UIButton(type: .system)
    private let status = UILabel()
    private let result = UIStackView()
    private let material = UIVisualEffectView()
    private var isOnline = false
    private var confirmsBroadcast = false
    weak var source: AgentButton.View?

    private var theme: PresentationTheme {
        return self.presentationData.theme
    }

    init(context: AccountContext, engine: TelegramEngine, presentationData: PresentationData, initialAction: AgentAction?) {
        self.context = context
        self.engine = engine
        self.presentationData = presentationData
        self.strings = AgentStrings(languageCode: presentationData.strings.baseLanguageCode)
        self.initialAction = initialAction
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.chatRead.dispose()
        self.network.dispose()
        self.themeUpdates.dispose()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.overrideUserInterfaceStyle = self.theme.overallDarkAppearance ? .dark : .light
        self.view.accessibilityViewIsModal = true
        self.view.tintColor = self.theme.list.itemAccentColor

        self.material.isUserInteractionEnabled = false
        self.material.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.material)
        self.scroll.translatesAutoresizingMaskIntoConstraints = false
        self.scroll.keyboardDismissMode = .interactive
        self.scroll.alwaysBounceVertical = true
        self.view.addSubview(self.scroll)
        self.content.translatesAutoresizingMaskIntoConstraints = false
        self.content.axis = .vertical
        self.content.spacing = 12
        self.scroll.addSubview(self.content)
        let keyboardBottom = self.scroll.bottomAnchor.constraint(equalTo: self.view.keyboardLayoutGuide.topAnchor)
        keyboardBottom.priority = .defaultHigh
        let fillSafeArea = self.scroll.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor)
        fillSafeArea.priority = .defaultLow
        NSLayoutConstraint.activate([
            self.material.topAnchor.constraint(equalTo: self.view.topAnchor),
            self.material.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.material.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.material.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
            self.scroll.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            self.scroll.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor),
            self.scroll.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor),
            self.scroll.bottomAnchor.constraint(lessThanOrEqualTo: self.view.safeAreaLayoutGuide.bottomAnchor),
            keyboardBottom,
            fillSafeArea,
            self.content.topAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.topAnchor, constant: 16),
            self.content.bottomAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            self.content.leadingAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            self.content.trailingAnchor.constraint(equalTo: self.scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            self.content.widthAnchor.constraint(equalTo: self.scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        self.input.font = Font.regular(16)
        self.input.adjustsFontForContentSizeCategory = true
        self.input.isScrollEnabled = true
        self.input.backgroundColor = .clear
        self.input.textContainerInset = UIEdgeInsets(top: 14, left: 10, bottom: 14, right: 48)
        self.input.delegate = self
        self.input.accessibilityLabel = self.strings.text("Prompt")
        self.inputPlaceholder.font = Font.regular(16)
        self.inputPlaceholder.text = self.strings.text("Prompt")
        self.inputPlaceholder.isUserInteractionEnabled = false
        self.composer.layer.cornerRadius = 16
        self.composer.layer.borderWidth = 1
        self.send.setImage(UIImage(systemName: "arrow.up.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28)), for: .normal)
        self.send.accessibilityLabel = self.strings.text("Submit")
        self.send.addTarget(self, action: #selector(self.submit), for: .touchUpInside)
        for view in [self.input, self.inputPlaceholder, self.send] {
            view.translatesAutoresizingMaskIntoConstraints = false
            self.composer.addSubview(view)
        }
        NSLayoutConstraint.activate([
            self.composer.heightAnchor.constraint(equalToConstant: 92),
            self.input.topAnchor.constraint(equalTo: self.composer.topAnchor),
            self.input.bottomAnchor.constraint(equalTo: self.composer.bottomAnchor),
            self.input.leadingAnchor.constraint(equalTo: self.composer.leadingAnchor),
            self.input.trailingAnchor.constraint(equalTo: self.composer.trailingAnchor),
            self.inputPlaceholder.topAnchor.constraint(equalTo: self.composer.topAnchor, constant: 14),
            self.inputPlaceholder.leadingAnchor.constraint(equalTo: self.composer.leadingAnchor, constant: 15),
            self.inputPlaceholder.trailingAnchor.constraint(lessThanOrEqualTo: self.send.leadingAnchor, constant: -4),
            self.send.trailingAnchor.constraint(equalTo: self.composer.trailingAnchor, constant: -4),
            self.send.bottomAnchor.constraint(equalTo: self.composer.bottomAnchor, constant: -4),
            self.send.widthAnchor.constraint(equalToConstant: 44),
            self.send.heightAnchor.constraint(equalToConstant: 44)
        ])
        self.chatTable.dataSource = self
        self.chatTable.delegate = self
        self.chatTable.register(AgentPeerCell.self, forCellReuseIdentifier: "peer")
        self.chatTable.rowHeight = 56
        self.chatTable.separatorInset = UIEdgeInsets(top: 0, left: 68, bottom: 0, right: 0)
        self.chatTable.layer.cornerRadius = 14
        self.chatTable.clipsToBounds = true
        self.chatTable.tableFooterView = UIView()
        self.chatTableHeight = self.chatTable.heightAnchor.constraint(equalToConstant: 56)
        self.chatTableHeight?.isActive = true

        self.status.font = .preferredFont(forTextStyle: .footnote)
        self.status.adjustsFontForContentSizeCategory = true
        self.status.textColor = self.theme.list.itemSecondaryTextColor
        self.status.numberOfLines = 0
        self.result.axis = .vertical
        self.result.spacing = 8

        self.showMenu()
        self.updateMaterial()
        self.updateSend()
        NotificationCenter.default.addObserver(self, selector: #selector(self.updateMaterial), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.updateMaterial), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        self.themeUpdates.set((self.context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self, self.presentationData.theme !== data.theme || self.presentationData.strings !== data.strings else { return }
            self.presentationData = data
            self.strings = AgentStrings(languageCode: data.strings.baseLanguageCode)
            if self.confirmsBroadcast { self.showBroadcastConfirmation() } else {
                self.showMenu()
                if self.selectedAction == .chats, let preview = self.currentPreview { self.renderChatPreview(preview) }
                else if self.selectedAction == .channel { self.select(.channel) }
            }
            self.updateMaterial()
        }))
        self.network.set((self.engine.account.networkState |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else {
                return
            }
            if case .online = state {
                self.isOnline = true
            } else {
                self.isOnline = false
            }
            self.updateSend()
        }))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if self.isBeingDismissed {
            self.source?.setBusy(false)
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        if self.confirmsBroadcast {
            self.showMenu()
        } else {
            self.close()
        }
        return true
    }

    func openInitialAction() {
        if let action = self.initialAction {
            self.select(action)
        }
    }

    @objc private func updateMaterial() {
        let opaque = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
        self.view.backgroundColor = opaque ? self.theme.list.plainBackgroundColor : .clear
        if opaque {
            self.material.effect = nil
        } else if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = self.theme.list.plainBackgroundColor.withAlphaComponent(0.7)
            self.material.effect = effect
        } else {
            self.material.effect = UIBlurEffect(style: .systemThinMaterial)
        }
    }

    private func label(_ text: String, style: UIFont.TextStyle = .body, secondary: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = secondary ? self.theme.list.itemSecondaryTextColor : self.theme.list.itemPrimaryTextColor
        label.numberOfLines = 0
        return label
    }

    private func clear(_ stack: UIStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func addHeading(_ title: String, symbol: String, close: @escaping () -> Void) {
        let heading = self.label(title, style: .headline)
        heading.accessibilityTraits.insert(.header)
        let image = UIImageView(image: UIImage(systemName: symbol))
        image.tintColor = self.theme.list.itemAccentColor
        image.contentMode = .scaleAspectFit
        image.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        button.accessibilityLabel = self.strings.text(self.confirmsBroadcast ? "Cancel" : "Close")
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        button.addAction(UIAction { _ in close() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [image, heading, button])
        row.alignment = .center
        row.spacing = 8
        self.content.addArrangedSubview(row)
    }

    private func showMenu() {
        self.confirmsBroadcast = false
        self.clear(self.content)
        self.addHeading(self.strings.text("Title"), symbol: "sparkles") { [weak self] in self?.close() }
        self.overrideUserInterfaceStyle = self.theme.overallDarkAppearance ? .dark : .light
        self.view.tintColor = self.theme.list.itemAccentColor
        self.input.textColor = self.theme.list.itemPrimaryTextColor
        self.composer.backgroundColor = self.theme.list.itemBlocksBackgroundColor
        self.inputPlaceholder.text = self.strings.text("Prompt")
        self.inputPlaceholder.textColor = self.theme.list.itemPlaceholderTextColor
        self.status.textColor = self.theme.list.itemSecondaryTextColor
        self.content.addArrangedSubview(self.composer)
        if self.currentPreview == nil {
            self.content.addArrangedSubview(self.label(self.strings.text("Greeting"), style: .subheadline, secondary: true))
            let examples = UIStackView()
            examples.axis = .vertical
            examples.spacing = 6
            for key in ["ExampleChats", "ExampleBroadcast", "ExampleChannel"] {
                let chip = self.button(key) { [weak self] in
                    guard let self else { return }
                    self.input.text = self.strings.text(key)
                    self.updateSend()
                    if key == "ExampleChats" { self.select(.chats) }
                    else if key == "ExampleBroadcast" { self.select(.broadcast) }
                    else { self.select(.channel) }
                }
                chip.contentHorizontalAlignment = .leading
                chip.titleLabel?.font = Font.regular(14)
                examples.addArrangedSubview(chip)
            }
            self.examples = examples
            self.content.addArrangedSubview(examples)
        }
        for action in AgentAction.allCases {
            self.content.addArrangedSubview(self.actionRow(action))
        }
        self.content.addArrangedSubview(self.status)
        self.content.addArrangedSubview(self.result)
        self.updateSend()
    }

    private func actionRow(_ action: AgentAction) -> UIView {
        let title = self.strings.text(action.localizationKey)
        let detail = self.strings.text(action.localizationKey + "Detail")
        let icon = UIImageView(image: UIImage(systemName: action.symbol))
        let tint: UIColor
        switch action {
        case .chats: tint = self.theme.list.itemAccentColor
        case .broadcast: tint = self.theme.list.itemDestructiveColor
        case .channel: tint = self.theme.list.itemCheckColors.fillColor
        }
        icon.tintColor = tint
        icon.backgroundColor = tint.withAlphaComponent(0.12)
        icon.layer.cornerRadius = 9
        icon.clipsToBounds = true
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 36).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = self.theme.list.itemSecondaryTextColor
        chevron.contentMode = .scaleAspectFit
        chevron.widthAnchor.constraint(equalToConstant: 12).isActive = true
        let labels = UIStackView(arrangedSubviews: [self.label(title), self.label(detail, style: .footnote, secondary: true)])
        labels.axis = .vertical
        labels.spacing = 3
        (labels.arrangedSubviews[0] as? UILabel)?.font = Font.semibold(17)
        (labels.arrangedSubviews[1] as? UILabel)?.font = Font.regular(13)
        let stack = UIStackView(arrangedSubviews: [icon, labels, chevron])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.alignment = .center
        stack.spacing = 12
        stack.isUserInteractionEnabled = false
        stack.accessibilityElementsHidden = true

        let button = UIButton(type: .system)
        button.accessibilityLabel = title
        button.accessibilityHint = detail
        button.backgroundColor = self.theme.list.itemBlocksBackgroundColor
        button.layer.cornerRadius = 12
        button.addSubview(stack)
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            stack.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -12),
        ])
        button.addAction(UIAction { [weak self] _ in self?.select(action) }, for: .touchUpInside)
        return button
    }

    private func select(_ action: AgentAction) {
        self.selectedAction = action
        self.examples?.isHidden = true
        self.view.endEditing(true)
        self.chatRead.set(nil)
        self.source?.setBusy(false)
        self.clear(self.result)
        if let sheet = self.sheetPresentationController {
            sheet.animateChanges {
                sheet.selectedDetentIdentifier = .large
            }
        }

        switch action {
        case .chats:
            self.renderChatPreview(.loading)
            self.chatRead.set((agentChatPreview(engine: self.engine, presentationData: self.presentationData) |> deliverOnMainQueue).start(next: { [weak self] preview in
                self?.renderChatPreview(preview)
            }))
        case .broadcast:
            let review = self.button("BroadcastReview") { [weak self] in self?.loadBroadcastConfirmation() }
            review.setImage(UIImage(systemName: "clock"), for: .normal)
            self.result.addArrangedSubview(review)
            self.revealResult()
            UIAccessibility.post(notification: .layoutChanged, argument: review)
        case .channel:
            let text = self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let field = UITextView()
            field.font = Font.regular(16)
            field.textColor = self.theme.list.itemPrimaryTextColor
            field.backgroundColor = self.theme.list.itemBlocksBackgroundColor
            field.layer.cornerRadius = 14
            field.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
            field.text = self.draftText ?? text
            field.heightAnchor.constraint(equalToConstant: 140).isActive = true
            let placeholder = self.label(self.strings.text("ChannelEmpty"), secondary: true)
            placeholder.font = Font.regular(16)
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            placeholder.isHidden = !field.text.isEmpty
            placeholder.isUserInteractionEnabled = false
            field.addSubview(placeholder)
            NSLayoutConstraint.activate([
                placeholder.topAnchor.constraint(equalTo: field.topAnchor, constant: 14),
                placeholder.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 17),
                placeholder.widthAnchor.constraint(equalTo: field.widthAnchor, constant: -34)
            ])
            field.delegate = self
            self.draft = field
            self.result.addArrangedSubview(self.label(self.strings.text("ChannelDraft"), style: .headline))
            self.result.addArrangedSubview(field)
            self.revealResult()
        }
    }

    private func renderChatPreview(_ preview: AgentChatPreview) {
        self.currentPreview = preview
        self.clear(self.result)
        self.source?.setBusy(preview == .loading)
        switch preview {
        case .loading:
            for _ in 0..<4 {
                let skeleton = UIView()
                skeleton.backgroundColor = self.theme.list.itemBlocksBackgroundColor
                skeleton.layer.cornerRadius = 12
                skeleton.heightAnchor.constraint(equalToConstant: 56).isActive = true
                skeleton.isAccessibilityElement = true
                skeleton.accessibilityLabel = self.strings.text("Reading")
                self.result.addArrangedSubview(skeleton)
            }
        case let .ready(peers, hasMore, hasArchive):
            self.peers = peers
            self.hasArchive = hasArchive
            self.result.addArrangedSubview(self.label(self.strings.text("LocalChats"), style: .headline))
            if peers.isEmpty && !hasArchive {
                self.result.addArrangedSubview(self.label(self.strings.text("NoChats")))
            } else {
                self.chatTable.backgroundColor = self.theme.list.itemBlocksBackgroundColor
                self.chatTable.separatorColor = self.theme.list.itemBlocksSeparatorColor
                self.chatTableHeight?.constant = CGFloat(min(6, peers.count + (hasArchive ? 1 : 0))) * 56
                self.chatTable.reloadData()
                self.result.addArrangedSubview(self.chatTable)
            }
            if hasMore {
                self.result.addArrangedSubview(self.label(self.strings.text("MoreChats"), style: .footnote, secondary: true))
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: self.strings.text(peers.isEmpty ? "NoChats" : "ChatsReady"))
        case .unavailable:
            self.result.addArrangedSubview(self.label(self.strings.text("ReadError")))
            self.result.addArrangedSubview(self.button("Retry") { [weak self] in self?.select(.chats) })
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            UIAccessibility.post(notification: .announcement, argument: self.strings.text("ReadError"))
        }
        self.revealResult()
    }

    private func revealResult() {
        self.view.layoutIfNeeded()
        guard let first = self.result.arrangedSubviews.first else {
            return
        }
        self.scroll.scrollRectToVisible(first.convert(first.bounds, to: self.scroll), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func button(_ key: String, action: (() -> Void)? = nil) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(self.strings.text(key), for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        if let action {
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        }
        return button
    }

    private func loadBroadcastConfirmation() {
        self.showBroadcastConfirmation()
        self.chatRead.set((agentChatPreview(engine: self.engine, presentationData: self.presentationData) |> deliverOnMainQueue).start(next: { [weak self] preview in
            guard let self, self.confirmsBroadcast else { return }
            if case let .ready(peers, _, _) = preview {
                self.peers = peers.filter { peer in
                    switch peer {
                    case let .user(user): return user.botInfo == nil && !peer.isDeleted && peer.id != self.context.account.peerId
                    case .legacyGroup, .channel, .community: return !peer.isDeleted
                    case .secretChat: return false
                    }
                }
                self.showBroadcastConfirmation()
            }
        }))
    }

    private func showBroadcastConfirmation() {
        let message = self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.confirmsBroadcast = true
        self.clear(self.content)
        self.addHeading(self.strings.text("Confirmation"), symbol: AgentAction.broadcast.symbol) { [weak self] in self?.showMenu() }
        let count = String.localizedStringWithFormat(self.strings.text("RecipientCount"), self.broadcastRecipients.count)
        let countLabel = self.label(count, style: .headline)
        self.broadcastCount = countLabel
        self.content.addArrangedSubview(countLabel)
        if self.peers.isEmpty {
            self.content.addArrangedSubview(self.label(self.strings.text("NoRecipients")))
        } else {
            self.chatTable.backgroundColor = self.theme.list.itemBlocksBackgroundColor
            self.chatTable.separatorColor = self.theme.list.itemBlocksSeparatorColor
            self.chatTableHeight?.constant = CGFloat(min(5, self.peers.count)) * 56
            self.chatTable.reloadData()
            self.content.addArrangedSubview(self.chatTable)
        }
        self.content.addArrangedSubview(self.label(self.strings.text("Message"), style: .headline))
        self.content.addArrangedSubview(self.label(message.isEmpty ? self.strings.text("NoMessage") : message))
        self.content.addArrangedSubview(self.label(self.strings.text("RateUnavailable"), style: .footnote, secondary: true))
        let send = self.button("Send")
        send.setTitle(String.localizedStringWithFormat(self.strings.text("SendCount"), self.broadcastRecipients.count), for: .normal)
        self.broadcastSend = send
        send.isEnabled = false
        self.content.addArrangedSubview(send)
        self.content.addArrangedSubview(self.button("Cancel") { [weak self] in self?.showMenu() })
        self.scroll.setContentOffset(.zero, animated: false)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    @objc private func updateSend() {
        let hasText = !(self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        self.send.isEnabled = hasText
        self.send.tintColor = hasText ? self.theme.list.itemAccentColor : self.theme.list.itemSecondaryTextColor
        self.inputPlaceholder.isHidden = !self.input.text.isEmpty
        self.composer.layer.borderColor = (self.input.isFirstResponder ? self.theme.list.itemAccentColor : self.theme.list.itemBlocksSeparatorColor).cgColor
        self.status.text = "●  " + self.strings.text(self.isOnline ? "Connected" : "OfflineBadge")
    }

    @objc private func submit() {
        guard self.send.isEnabled else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self.chatRead.set(nil)
        self.source?.setBusy(false)
        self.view.endEditing(true)
        self.clear(self.result)
        self.result.addArrangedSubview(self.label(self.strings.text("RequestUnavailable")))
        self.revealResult()
        UIAccessibility.post(notification: .announcement, argument: self.strings.text("RequestUnavailable"))
    }

    func textViewDidChange(_ textView: UITextView) {
        if textView === self.input { self.updateSend() }
        else if textView === self.draft { self.draftText = textView.text; textView.subviews.compactMap { $0 as? UILabel }.forEach { $0.isHidden = !textView.text.isEmpty } }
    }
    func textViewDidBeginEditing(_ textView: UITextView) { self.updateSend() }
    func textViewDidEndEditing(_ textView: UITextView) { self.updateSend() }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.peers.count + (!self.confirmsBroadcast && self.hasArchive ? 1 : 0)
    }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "peer", for: indexPath) as! AgentPeerCell
        let hasArchive = !self.confirmsBroadcast && self.hasArchive
        let archive = hasArchive && indexPath.row == 0
        let peer = archive ? nil : self.peers[indexPath.row - (hasArchive ? 1 : 0)]
        cell.update(context: self.context, presentationData: self.presentationData, strings: self.strings, peer: peer, archive: archive)
        cell.accessoryType = self.confirmsBroadcast && peer.map { self.broadcastRecipients.contains($0.id) } == true ? .checkmark : .none
        cell.tintColor = self.theme.list.itemAccentColor
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard self.confirmsBroadcast, self.peers.indices.contains(indexPath.row) else { return }
        let id = self.peers[indexPath.row].id
        if self.broadcastRecipients.contains(id) { self.broadcastRecipients.remove(id) } else { self.broadcastRecipients.insert(id) }
        self.broadcastCount?.text = String.localizedStringWithFormat(self.strings.text("RecipientCount"), self.broadcastRecipients.count)
        self.broadcastSend?.setTitle(String.localizedStringWithFormat(self.strings.text("SendCount"), self.broadcastRecipients.count), for: .normal)
        tableView.reloadRows(at: [indexPath], with: .none)
    }

    private func close() {
        self.view.endEditing(true)
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.2, animations: {
                self.view.alpha = 0.0
            }, completion: { _ in
                self.dismiss(animated: false)
            })
        } else {
            self.dismiss(animated: true)
        }
    }
}
