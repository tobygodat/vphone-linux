import Foundation
@_spi(Resources) import SwiftUI

public typealias SystemSoundID = UInt32
public typealias OSStatus = Int32
public let kSystemSoundID_Vibrate: SystemSoundID = 4095
public let kAudioServicesNoError: OSStatus = 0

private func play(_ call: String, _ sound: SystemSoundID, _ finished: (() -> Void)? = nil) {
    nonisolated(unsafe) let finished = finished
    let note = { @MainActor @Sendable in SideEffects.reached(call, "there is no sound or vibration") }
    if Thread.isMainThread { MainActor.assumeIsolated(note) } else { Task { @MainActor in note() } }
    if finished != nil { Task { @MainActor in finished?() } }
}
public func AudioServicesPlaySystemSound(_ sound: SystemSoundID) { play("AudioServicesPlaySystemSound", sound) }
public func AudioServicesPlayAlertSound(_ sound: SystemSoundID) { play("AudioServicesPlayAlertSound", sound) }
public func AudioServicesPlaySystemSoundWithCompletion(_ sound: SystemSoundID, _ completion: (() -> Void)?) {
    play("AudioServicesPlaySystemSoundWithCompletion", sound, completion)
}
public func AudioServicesPlayAlertSoundWithCompletion(_ sound: SystemSoundID, _ completion: (() -> Void)?) {
    play("AudioServicesPlayAlertSoundWithCompletion", sound, completion)
}
@discardableResult public func AudioServicesDisposeSystemSoundID(_ sound: SystemSoundID) -> OSStatus { kAudioServicesNoError }
