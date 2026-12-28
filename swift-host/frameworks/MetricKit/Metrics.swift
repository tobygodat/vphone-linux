@_exported import Foundation
import os
@_spi(Resources) import SwiftUI

/// iOS hands an app its reports about a day later. None comes here, so no code outside this file makes any of these.
/// Every one can be written out.
open class MXMetric: NSObject, @unchecked Sendable {
    override init() {}
    open func jsonRepresentation() -> Data { Data("{}".utf8) }
    open func dictionaryRepresentation() -> [AnyHashable: Any] { [:] }
}

open class MXHistogramBucket<UnitType: Unit>: NSObject, @unchecked Sendable {
    public let bucketStart: Measurement<UnitType>, bucketEnd: Measurement<UnitType>, bucketCount: Int
    init(from bucketStart: Measurement<UnitType>, to bucketEnd: Measurement<UnitType>, count: Int) {
        (self.bucketStart, self.bucketEnd, bucketCount) = (bucketStart, bucketEnd, count)
    }
}
open class MXHistogram<UnitType: Unit>: NSObject, @unchecked Sendable {
    let buckets: [MXHistogramBucket<UnitType>]
    init(_ buckets: [MXHistogramBucket<UnitType>]) { self.buckets = buckets }
    open var totalBucketCount: Int { buckets.count }
    open var bucketEnumerator: NSEnumerator { NSArray(array: buckets).objectEnumerator() }
}
open class MXAverage<UnitType: Unit>: NSObject, @unchecked Sendable {
    public let averageMeasurement: Measurement<UnitType>, sampleCount: Int, standardDeviation: Double
    init(_ average: Measurement<UnitType>, samples: Int, deviation: Double) {
        (averageMeasurement, sampleCount, standardDeviation) = (average, samples, deviation)
    }
}
public final class MXUnitSignalBars: Dimension, @unchecked Sendable {
    public static let bars = MXUnitSignalBars(symbol: "bars", converter: UnitConverterLinear(coefficient: 1))
    public override class func baseUnit() -> Self { bars as! Self }
}
public final class MXUnitAveragePixelLuminance: Dimension, @unchecked Sendable {
    public static let apl = MXUnitAveragePixelLuminance(symbol: "apl", converter: UnitConverterLinear(coefficient: 1))
    public override class func baseUnit() -> Self { apl as! Self }
}

open class MXCPUMetric: MXMetric, @unchecked Sendable {
    public let cumulativeCPUTime: Measurement<UnitDuration>
    public let cumulativeCPUInstructions: Measurement<Unit>
    init(cumulativeCPUTime: Measurement<UnitDuration>, cumulativeCPUInstructions: Measurement<Unit>) {
        self.cumulativeCPUTime = cumulativeCPUTime
        self.cumulativeCPUInstructions = cumulativeCPUInstructions
    }
}

open class MXGPUMetric: MXMetric, @unchecked Sendable {
    public let cumulativeGPUTime: Measurement<UnitDuration>
    init(cumulativeGPUTime: Measurement<UnitDuration>) {
        self.cumulativeGPUTime = cumulativeGPUTime
    }
}

open class MXCellularConditionMetric: MXMetric, @unchecked Sendable {
    public let histogrammedCellularConditionTime: MXHistogram<MXUnitSignalBars>
    init(histogrammedCellularConditionTime: MXHistogram<MXUnitSignalBars>) {
        self.histogrammedCellularConditionTime = histogrammedCellularConditionTime
    }
}

open class MXAppRunTimeMetric: MXMetric, @unchecked Sendable {
    public let cumulativeForegroundTime: Measurement<UnitDuration>, cumulativeBackgroundTime: Measurement<UnitDuration>, cumulativeBackgroundAudioTime: Measurement<UnitDuration>, cumulativeBackgroundLocationTime: Measurement<UnitDuration>
    init(cumulativeForegroundTime: Measurement<UnitDuration>, cumulativeBackgroundTime: Measurement<UnitDuration>, cumulativeBackgroundAudioTime: Measurement<UnitDuration>, cumulativeBackgroundLocationTime: Measurement<UnitDuration>) {
        self.cumulativeForegroundTime = cumulativeForegroundTime
        self.cumulativeBackgroundTime = cumulativeBackgroundTime
        self.cumulativeBackgroundAudioTime = cumulativeBackgroundAudioTime
        self.cumulativeBackgroundLocationTime = cumulativeBackgroundLocationTime
    }
}

