import UIKit
import AgentCore
import AppBundle
import ComponentFlow
import GlassBackgroundComponent
import NavigationBarComponent

struct AgentStrings: Equatable {
    let languageCode: String

    func text(_ key: String) -> String {
        let appBundle = getAppBundle()
        let language = self.languageCode.lowercased().hasPrefix("ru") ? "ru" : "en"
        let localizedBundle = appBundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
        let englishBundle = appBundle.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
        let key = "Agent." + key
        let fallback = englishBundle?.localizedString(forKey: key, value: nil, table: nil)
        return localizedBundle?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback ?? key
    }
}

extension AgentAction {
    var localizationKey: String {
        switch self {
        case .chats: return "Chats"
        case .broadcast: return "Broadcast"
        case .channel: return "Channel"
        }
    }

    var symbol: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .broadcast: return "paperplane"
        case .channel: return "newspaper"
        }
    }
}

public final class AgentButton: Component {
    private let strings: AgentStrings
    private let accent: UIColor
    private let opaqueBackground: UIColor
    private let open: (UIView, AgentAction?) -> Void

    public init(languageCode: String, accent: UIColor, opaqueBackground: UIColor, open: @escaping (UIView, AgentAction?) -> Void) {
        self.strings = AgentStrings(languageCode: languageCode)
        self.accent = accent
        self.opaqueBackground = opaqueBackground
        self.open = open
    }

    public static func == (lhs: AgentButton, rhs: AgentButton) -> Bool {
        return lhs.strings == rhs.strings && lhs.accent == rhs.accent && lhs.opaqueBackground == rhs.opaqueBackground
    }

    public final class View: UIButton, UIContextMenuInteractionDelegate {
        private let artwork = UIView()
        private let glass = GlassBackgroundView(frame: .zero)
        private let icon = UIImageView(image: UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)))
        private let activityDot = UIView()
        private var component: AgentButton?

        public override init(frame: CGRect) {
            super.init(frame: frame)
            self.artwork.isUserInteractionEnabled = false
            self.glass.isUserInteractionEnabled = false
            self.icon.isUserInteractionEnabled = false
            self.activityDot.isUserInteractionEnabled = false
            self.activityDot.layer.cornerRadius = 3.0
            self.activityDot.isHidden = true
            self.addSubview(self.artwork)
            self.artwork.addSubview(self.glass)
            self.artwork.addSubview(self.icon)
            self.artwork.addSubview(self.activityDot)
            self.isAccessibilityElement = true
            self.accessibilityTraits = .button
            self.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
            self.addInteraction(UIContextMenuInteraction(delegate: self))
            NotificationCenter.default.addObserver(self, selector: #selector(self.updateTransparency), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.updateTransparency), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        }

        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func updateTransparency() {
            let opaque = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
            self.glass.isHidden = opaque
            self.artwork.backgroundColor = opaque ? self.component?.opaqueBackground : .clear
        }

        @objc private func tapped() {
            self.component?.open(self, nil)
        }

        func setBusy(_ busy: Bool) {
            self.activityDot.isHidden = !busy
            self.accessibilityValue = busy ? self.component?.strings.text("Reading") : nil
        }

        public override var isHighlighted: Bool {
            didSet {
                guard self.isHighlighted != oldValue else {
                    return
                }
                let pressed = self.isHighlighted
                if UIAccessibility.isReduceMotionEnabled {
                    self.artwork.transform = .identity
                    self.icon.alpha = pressed ? 0.65 : 1.0
                } else {
                    self.icon.alpha = 1.0
                    UIView.animate(withDuration: pressed ? 0.18 : 0.36, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                        self.artwork.transform = pressed ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
                    }
                }
            }
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            self.artwork.bounds = self.bounds
            self.artwork.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            self.artwork.layer.cornerRadius = self.bounds.height / 2.0
            self.glass.frame = self.bounds
            self.icon.frame = self.bounds.insetBy(dx: 10, dy: 10)
            self.icon.contentMode = .center
            self.activityDot.frame = CGRect(x: self.bounds.width - 12, y: 7, width: 6, height: 6)
        }

        public func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let component = self.component else {
                return nil
            }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(children: AgentAction.allCases.map { action in
                    UIAction(title: component.strings.text(action.localizationKey), image: UIImage(systemName: action.symbol)) { [weak self] _ in
                        guard let self else {
                            return
                        }
                        self.component?.open(self, action)
                    }
                })
            }
        }

        func update(component: AgentButton, environment: NavigationButtonEnvironment, size: CGSize, transition: ComponentTransition) {
            self.component = component
            self.icon.tintColor = component.accent
            self.activityDot.backgroundColor = component.accent
            self.accessibilityLabel = component.strings.text("Title")
            self.accessibilityHint = component.strings.text("OpenHint")
            self.glass.update(size: size, cornerRadius: size.height / 2.0, isDark: environment.theme.overallDarkAppearance, tintColor: environment.glassTint, isInteractive: true, transition: transition)
            self.updateTransparency()
        }
    }

    public func makeView() -> View {
        return View(frame: .zero)
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<NavigationButtonEnvironment>, transition: ComponentTransition) -> CGSize {
        view.update(component: self, environment: environment[NavigationButtonEnvironment.self].value, size: availableSize, transition: transition)
        return availableSize
    }
}
