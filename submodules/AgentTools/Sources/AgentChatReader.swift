import AgentCore
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

public func agentChatPreview(engine: TelegramEngine, presentationData: PresentationData) -> Signal<AgentChatPreview, NoError> {
    let count = 100
    return combineLatest(
        engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: count + 1),
        engine.messages.chatListPeers(group: .archive, filterPredicate: nil, count: 1)
    )
    |> take(1)
    |> map { root, archive -> AgentChatPreview in
        return .ready(peers: Array(root.0.prefix(count)), hasMore: root.1 || root.0.count > count, hasArchive: !archive.0.isEmpty)
    }
    |> timeout(5.0, queue: .mainQueue(), alternate: .single(.unavailable))
}