open class MXLocationActivityMetric: MXMetric, @unchecked Sendable {
    public let cumulativeBestAccuracyTime: Measurement<UnitDuration>, cumulativeBestAccuracyForNavigationTime: Measurement<UnitDuration>, cumulativeNearestTenMetersAccuracyTime: Measurement<UnitDuration>, cumulativeHundredMetersAccuracyTime: Measurement<UnitDuration>, cumulativeKilometerAccuracyTime: Measurement<UnitDuration>, cumulativeThreeKilometersAccuracyTime: Measurement<UnitDuration>
    init(cumulativeBestAccuracyTime: Measurement<UnitDuration>, cumulativeBestAccuracyForNavigationTime: Measurement<UnitDuration>, cumulativeNearestTenMetersAccuracyTime: Measurement<UnitDuration>, cumulativeHundredMetersAccuracyTime: Measurement<UnitDuration>, cumulativeKilometerAccuracyTime: Measurement<UnitDuration>, cumulativeThreeKilometersAccuracyTime: Measurement<UnitDuration>) {
        self.cumulativeBestAccuracyTime = cumulativeBestAccuracyTime
        self.cumulativeBestAccuracyForNavigationTime = cumulativeBestAccuracyForNavigationTime
        self.cumulativeNearestTenMetersAccuracyTime = cumulativeNearestTenMetersAccuracyTime
        self.cumulativeHundredMetersAccuracyTime = cumulativeHundredMetersAccuracyTime
        self.cumulativeKilometerAccuracyTime = cumulativeKilometerAccuracyTime
        self.cumulativeThreeKilometersAccuracyTime = cumulativeThreeKilometersAccuracyTime
    }
}

open class MXNetworkTransferMetric: MXMetric, @unchecked Sendable {
    public let cumulativeWifiUpload: Measurement<UnitInformationStorage>, cumulativeWifiDownload: Measurement<UnitInformationStorage>, cumulativeCellularUpload: Measurement<UnitInformationStorage>, cumulativeCellularDownload: Measurement<UnitInformationStorage>
    init(cumulativeWifiUpload: Measurement<UnitInformationStorage>, cumulativeWifiDownload: Measurement<UnitInformationStorage>, cumulativeCellularUpload: Measurement<UnitInformationStorage>, cumulativeCellularDownload: Measurement<UnitInformationStorage>) {
        self.cumulativeWifiUpload = cumulativeWifiUpload
        self.cumulativeWifiDownload = cumulativeWifiDownload
        self.cumulativeCellularUpload = cumulativeCellularUpload
        self.cumulativeCellularDownload = cumulativeCellularDownload
    }
}

open class MXAppLaunchMetric: MXMetric, @unchecked Sendable {
    public let histogrammedTimeToFirstDraw: MXHistogram<UnitDuration>, histogrammedApplicationResumeTime: MXHistogram<UnitDuration>, histogrammedOptimizedTimeToFirstDraw: MXHistogram<UnitDuration>, histogrammedExtendedLaunch: MXHistogram<UnitDuration>
    init(histogrammedTimeToFirstDraw: MXHistogram<UnitDuration>, histogrammedApplicationResumeTime: MXHistogram<UnitDuration>, histogrammedOptimizedTimeToFirstDraw: MXHistogram<UnitDuration>, histogrammedExtendedLaunch: MXHistogram<UnitDuration>) {
        self.histogrammedTimeToFirstDraw = histogrammedTimeToFirstDraw
        self.histogrammedApplicationResumeTime = histogrammedApplicationResumeTime
        self.histogrammedOptimizedTimeToFirstDraw = histogrammedOptimizedTimeToFirstDraw
        self.histogrammedExtendedLaunch = histogrammedExtendedLaunch
    }
}

open class MXAppResponsivenessMetric: MXMetric, @unchecked Sendable {
    public let histogrammedApplicationHangTime: MXHistogram<UnitDuration>
    init(histogrammedApplicationHangTime: MXHistogram<UnitDuration>) {
        self.histogrammedApplicationHangTime = histogrammedApplicationHangTime
    }
}

open class MXDiskIOMetric: MXMetric, @unchecked Sendable {
    public let cumulativeLogicalWrites: Measurement<UnitInformationStorage>
    init(cumulativeLogicalWrites: Measurement<UnitInformationStorage>) {
        self.cumulativeLogicalWrites = cumulativeLogicalWrites
    }
}

