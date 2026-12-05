import UIKit
import AgentCore
import AgentTools
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

public func presentAgentSheet(
    from presenter: UIViewController,
    source: UIView,
    engine: TelegramEngine,
    presentationData: PresentationData,
    action: AgentAction?
) {
    guard let root = source.window?.rootViewController, root.presentedViewController == nil else {
        return
    }

    let controller = AgentSheet(engine: engine, presentationData: presentationData, initialAction: action)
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

private final class AgentSheet: UIViewController, UITextFieldDelegate {
    private let engine: TelegramEngine
    private let presentationData: PresentationData
    private let strings: AgentStrings
    private let initialAction: AgentAction?
    private let chatRead = MetaDisposable()
    private let network = MetaDisposable()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let input = UITextField()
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

    init(engine: TelegramEngine, presentationData: PresentationData, initialAction: AgentAction?) {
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

        self.input.font = .preferredFont(forTextStyle: .body)
        self.input.adjustsFontForContentSizeCategory = true
        self.input.textColor = self.theme.list.itemPrimaryTextColor
        self.input.backgroundColor = self.theme.list.itemBlocksBackgroundColor
        self.input.borderStyle = .roundedRect
        self.input.returnKeyType = .send
        self.input.delegate = self
        self.input.clearButtonMode = .whileEditing
        let placeholder = self.strings.text("Prompt")
        self.input.accessibilityLabel = placeholder
        self.input.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: self.theme.list.itemPlaceholderTextColor])
        self.input.addTarget(self, action: #selector(self.updateSend), for: .editingChanged)
        self.input.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        self.input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.send.setImage(UIImage(systemName: "arrow.up.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28)), for: .normal)
        self.send.accessibilityLabel = self.strings.text("Submit")
        self.send.addTarget(self, action: #selector(self.submit), for: .touchUpInside)
        self.send.widthAnchor.constraint(equalToConstant: 44).isActive = true
        self.send.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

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
        } else {
            self.input.becomeFirstResponder()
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
        let composer = UIStackView(arrangedSubviews: [self.input, self.send])
        composer.alignment = .center
        composer.spacing = 4
        self.content.addArrangedSubview(composer)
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
        icon.tintColor = self.theme.list.itemAccentColor
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = self.theme.list.itemSecondaryTextColor
        chevron.contentMode = .scaleAspectFit
        chevron.widthAnchor.constraint(equalToConstant: 12).isActive = true
        let labels = UIStackView(arrangedSubviews: [self.label(title), self.label(detail, style: .footnote, secondary: true)])
        labels.axis = .vertical
        labels.spacing = 3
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
        self.view.endEditing(true)
        self.chatRead.set(nil)
        self.source?.setBusy(false)
        self.clear(self.result)
        if self.sheetPresentationController?.detents.contains(where: { $0.identifier == .large }) == true {
            self.sheetPresentationController?.animateChanges {
                self.sheetPresentationController?.selectedDetentIdentifier = .large
            }
        }

        switch action {
        case .chats:
            self.renderChatPreview(.loading)
            self.chatRead.set((agentChatPreview(engine: self.engine, presentationData: self.presentationData) |> deliverOnMainQueue).start(next: { [weak self] preview in
                self?.renderChatPreview(preview)
            }))
        case .broadcast:
            let review = self.button("BroadcastReview") { [weak self] in self?.showBroadcastConfirmation() }
            review.setImage(UIImage(systemName: "clock"), for: .normal)
            self.result.addArrangedSubview(review)
            self.revealResult()
            UIAccessibility.post(notification: .layoutChanged, argument: review)
        case .channel:
            let text = self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let message = text.isEmpty ? self.strings.text("ChannelEmpty") : text
            self.result.addArrangedSubview(self.label(self.strings.text("ChannelDraft"), style: .headline))
            self.result.addArrangedSubview(self.label(message))
            self.result.addArrangedSubview(self.label(self.strings.text("ChannelUnavailable"), style: .footnote, secondary: true))
            self.revealResult()
        }
    }

    private func renderChatPreview(_ preview: AgentChatPreview) {
        self.clear(self.result)
        self.source?.setBusy(preview == .loading)
        switch preview {
        case .loading:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = self.theme.list.itemAccentColor
            spinner.startAnimating()
            let row = UIStackView(arrangedSubviews: [spinner, self.label(self.strings.text("Reading"))])
            row.spacing = 8
            self.result.addArrangedSubview(row)
        case let .ready(titles, hasMore):
            self.result.addArrangedSubview(self.label(self.strings.text("LocalChats"), style: .headline))
            if titles.isEmpty {
                self.result.addArrangedSubview(self.label(self.strings.text("NoChats")))
            } else {
                for title in titles {
                    self.result.addArrangedSubview(self.label(title))
                }
            }
            if hasMore {
                self.result.addArrangedSubview(self.label(self.strings.text("MoreChats"), style: .footnote, secondary: true))
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: self.strings.text(titles.isEmpty ? "NoChats" : "ChatsReady"))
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

    private func showBroadcastConfirmation() {
        let message = self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.confirmsBroadcast = true
        self.clear(self.content)
        self.addHeading(self.strings.text("Confirmation"), symbol: AgentAction.broadcast.symbol) { [weak self] in self?.showMenu() }
        let count = String.localizedStringWithFormat(self.strings.text("RecipientCount"), 0)
        self.content.addArrangedSubview(self.label(count, style: .headline))
        self.content.addArrangedSubview(self.label(self.strings.text("NoRecipients")))
        self.content.addArrangedSubview(self.label(self.strings.text("Message"), style: .headline))
        self.content.addArrangedSubview(self.label(message.isEmpty ? self.strings.text("NoMessage") : message))
        self.content.addArrangedSubview(self.label(self.strings.text("RateUnavailable"), style: .footnote, secondary: true))
        let send = self.button("Send")
        send.isEnabled = false
        self.content.addArrangedSubview(send)
        self.content.addArrangedSubview(self.button("Cancel") { [weak self] in self?.showMenu() })
        self.scroll.setContentOffset(.zero, animated: false)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    @objc private func updateSend() {
        let hasText = !(self.input.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        self.send.isEnabled = self.isOnline && hasText
        self.status.text = self.strings.text(self.isOnline ? "LocalMode" : "Offline")
    }

    @objc private func submit() {
        guard self.send.isEnabled else {
            return
        }
        self.chatRead.set(nil)
        self.source?.setBusy(false)
        self.view.endEditing(true)
        self.clear(self.result)
        self.result.addArrangedSubview(self.label(self.strings.text("RequestUnavailable")))
        self.revealResult()
        UIAccessibility.post(notification: .announcement, argument: self.strings.text("RequestUnavailable"))
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        self.submit()
        return false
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
