@_exported import Foundation
import os
@_spi(Resources) import SwiftUI

open class MXCallStackTree: NSObject, @unchecked Sendable {
    override init() {}
    open func jsonRepresentation() -> Data { Data("{}".utf8) }
}

open class MXCrashDiagnosticObjectiveCExceptionReason: MXMetric, @unchecked Sendable {
    public let composedMessage: String, formatString: String
    public let arguments: [String]
    public let exceptionType: String, className: String, exceptionName: String
    init(composedMessage: String, formatString: String, arguments: [String], exceptionType: String, className: String, exceptionName: String) {
        self.composedMessage = composedMessage
        self.formatString = formatString
        self.arguments = arguments
        self.exceptionType = exceptionType
        self.className = className
        self.exceptionName = exceptionName
    }
}

open class MXSignpostRecord: MXMetric, @unchecked Sendable {
    public let subsystem: String, category: String, name: String
    public let beginTimeStamp: Date
    public let endTimeStamp: Date?
    public let duration: Measurement<UnitDuration>?
    public let isInterval: Bool
    init(subsystem: String, category: String, name: String, beginTimeStamp: Date, endTimeStamp: Date? = nil, duration: Measurement<UnitDuration>? = nil, isInterval: Bool) {
        self.subsystem = subsystem
        self.category = category
        self.name = name
        self.beginTimeStamp = beginTimeStamp
        self.endTimeStamp = endTimeStamp
        self.duration = duration
        self.isInterval = isInterval
    }
}

/// One fault that iOS noted: a crash, a hang, or too much work.
open class MXDiagnostic: MXMetric, @unchecked Sendable {
    public let metaData: MXMetaData, applicationVersion: String, signpostData: [MXSignpostRecord]?, callStackTree = MXCallStackTree()
    init(metaData: MXMetaData, applicationVersion: String, signpostData: [MXSignpostRecord]? = nil) {
        (self.metaData, self.applicationVersion, self.signpostData) = (metaData, applicationVersion, signpostData)
    }
}

open class MXCPUExceptionDiagnostic: MXDiagnostic, @unchecked Sendable {
    public let totalCPUTime: Measurement<UnitDuration>, totalSampledTime: Measurement<UnitDuration>
    init(totalCPUTime: Measurement<UnitDuration>, totalSampledTime: Measurement<UnitDuration>, metaData: MXMetaData, applicationVersion: String) {
        self.totalCPUTime = totalCPUTime
        self.totalSampledTime = totalSampledTime
        super.init(metaData: metaData, applicationVersion: applicationVersion)
    }
}

open class MXDiskWriteExceptionDiagnostic: MXDiagnostic, @unchecked Sendable {
    public let totalWritesCaused: Measurement<UnitInformationStorage>
    init(totalWritesCaused: Measurement<UnitInformationStorage>, metaData: MXMetaData, applicationVersion: String) {
        self.totalWritesCaused = totalWritesCaused
        super.init(metaData: metaData, applicationVersion: applicationVersion)
    }
}

open class MXHangDiagnostic: MXDiagnostic, @unchecked Sendable {
    public let hangDuration: Measurement<UnitDuration>
    init(hangDuration: Measurement<UnitDuration>, metaData: MXMetaData, applicationVersion: String) {
        self.hangDuration = hangDuration
        super.init(metaData: metaData, applicationVersion: applicationVersion)
    }
}

open class MXAppLaunchDiagnostic: MXDiagnostic, @unchecked Sendable {
    public let launchDuration: Measurement<UnitDuration>
    init(launchDuration: Measurement<UnitDuration>, metaData: MXMetaData, applicationVersion: String) {
        self.launchDuration = launchDuration
        super.init(metaData: metaData, applicationVersion: applicationVersion)
    }
}

open class MXCrashDiagnostic: MXDiagnostic, @unchecked Sendable {
    public let terminationReason: String?, virtualMemoryRegionInfo: String?
    public let exceptionType: NSNumber?, exceptionCode: NSNumber?, signal: NSNumber?
    public let exceptionReason: MXCrashDiagnosticObjectiveCExceptionReason?
    init(terminationReason: String?, virtualMemoryRegionInfo: String?, exceptionType: NSNumber?, exceptionCode: NSNumber?, signal: NSNumber?, exceptionReason: MXCrashDiagnosticObjectiveCExceptionReason?, metaData: MXMetaData, applicationVersion: String) {
        self.terminationReason = terminationReason
        self.virtualMemoryRegionInfo = virtualMemoryRegionInfo
        self.exceptionType = exceptionType
        self.exceptionCode = exceptionCode
        self.signal = signal
        self.exceptionReason = exceptionReason
        super.init(metaData: metaData, applicationVersion: applicationVersion)
    }
}

/// The faults that iOS noted in a day.
open class MXDiagnosticPayload: MXMetric, @unchecked Sendable {
    public let timeStampBegin: Date, timeStampEnd: Date
    public let cpuExceptionDiagnostics: [MXCPUExceptionDiagnostic]?
    public let diskWriteExceptionDiagnostics: [MXDiskWriteExceptionDiagnostic]?
    public let hangDiagnostics: [MXHangDiagnostic]?
    public let appLaunchDiagnostics: [MXAppLaunchDiagnostic]?
    public let crashDiagnostics: [MXCrashDiagnostic]?
    init(timeStampBegin: Date, timeStampEnd: Date, cpuExceptionDiagnostics: [MXCPUExceptionDiagnostic]? = nil, diskWriteExceptionDiagnostics: [MXDiskWriteExceptionDiagnostic]? = nil, hangDiagnostics: [MXHangDiagnostic]? = nil, appLaunchDiagnostics: [MXAppLaunchDiagnostic]? = nil, crashDiagnostics: [MXCrashDiagnostic]? = nil) {
        self.timeStampBegin = timeStampBegin
        self.timeStampEnd = timeStampEnd
        self.cpuExceptionDiagnostics = cpuExceptionDiagnostics
        self.diskWriteExceptionDiagnostics = diskWriteExceptionDiagnostics
        self.hangDiagnostics = hangDiagnostics
        self.appLaunchDiagnostics = appLaunchDiagnostics
        self.crashDiagnostics = crashDiagnostics
    }
}

public protocol MXMetricManagerSubscriber: NSObjectProtocol {
    func didReceive(_ payloads: [MXMetricPayload])
    func didReceive(_ payloads: [MXDiagnosticPayload])
}
extension MXMetricManagerSubscriber {
    public func didReceive(_ payloads: [MXMetricPayload]) {}
    public func didReceive(_ payloads: [MXDiagnosticPayload]) {}
}

/// Takes subscribers and never has a report for them.
open class MXMetricManager: NSObject, @unchecked Sendable {
    public static let shared = MXMetricManager()
    open var pastPayloads: [MXMetricPayload] { [] }
    open var pastDiagnosticPayloads: [MXDiagnosticPayload] { [] }
    open func add(_ subscriber: any MXMetricManagerSubscriber) {
        let (call, note) = ("MXMetricManager.add", "nothing is measured, so no report comes")
        if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
            DispatchQueue.main.async { SideEffects.reached(call, note) }
        }
    }
    open func remove(_ subscriber: any MXMetricManagerSubscriber) {}
    open class func makeLogHandle(category: String) -> OSLog { OSLog(subsystem: "com.apple.metrickit.log", category: category) }
}

/// Signposts do nothing.
public func mxSignpost(_ type: OSSignpostType, dso: UnsafeRawPointer? = nil, log: OSLog, name: StaticString, signpostID: OSSignpostID = .exclusive) {}