open class MXMemoryMetric: MXMetric, @unchecked Sendable {
    public let peakMemoryUsage: Measurement<UnitInformationStorage>
    public let averageSuspendedMemory: MXAverage<UnitInformationStorage>
    init(peakMemoryUsage: Measurement<UnitInformationStorage>, averageSuspendedMemory: MXAverage<UnitInformationStorage>) {
        self.peakMemoryUsage = peakMemoryUsage
        self.averageSuspendedMemory = averageSuspendedMemory
    }
}

open class MXDisplayMetric: MXMetric, @unchecked Sendable {
    public let averagePixelLuminance: MXAverage<MXUnitAveragePixelLuminance>?
    init(averagePixelLuminance: MXAverage<MXUnitAveragePixelLuminance>? = nil) {
        self.averagePixelLuminance = averagePixelLuminance
    }
}

open class MXAnimationMetric: MXMetric, @unchecked Sendable {
    public let scrollHitchTimeRatio: Measurement<Unit>, hitchTimeRatio: Measurement<Unit>
    init(scrollHitchTimeRatio: Measurement<Unit>, hitchTimeRatio: Measurement<Unit>) {
        self.scrollHitchTimeRatio = scrollHitchTimeRatio
        self.hitchTimeRatio = hitchTimeRatio
    }
}

open class MXForegroundExitData: NSObject, @unchecked Sendable {
    public let cumulativeNormalAppExitCount: Int, cumulativeMemoryResourceLimitExitCount: Int, cumulativeBadAccessExitCount: Int, cumulativeAbnormalExitCount: Int, cumulativeIllegalInstructionExitCount: Int, cumulativeAppWatchdogExitCount: Int
    init(cumulativeNormalAppExitCount: Int, cumulativeMemoryResourceLimitExitCount: Int, cumulativeBadAccessExitCount: Int, cumulativeAbnormalExitCount: Int, cumulativeIllegalInstructionExitCount: Int, cumulativeAppWatchdogExitCount: Int) {
        self.cumulativeNormalAppExitCount = cumulativeNormalAppExitCount
        self.cumulativeMemoryResourceLimitExitCount = cumulativeMemoryResourceLimitExitCount
        self.cumulativeBadAccessExitCount = cumulativeBadAccessExitCount
        self.cumulativeAbnormalExitCount = cumulativeAbnormalExitCount
        self.cumulativeIllegalInstructionExitCount = cumulativeIllegalInstructionExitCount
        self.cumulativeAppWatchdogExitCount = cumulativeAppWatchdogExitCount
    }
}

open class MXBackgroundExitData: NSObject, @unchecked Sendable {
    public let cumulativeNormalAppExitCount: Int, cumulativeMemoryResourceLimitExitCount: Int, cumulativeBadAccessExitCount: Int, cumulativeAbnormalExitCount: Int, cumulativeIllegalInstructionExitCount: Int, cumulativeAppWatchdogExitCount: Int, cumulativeCPUResourceLimitExitCount: Int, cumulativeMemoryPressureExitCount: Int, cumulativeSuspendedWithLockedFileExitCount: Int, cumulativeBackgroundTaskAssertionTimeoutExitCount: Int
    init(cumulativeNormalAppExitCount: Int, cumulativeMemoryResourceLimitExitCount: Int, cumulativeBadAccessExitCount: Int, cumulativeAbnormalExitCount: Int, cumulativeIllegalInstructionExitCount: Int, cumulativeAppWatchdogExitCount: Int, cumulativeCPUResourceLimitExitCount: Int, cumulativeMemoryPressureExitCount: Int, cumulativeSuspendedWithLockedFileExitCount: Int, cumulativeBackgroundTaskAssertionTimeoutExitCount: Int) {
        self.cumulativeNormalAppExitCount = cumulativeNormalAppExitCount
        self.cumulativeMemoryResourceLimitExitCount = cumulativeMemoryResourceLimitExitCount
        self.cumulativeBadAccessExitCount = cumulativeBadAccessExitCount
        self.cumulativeAbnormalExitCount = cumulativeAbnormalExitCount
        self.cumulativeIllegalInstructionExitCount = cumulativeIllegalInstructionExitCount
        self.cumulativeAppWatchdogExitCount = cumulativeAppWatchdogExitCount
        self.cumulativeCPUResourceLimitExitCount = cumulativeCPUResourceLimitExitCount
        self.cumulativeMemoryPressureExitCount = cumulativeMemoryPressureExitCount
        self.cumulativeSuspendedWithLockedFileExitCount = cumulativeSuspendedWithLockedFileExitCount
        self.cumulativeBackgroundTaskAssertionTimeoutExitCount = cumulativeBackgroundTaskAssertionTimeoutExitCount
    }
}

