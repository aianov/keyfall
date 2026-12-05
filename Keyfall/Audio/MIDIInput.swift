import Foundation
import CoreMIDI
import Observation

/// Listens to every connected MIDI source (USB, Bluetooth, network).
@MainActor @Observable
final class MIDIInput {
    static let shared = MIDIInput()

    private(set) var sources: [String] = []
    nonisolated(unsafe) var onNote: ((Int, Double, Bool) -> Void)?
    nonisolated(unsafe) var onPedal: ((Bool) -> Void)?

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        MIDIClientCreateWithBlock("Keyfall" as CFString, &client) { [weak self] _ in
            Task { @MainActor in self?.connectAll() }
        }
        MIDIInputPortCreateWithProtocol(client, "Keyfall In" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.receive(list)
        }
        connectAll()
    }

    func connectAll() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            MIDIPortConnectSource(port, src, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) == noErr, let n = name?.takeRetainedValue() {
                names.append(n as String)
            }
        }
        sources = names
    }

    nonisolated private func receive(_ list: UnsafePointer<MIDIEventList>) {
        for packet in list.unsafeSequence() {
            let words = MIDIEventPacket.WordCollection(packet)
            for w in words {
                let type = (w >> 28) & 0xF
                guard type == 0x2 else { continue }
                let status = UInt8((w >> 16) & 0xFF)
                let d1 = Int((w >> 8) & 0x7F)
                let d2 = Int(w & 0x7F)
                switch status & 0xF0 {
                case 0x90:
                    onNote?(d1, Double(d2) / 127, d2 > 0)
                case 0x80:
                    onNote?(d1, 0, false)
                case 0xB0 where d1 == 64:
                    onPedal?(d2 >= 64)
                default:
                    break
                }
            }
        }
    }
}
