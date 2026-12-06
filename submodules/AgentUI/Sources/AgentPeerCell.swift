import UIKit
import AccountContext
import AvatarNode
import Display
import LocalizedPeerData
import Postbox
import TelegramCore
import TelegramPresentationData

final class AgentPeerCell: UITableViewCell {
    private let avatar = AvatarNode(font: Font.regular(16))
    private let title = UILabel()
    private let subtitle = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.selectionStyle = .none
        self.contentView.addSubview(self.avatar.view)
        self.title.font = Font.medium(16)
        self.title.lineBreakMode = .byTruncatingTail
        self.subtitle.font = Font.regular(12)
        self.contentView.addSubview(self.title)
        self.contentView.addSubview(self.subtitle)
        self.isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(context: AccountContext, presentationData: PresentationData, strings: AgentStrings, peer: EnginePeer?, archive: Bool) {
        let theme = presentationData.theme
        self.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.title.textColor = theme.list.itemPrimaryTextColor
        self.subtitle.textColor = theme.list.itemSecondaryTextColor
        var image: AvatarNodeImageOverride?
        if archive {
            image = .archivedChatsIcon(hiddenByDefault: false)
            self.title.text = strings.text("Archive")
            self.subtitle.text = strings.text("ArchivedChats")
        } else if let peer {
            self.title.text = peer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            if peer.id == context.account.peerId { image = .savedMessagesIcon }
            else if peer.isDeleted { image = .deletedIcon }
            switch peer {
            case let .user(user): self.subtitle.text = strings.text(user.botInfo == nil ? "PrivateChat" : "Bot")
            case .legacyGroup, .community: self.subtitle.text = strings.text("Group")
            case let .channel(channel):
                if case .broadcast = channel.info { self.subtitle.text = strings.text("ChannelType") }
                else { self.subtitle.text = strings.text("Group") }
            case .secretChat: self.subtitle.text = strings.text("PrivateChat")
            }
        }
        self.avatar.setPeer(context: context, theme: theme, peer: peer, overrideImage: image, synchronousLoad: false, displayDimensions: CGSize(width: 40, height: 40))
        self.accessibilityLabel = [self.title.text, self.subtitle.text].compactMap { $0 }.joined(separator: ", ")
        self.setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        self.avatar.frame = CGRect(x: 16, y: (self.contentView.bounds.height - 40) / 2, width: 40, height: 40)
        let width = max(0, self.contentView.bounds.width - 84)
        self.title.frame = CGRect(x: 68, y: 9, width: width, height: 20)
        self.subtitle.frame = CGRect(x: 68, y: 31, width: width, height: 16)
    }
}