open class MXAppExitMetric: MXMetric, @unchecked Sendable {
    public let foregroundExitData: MXForegroundExitData
    public let backgroundExitData: MXBackgroundExitData
    init(foregroundExitData: MXForegroundExitData, backgroundExitData: MXBackgroundExitData) {
        self.foregroundExitData = foregroundExitData
        self.backgroundExitData = backgroundExitData
    }
}

open class MXDiskSpaceUsageMetric: MXMetric, @unchecked Sendable {
    public let totalBinaryFileSize: Measurement<UnitInformationStorage>, totalDataFileSize: Measurement<UnitInformationStorage>, totalCacheFolderSize: Measurement<UnitInformationStorage>, totalCloneSize: Measurement<UnitInformationStorage>, totalDiskSpaceUsedSize: Measurement<UnitInformationStorage>, totalDiskSpaceCapacity: Measurement<UnitInformationStorage>
    public let totalBinaryFileCount: Int, totalDataFileCount: Int
    init(totalBinaryFileSize: Measurement<UnitInformationStorage>, totalDataFileSize: Measurement<UnitInformationStorage>, totalCacheFolderSize: Measurement<UnitInformationStorage>, totalCloneSize: Measurement<UnitInformationStorage>, totalDiskSpaceUsedSize: Measurement<UnitInformationStorage>, totalDiskSpaceCapacity: Measurement<UnitInformationStorage>, totalBinaryFileCount: Int, totalDataFileCount: Int) {
        self.totalBinaryFileSize = totalBinaryFileSize
        self.totalDataFileSize = totalDataFileSize
        self.totalCacheFolderSize = totalCacheFolderSize
        self.totalCloneSize = totalCloneSize
        self.totalDiskSpaceUsedSize = totalDiskSpaceUsedSize
        self.totalDiskSpaceCapacity = totalDiskSpaceCapacity
        self.totalBinaryFileCount = totalBinaryFileCount
        self.totalDataFileCount = totalDataFileCount
    }
}

open class MXSignpostIntervalData: NSObject, @unchecked Sendable {
    public let histogrammedSignpostDuration: MXHistogram<UnitDuration>
    public let cumulativeCPUTime: Measurement<UnitDuration>?
    public let averageMemory: MXAverage<UnitInformationStorage>?
    public let cumulativeLogicalWrites: Measurement<UnitInformationStorage>?
    public let cumulativeHitchTimeRatio: Measurement<Unit>?
    init(histogrammedSignpostDuration: MXHistogram<UnitDuration>, cumulativeCPUTime: Measurement<UnitDuration>? = nil, averageMemory: MXAverage<UnitInformationStorage>? = nil, cumulativeLogicalWrites: Measurement<UnitInformationStorage>? = nil, cumulativeHitchTimeRatio: Measurement<Unit>? = nil) {
        self.histogrammedSignpostDuration = histogrammedSignpostDuration
        self.cumulativeCPUTime = cumulativeCPUTime
        self.averageMemory = averageMemory
        self.cumulativeLogicalWrites = cumulativeLogicalWrites
        self.cumulativeHitchTimeRatio = cumulativeHitchTimeRatio
    }
}

open class MXSignpostMetric: MXMetric, @unchecked Sendable {
    public let signpostName: String, signpostCategory: String
    public let signpostIntervalData: MXSignpostIntervalData?
    public let totalCount: Int
    init(signpostName: String, signpostCategory: String, signpostIntervalData: MXSignpostIntervalData? = nil, totalCount: Int) {
        self.signpostName = signpostName
        self.signpostCategory = signpostCategory
        self.signpostIntervalData = signpostIntervalData
        self.totalCount = totalCount
    }
}

