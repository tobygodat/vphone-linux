import CoreMedia
import Foundation

public typealias CMPersistentTrackID = Int32
public let kCMPersistentTrackID_Invalid: CMPersistentTrackID = 0

/// Films put one after another. Its length is the end of the last one.
open class AVComposition: AVAsset, @unchecked Sendable {
    fileprivate var total = 0.0
    fileprivate init() { super.init(source: URL(fileURLWithPath: "/dev/null")) }
    override var length: Double? { total }
}
open class AVMutableComposition: AVComposition, @unchecked Sendable {
    public override init() { super.init() }

    /// What comes after the place moves back. A gap before it stays empty.
    open func insertTimeRange(_ timeRange: CMTimeRange, of asset: AVAsset, at startTime: CMTime) throws {
        guard asset.length != nil, timeRange.duration.isNumeric, startTime.isNumeric else { throw URLError(.cannotDecodeContentData) }
        total = max(total, startTime.seconds) + timeRange.duration.seconds
    }
    open func insertEmptyTimeRange(_ timeRange: CMTimeRange) {
        if timeRange.start.isNumeric, timeRange.start.seconds < total { total += timeRange.duration.seconds }
    }
    open func removeTimeRange(_ timeRange: CMTimeRange) { total -= max(0, min(total, timeRange.end.seconds) - timeRange.start.seconds) }
}
