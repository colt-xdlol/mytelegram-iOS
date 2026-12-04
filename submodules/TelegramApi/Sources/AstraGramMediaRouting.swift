import Foundation

/// AstraGram advertises legacy media DC IDs, served by the account's private cluster.
public func astraGramMediaDatacenterId(advertised: Int, account: Int, isCdn: Bool) -> Int {
    return isCdn ? advertised : account
}
