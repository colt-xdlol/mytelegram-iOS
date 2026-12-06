import TelegramCore

public enum AgentAction: CaseIterable {
    case chats
    case broadcast
    case channel
}

public enum AgentChatPreview: Equatable {
    case loading
    case ready(peers: [EnginePeer], hasMore: Bool, hasArchive: Bool)
    case unavailable
}
