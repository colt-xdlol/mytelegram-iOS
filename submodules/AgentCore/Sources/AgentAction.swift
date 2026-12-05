public enum AgentAction: CaseIterable {
    case chats
    case broadcast
    case channel
}

public enum AgentChatPreview: Equatable {
    case loading
    case ready(titles: [String], hasMore: Bool)
    case unavailable
}
