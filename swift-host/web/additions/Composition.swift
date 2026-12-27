import Foundation
import WebFoundation

/// Pieces of other assets, one after another. Only the length is kept, because no movie plays here.
open class AVComposition: AVAsset, @unchecked Sendable {
    fileprivate var length = CMTime.zero
    public override var duration: CMTime { length }
}

open class AVMutableComposition: AVComposition, @unchecked Sendable {
    public init() { super.init(url: URL(fileURLWithPath: "/dev/null")) }

    open func insertTimeRange(_ timeRange: CMTimeRange, of asset: AVAsset, at startTime: CMTime) throws {
        _vphoneReport("AVMutableComposition", "it plays nothing")
        let end = startTime + timeRange.duration
        if end.isValid, end > length { length = end }
    }
}
