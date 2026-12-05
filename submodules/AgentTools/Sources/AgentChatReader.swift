import AgentCore
import LocalizedPeerData
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

public func agentChatPreview(engine: TelegramEngine, presentationData: PresentationData) -> Signal<AgentChatPreview, NoError> {
    let count = 30
    return engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: count + 1)
    |> take(1)
    |> map { peers, hasMore -> AgentChatPreview in
        let titles = peers.prefix(count).compactMap { peer -> String? in
            let title = peer.id == engine.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            return title.isEmpty ? nil : title
        }
        return .ready(titles: titles, hasMore: hasMore || peers.count > count)
    }
    |> timeout(5.0, queue: .mainQueue(), alternate: .single(.unavailable))
}