open class MXMetaData: MXMetric, @unchecked Sendable {
    public let regionFormat: String, osVersion: String, deviceType: String, applicationBuildVersion: String, platformArchitecture: String, bundleIdentifier: String
    public let lowPowerModeEnabled: Bool, isTestFlightApp: Bool
    public let pid: pid_t
    init(regionFormat: String, osVersion: String, deviceType: String, applicationBuildVersion: String, platformArchitecture: String, bundleIdentifier: String, lowPowerModeEnabled: Bool, isTestFlightApp: Bool, pid: pid_t) {
        self.regionFormat = regionFormat
        self.osVersion = osVersion
        self.deviceType = deviceType
        self.applicationBuildVersion = applicationBuildVersion
        self.platformArchitecture = platformArchitecture
        self.bundleIdentifier = bundleIdentifier
        self.lowPowerModeEnabled = lowPowerModeEnabled
        self.isTestFlightApp = isTestFlightApp
        self.pid = pid
    }
}

/// What iOS measured in a day.
open class MXMetricPayload: MXMetric, @unchecked Sendable {
    public let latestApplicationVersion: String
    public let includesMultipleApplicationVersions: Bool
    public let timeStampBegin: Date, timeStampEnd: Date
    public let cpuMetrics: MXCPUMetric?
    public let gpuMetrics: MXGPUMetric?
    public let cellularConditionMetrics: MXCellularConditionMetric?
    public let applicationTimeMetrics: MXAppRunTimeMetric?
    public let locationActivityMetrics: MXLocationActivityMetric?
    public let networkTransferMetrics: MXNetworkTransferMetric?
    public let applicationLaunchMetrics: MXAppLaunchMetric?
    public let applicationResponsivenessMetrics: MXAppResponsivenessMetric?
    public let diskIOMetrics: MXDiskIOMetric?
    public let memoryMetrics: MXMemoryMetric?
    public let displayMetrics: MXDisplayMetric?
    public let animationMetrics: MXAnimationMetric?
    public let applicationExitMetrics: MXAppExitMetric?
    public let diskSpaceUsageMetrics: MXDiskSpaceUsageMetric?
    public let signpostMetrics: [MXSignpostMetric]?
    public let metaData: MXMetaData?
    init(latestApplicationVersion: String, includesMultipleApplicationVersions: Bool, timeStampBegin: Date, timeStampEnd: Date, cpuMetrics: MXCPUMetric? = nil, gpuMetrics: MXGPUMetric? = nil, cellularConditionMetrics: MXCellularConditionMetric? = nil, applicationTimeMetrics: MXAppRunTimeMetric? = nil, locationActivityMetrics: MXLocationActivityMetric? = nil, networkTransferMetrics: MXNetworkTransferMetric? = nil, applicationLaunchMetrics: MXAppLaunchMetric? = nil, applicationResponsivenessMetrics: MXAppResponsivenessMetric? = nil, diskIOMetrics: MXDiskIOMetric? = nil, memoryMetrics: MXMemoryMetric? = nil, displayMetrics: MXDisplayMetric? = nil, animationMetrics: MXAnimationMetric? = nil, applicationExitMetrics: MXAppExitMetric? = nil, diskSpaceUsageMetrics: MXDiskSpaceUsageMetric? = nil, signpostMetrics: [MXSignpostMetric]? = nil, metaData: MXMetaData? = nil) {
        self.latestApplicationVersion = latestApplicationVersion
        self.includesMultipleApplicationVersions = includesMultipleApplicationVersions
        self.timeStampBegin = timeStampBegin
        self.timeStampEnd = timeStampEnd
        self.cpuMetrics = cpuMetrics
        self.gpuMetrics = gpuMetrics
        self.cellularConditionMetrics = cellularConditionMetrics
        self.applicationTimeMetrics = applicationTimeMetrics
        self.locationActivityMetrics = locationActivityMetrics
        self.networkTransferMetrics = networkTransferMetrics
        self.applicationLaunchMetrics = applicationLaunchMetrics
        self.applicationResponsivenessMetrics = applicationResponsivenessMetrics
        self.diskIOMetrics = diskIOMetrics
        self.memoryMetrics = memoryMetrics
        self.displayMetrics = displayMetrics
        self.animationMetrics = animationMetrics
        self.applicationExitMetrics = applicationExitMetrics
        self.diskSpaceUsageMetrics = diskSpaceUsageMetrics
        self.signpostMetrics = signpostMetrics
        self.metaData = metaData
    }
}
