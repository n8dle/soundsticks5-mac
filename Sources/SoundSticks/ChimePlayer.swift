import AVFoundation
import CoreAudio
import Foundation

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isBuiltIn: Bool
}

/// Plays a short low tone into the wired output to wake the speakers' AUX input.
/// The audio engine exists only while the tone plays.
@MainActor
final class ChimePlayer {
    private var engine: AVAudioEngine?

    func play(deviceUID: String, frequency: Double, levelDB: Double, duration: Double) async {
        stop()
        let device = Self.resolveDevice(uid: deviceUID)
        let engine = AVAudioEngine()
        if let device, let unit = engine.outputNode.audioUnit {
            var id = device.id
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = engine.outputNode.inputFormat(forBus: 0)
        let sampleRate = format.sampleRate > 0 ? format.sampleRate : 48_000
        let amplitude = Float(pow(10, levelDB / 20))
        let total = Int(duration * sampleRate)
        let fade = Int(min(0.3, duration / 4) * sampleRate)
        let step = 2 * Double.pi * frequency / sampleRate
        var phase = 0.0
        var index = 0

        let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let source = AVAudioSourceNode(format: mono) { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            for frame in 0..<Int(frameCount) {
                var sample: Float = 0
                if index < total {
                    let envelope = Float(min(1, Double(min(index, total - index)) / Double(max(fade, 1))))
                    sample = amplitude * envelope * Float(sin(phase))
                    phase += step
                    index += 1
                }
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: mono)
        do {
            try engine.start()
        } catch {
            Log.info("Chime: engine start failed: \(error.localizedDescription)")
            return
        }
        self.engine = engine
        Log.info("Chime: playing \(Int(frequency)) Hz, \(Int(levelDB)) dB, \(duration)s on \(device?.name ?? "default output")")
        try? await Task.sleep(nanoseconds: UInt64((duration + 0.2) * 1_000_000_000))
        if self.engine === engine { stop() }
    }

    func stop() {
        engine?.stop()
        engine = nil
    }

    // MARK: CoreAudio device helpers

    static func resolveDevice(uid: String) -> AudioOutputDevice? {
        let devices = outputDevices()
        if !uid.isEmpty, let match = devices.first(where: { $0.uid == uid }) { return match }
        // Automatic: the 3.5 mm jack ("External Headphones" on Apple silicon), else system default.
        return devices.first { $0.isBuiltIn && $0.name.localizedCaseInsensitiveContains("headphone") }
    }

    static func outputDevices() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard outputChannels(id) > 0,
                  let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(id, kAudioObjectPropertyName) else { return nil }
            return AudioOutputDevice(id: id, uid: uid, name: name, isBuiltIn: transportType(id) == kAudioDeviceTransportTypeBuiltIn)
        }
    }

    private static func outputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        return value
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
