import Foundation
import XCTest
@testable import TelegramApi

final class CustomServerCompatibilityTests: XCTestCase {
    private func word(_ bytes: Data, _ offset: Int) -> UInt32 {
        return bytes.subdata(in: offset ..< offset + 4).enumerated().reduce(0) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
    }

    func testPlainMessageAndRichFallbackUseServerConstructor() {
        for flags in [Int32(0), Int32(1 << 23)] {
            let (_, buffer, _) = Api.functions.messages.sendMessage(flags: flags, peer: .inputPeerSelf, replyTo: nil, message: "a", randomId: 42, replyMarkup: nil, entities: nil, scheduleDate: nil, scheduleRepeatPeriod: nil, sendAs: nil, quickReplyShortcut: nil, effect: nil, allowPaidStars: nil, suggestedPost: nil, richMessage: nil)
            let bytes = buffer.makeData()
            XCTAssertEqual(word(bytes, 0), 0x545cd15a)
            XCTAssertEqual(word(bytes, 4), 0)
            XCTAssertEqual(word(bytes, 8), 0x7da07ec9)
            XCTAssertEqual(bytes.count, 24)
            XCTAssertEqual(Array(bytes[12 ..< 16]), [1, 97, 0, 0])
        }
    }

    func testReplyKeepsLegacyLayoutAndCanBeReadAgain() {
        let reply = Api.InputReplyTo.inputReplyToMessage(.init(flags: 1 << 8, replyToMsgId: 42, topMsgId: nil, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        let buffer = Buffer()
        Api.serializeObject(reply, buffer: buffer, boxed: true)
        let bytes = buffer.makeData()
        XCTAssertEqual(word(bytes, 0), 0x3bd4b7c2)
        XCTAssertEqual(word(bytes, 4), 0)
        XCTAssertEqual(word(bytes, 8), 42)
        XCTAssertEqual(bytes.count, 12)
        XCTAssertNotNil(Api.parse(Buffer(data: bytes)) as? Api.InputReplyTo)
    }

    func testHistoryReplyHeaderFromServerParses() {
        let bytes = Data([0x66, 0xdd, 0x97, 0x1b, 0x10, 0, 0, 0, 42, 0, 0, 0])
        XCTAssertNotNil(Api.parse(Buffer(data: bytes)) as? Api.MessageReplyHeader)
    }
    func testNewsEnvelopePreservesProtocolBody() throws {
        let request = Api.functions.feed.getForYou(flags: 1, query: "Новости", limit: 30)
        let wrapped = wrapAstraGramNewsRequest(request)
        let reader = BufferReader(wrapped.1)
        XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0x735787a8))
        let connectionId = try XCTUnwrap(parseString(reader))
        XCTAssertTrue(connectionId.hasPrefix("astragram-news-v1:"))
        let payload = try XCTUnwrap(Data(base64Encoded: String(connectionId.dropFirst("astragram-news-v1:".count))))
        XCTAssertEqual(payload, request.1.makeData())
        XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0x4e455753))
        XCTAssertNil(reader.readInt32())
        XCTAssertEqual(word(payload, 0), 0x33b8e5eb)
    }
    func testPrivateMediaUsesAccountDatacenterAndPreservesCdnRouting() {
        for account in [1, 2] {
            for advertised in 1 ... 5 {
                XCTAssertEqual(astraGramMediaDatacenterId(advertised: advertised, account: account, isCdn: false), account)
                XCTAssertEqual(astraGramMediaDatacenterId(advertised: advertised, account: account, isCdn: true), advertised)
            }
        }
    }

}
