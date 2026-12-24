import Foundation
import AudioToolbox

/// Does what the music buttons on the phone ask.
enum MacControls {
    /// Returns what to tell the user if this version of macOS can't do it.
    static func perform(_ command: String) -> String? {
        switch command {
        case "play": return press(2)
        case "next": return press(4)
        case "prev": return press(5)
        case "louder": return changeVolume(by: 1.0 / 16) // the same step as the volume keys
        case "quieter": return changeVolume(by: -1.0 / 16)
        default: return nil // sent by a newer phone app
        }
    }

    // MARK: - Player

    /// Sends a command to whatever is playing, as Control Center does. This is a private part of
    /// macOS, so it could stop working in an update. The public way, pressing the media keys,
    /// needs a permission that lets an app control the whole Mac.
    private static let sendCommand: (@convention(c) (Int32, CFDictionary?) -> Bool)? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let library = dlopen(path, RTLD_NOW),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Int32, CFDictionary?) -> Bool).self)
    }()

    private static func press(_ button: Int32) -> String? {
        guard let sendCommand else { return "This version of macOS doesn't accept music commands" }
        _ = sendCommand(button, nil) // always answers true, so there's nothing to check
        return nil
    }

    // MARK: - Volume

    private static func changeVolume(by step: Float32) -> String? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return "Your Mac has no sound output"
        }

        address.mSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        address.mScope = kAudioObjectPropertyScopeOutput
        var volume: Float32 = 0
        size = UInt32(MemoryLayout.size(ofValue: volume))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else {
            return "The volume of your Mac's current speakers can't be changed from here"
        }
        volume = min(max(volume + step, 0), 1)
        guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &volume) == noErr else {
            return "The volume of your Mac's current speakers can't be changed from here"
        }

        // Like the keys, turning it up also turns off mute.
        if step > 0 {
            address.mSelector = kAudioDevicePropertyMute
            var muted: UInt32 = 0
            _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: muted)), &muted)
        }
        return nil
    }
}
