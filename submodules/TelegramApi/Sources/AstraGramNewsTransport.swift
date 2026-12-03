import Foundation

/// Carry private News RPCs through SessionServer versions with a fixed constructor registry.
/// The backend validates the six supported request IDs and preserves the authenticated caller.
public func wrapAstraGramNewsRequest<T>(_ request: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<T>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: 0xdd289f8e))
    serializeString("astragram-news-v1:" + request.1.makeData().base64EncodedString(), buffer: buffer, boxed: false)
    buffer.appendInt32(Int32(bitPattern: 0xc4f9186b))
    return (request.0, buffer, request.2)
}
