import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Horizontal position of every key between `lo` and `hi` for a given width.
struct KeyGeometry: Equatable {
    let lo: Int
    let hi: Int
    let width: CGFloat
    let whiteW: CGFloat
    let blackW: CGFloat
    private let xs: [CGFloat]
    private let ws: [CGFloat]
    let whites: [Int]
    let blacks: [Int]

    init(lo: Int, hi: Int, width: CGFloat) {
        self.lo = lo
        self.hi = hi
        self.width = width
        var whites: [Int] = []
        var blacks: [Int] = []
        for m in lo...hi { if Piano.isBlack(m) { blacks.append(m) } else { whites.append(m) } }
        let ww = width / CGFloat(max(1, whites.count))
        let bw = ww * 0.6
        whiteW = ww
        blackW = bw
        let offs: [Int: CGFloat] = [1: -0.12, 3: 0.12, 6: -0.14, 8: 0, 10: 0.14]
        var xs = [CGFloat](repeating: 0, count: hi - lo + 1)
        var ws = [CGFloat](repeating: 0, count: hi - lo + 1)
        var wi: CGFloat = 0
        for m in lo...hi {
            let pc = ((m % 12) + 12) % 12
            if Piano.isBlack(m) {
                xs[m - lo] = wi * ww - bw / 2 + (offs[pc] ?? 0) * bw
                ws[m - lo] = bw
            } else {
                xs[m - lo] = wi * ww
                ws[m - lo] = ww
                wi += 1
            }
        }
        self.xs = xs
        self.ws = ws
        self.whites = whites
        self.blacks = blacks
    }

    func contains(_ m: Int) -> Bool { m >= lo && m <= hi }
    func x(_ m: Int) -> CGFloat { xs[m - lo] }
    func w(_ m: Int) -> CGFloat { ws[m - lo] }

    /// Key under a point of the keyboard; `height` is the keyboard height.
    func key(at p: CGPoint, height: CGFloat) -> Int? {
        guard p.x >= 0, p.x <= width else { return nil }
        if p.y < height * 0.63 {
            for m in blacks where p.x >= x(m) && p.x <= x(m) + w(m) { return m }
        }
        let i = Int(p.x / whiteW)
        guard i >= 0, i < whites.count else { return nil }
        return whites[i]
    }

    static func == (a: KeyGeometry, b: KeyGeometry) -> Bool {
        a.lo == b.lo && a.hi == b.hi && a.width == b.width
    }
}

#if os(iOS)
/// Multi touch layer over the drawn keyboard: glissando, chords, velocity from where the key is hit.
struct KeyboardTouchLayer: UIViewRepresentable {
    var geometry: KeyGeometry
    var onPress: (Int, Double) -> Void
    var onRelease: (Int) -> Void

    func makeUIView(context: Context) -> TouchKeysView {
        let v = TouchKeysView()
        v.geometry = geometry
        v.onPress = onPress
        v.onRelease = onRelease
        return v
    }

    func updateUIView(_ v: TouchKeysView, context: Context) {
        v.geometry = geometry
        v.onPress = onPress
        v.onRelease = onRelease
    }
}

final class TouchKeysView: UIView {
    var geometry: KeyGeometry?
    var onPress: ((Int, Double) -> Void)?
    var onRelease: ((Int) -> Void)?
    private var touchKeys: [ObjectIdentifier: Int] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError() }

    private func key(_ t: UITouch) -> (Int, Double)? {
        guard let g = geometry else { return nil }
        let p = t.location(in: self)
        guard let k = g.key(at: p, height: bounds.height) else { return nil }
        let v = 0.45 + 0.45 * Double(max(0, min(1, p.y / max(1, bounds.height))))
        return (k, v)
    }

    private func isHeld(_ k: Int, except id: ObjectIdentifier) -> Bool {
        touchKeys.contains { $0.key != id && $0.value == k }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let (k, v) = key(t) else { continue }
            let id = ObjectIdentifier(t)
            if !isHeld(k, except: id) { onPress?(k, v) }
            touchKeys[id] = k
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let id = ObjectIdentifier(t)
            let old = touchKeys[id]
            let new = key(t)
            if new?.0 == old { continue }
            touchKeys[id] = new?.0
            if let old, !isHeld(old, except: id) { onRelease?(old) }
            if let (k, v) = new, !isHeld(k, except: id) { onPress?(k, v) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }

    private func end(_ touches: Set<UITouch>) {
        for t in touches {
            let id = ObjectIdentifier(t)
            if let k = touchKeys.removeValue(forKey: id), !isHeld(k, except: id) { onRelease?(k) }
        }
    }
}
#else
/// Mouse layer over the drawn keyboard on Mac: click a key, drag for glissando, lower on the key is louder.
struct KeyboardTouchLayer: NSViewRepresentable {
    var geometry: KeyGeometry
    var onPress: (Int, Double) -> Void
    var onRelease: (Int) -> Void

    func makeNSView(context: Context) -> MouseKeysView {
        let v = MouseKeysView()
        v.geometry = geometry
        v.onPress = onPress
        v.onRelease = onRelease
        return v
    }

    func updateNSView(_ v: MouseKeysView, context: Context) {
        v.geometry = geometry
        v.onPress = onPress
        v.onRelease = onRelease
    }
}

final class MouseKeysView: NSView {
    var geometry: KeyGeometry?
    var onPress: ((Int, Double) -> Void)?
    var onRelease: ((Int) -> Void)?
    private var current: Int?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func key(_ e: NSEvent) -> (Int, Double)? {
        guard let g = geometry else { return nil }
        let p = convert(e.locationInWindow, from: nil)
        guard let k = g.key(at: p, height: bounds.height) else { return nil }
        let v = 0.45 + 0.45 * Double(max(0, min(1, p.y / max(1, bounds.height))))
        return (k, v)
    }

    override func mouseDown(with e: NSEvent) {
        guard let (k, v) = key(e) else { return }
        current = k
        onPress?(k, v)
    }

    override func mouseDragged(with e: NSEvent) {
        let new = key(e)
        if new?.0 == current { return }
        if let old = current { onRelease?(old) }
        current = new?.0
        if let (k, v) = new { onPress?(k, v) }
    }

    override func mouseUp(with e: NSEvent) {
        if let old = current { onRelease?(old) }
        current = nil
    }
}
#endif
