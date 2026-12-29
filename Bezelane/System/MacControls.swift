import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps

struct Battery {
    let percent: Int
    let status: String
    let charging: Bool

    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = data[kIOPSCurrentCapacityKey] as? Int,
                  let capacity = data[kIOPSMaxCapacityKey] as? Int, capacity > 0 else { continue }
            let charging = data[kIOPSIsChargingKey] as? Bool == true
            let pluggedIn = data[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let status = charging ? "Charging" : (pluggedIn ? "Power adapter" : "On battery")
            return Battery(percent: 100 * current / capacity, status: status, charging: charging)
        }
        return nil
    }
}

// Resolve optional macOS frameworks at runtime so missing functions disable just their controls.
enum MacControls {
    private static func symbol<T>(_ framework: String, _ name: String, as type: T.Type) -> T? {
        let path = "/System/Library/PrivateFrameworks/\(framework).framework/\(framework)"
        guard let handle = dlopen(path, RTLD_LAZY), let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    private static let getLight = symbol("DisplayServices", "DisplayServicesGetBrightness",
        as: (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self)
    private static let setLight = symbol("DisplayServices", "DisplayServicesSetBrightness",
        as: (@convention(c) (UInt32, Float) -> Int32).self)
    static let sendMedia = symbol("MediaRemote", "MRMediaRemoteSendCommand",
        as: (@convention(c) (Int32, CFDictionary?) -> Bool).self)

    nonisolated enum Playback: Int32, Sendable { case toggle = 2, next = 4, previous = 5 }

    private static var display: CGDirectDisplayID {
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32, CGDisplayIsBuiltin(id) != 0 {
                return id
            }
        }
        return CGMainDisplayID()
    }

    static var brightness: Float? {
        get {
            var value: Float = 0
            guard setLight != nil, getLight?(display, &value) == 0 else { return nil }
            return value
        }
        set { if let newValue { _ = setLight?(display, newValue) } }
    }

    private static var output: AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device: AudioDeviceID = 0
        var size: UInt32 = 4
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    // Both scalar volume and mute use four-byte Core Audio properties.
    private static func audio(_ selector: AudioObjectPropertySelector, write: UInt32? = nil) -> UInt32? {
        let device = output
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var writable = DarwinBoolean(false)
        guard device != 0, AudioObjectIsPropertySettable(device, &address, &writable) == noErr,
              writable.boolValue else { return nil }
        var size: UInt32 = 4
        if var write {
            guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &write) == noErr else { return nil }
            return write
        }
        var value: UInt32 = 0
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static var volume: Float? {
        get { audio(kAudioHardwareServiceDeviceProperty_VirtualMainVolume).map(Float.init(bitPattern:)) }
        set { if let newValue { _ = audio(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, write: newValue.bitPattern) } }
    }

    static var muted: Bool? {
        get { audio(kAudioDevicePropertyMute).map { $0 != 0 } }
        set { if let newValue { _ = audio(kAudioDevicePropertyMute, write: newValue ? 1 : 0) } }
    }
}
