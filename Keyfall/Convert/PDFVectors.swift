import Foundation
import CoreGraphics

private func vecSelf(_ info: UnsafeMutableRawPointer?) -> PDFVectors {
    Unmanaged<PDFVectors>.fromOpaque(info!).takeUnretainedValue()
}

private func vecPop(_ s: CGPDFScannerRef, _ n: Int) -> [Double]? {
    var out = [Double](repeating: 0, count: n)
    for i in stride(from: n - 1, through: 0, by: -1) {
        var v: CGPDFReal = 0
        guard CGPDFScannerPopNumber(s, &v) else { return nil }
        out[i] = Double(v)
    }
    return out
}

private func vecMul(_ a: [Double], _ b: [Double]) -> [Double] {
    [a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3],
     a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3],
     a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5]]
}

private func vecAp(_ m: [Double], _ x: Double, _ y: Double) -> (Double, Double) {
    (m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5])
}

/// Reads a PDF page by page as drawing primitives: positioned glyphs (with their Unicode value),
/// stroked lines, filled polygons and curves. Coordinates are in points with a top left origin.
final class PDFVectors {
    struct Glyph {
        var p: Int
        var x: Double
        var y: Double
        var f: String
        var u: String
        var s: Double
    }

    struct Line {
        var p: Int
        var ax: Double, ay: Double, bx: Double, by: Double
        var w: Double
        var vertical: Bool { abs(ax - bx) < 0.01 }
        var horizontal: Bool { abs(ay - by) < 0.01 }
    }

    struct Poly {
        var p: Int
        var pts: [(Double, Double)]
    }

    private(set) var glyphs: [Glyph] = []
    private(set) var lines: [Line] = []
    private(set) var fills: [Poly] = []
    private(set) var curves: [Poly] = []
    private(set) var pageSizes: [CGSize] = []

    // scanner state
    private var page = 0
    private var pageH = 842.0
    private var ctm: [Double] = [1, 0, 0, 1, 0, 0]
    private var stack: [([Double], Double)] = []
    private var lw = 1.0
    private var tm: [Double] = [1, 0, 0, 1, 0, 0]
    private var tlm: [Double] = [1, 0, 0, 1, 0, 0]
    private var font: FontInfo?
    private var fsz = 1.0
    private var path: [[(Character, (Double, Double))]] = []
    fileprivate var content: CGPDFContentStreamRef?
    private var fontCache: [String: FontInfo] = [:]

    struct FontInfo {
        var base: String
        var cmap: [Int: String]
        var twoByte: Bool
    }

    init?(data: Data) {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else { return nil }
        guard doc.numberOfPages > 0 else { return nil }
        let table = CGPDFOperatorTableCreate()!
        PDFVectors.install(table)
        for i in 1...doc.numberOfPages {
            guard let pg = doc.page(at: i) else { continue }
            let box = pg.getBoxRect(.mediaBox)
            pageSizes.append(box.size)
            page = i - 1
            pageH = Double(box.height + box.minY)
            ctm = [1, 0, 0, 1, 0, 0]
            stack = []
            lw = 1
            path = []
            font = nil
            fontCache = [:]
            let cs = CGPDFContentStreamCreateWithPage(pg)
            content = cs
            let scanner = CGPDFScannerCreate(cs, table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
            CGPDFContentStreamRelease(cs)
            content = nil
        }
    }

    // MARK: matrix helpers

    static func mul(_ a: [Double], _ b: [Double]) -> [Double] { vecMul(a, b) }

    static func ap(_ m: [Double], _ x: Double, _ y: Double) -> (Double, Double) { vecAp(m, x, y) }

    static func r3(_ v: Double) -> Double { (v * 1000).rounded(.toNearestOrEven) / 1000 }

    // MARK: operators

    private static func install(_ t: CGPDFOperatorTableRef) {
        CGPDFOperatorTableSetCallback(t, "q") { _, info in
            let m = vecSelf(info); m.stack.append((m.ctm, m.lw))
        }
        CGPDFOperatorTableSetCallback(t, "Q") { _, info in
            let m = vecSelf(info)
            if let (c, w) = m.stack.popLast() { m.ctm = c; m.lw = w }
        }
        CGPDFOperatorTableSetCallback(t, "cm") { s, info in
            let m = vecSelf(info)
            if let a = vecPop(s, 6) { m.ctm = vecMul(a, m.ctm) }
        }
        CGPDFOperatorTableSetCallback(t, "w") { s, info in
            let m = vecSelf(info)
            if let a = vecPop(s, 1) { m.lw = a[0] }
        }
        CGPDFOperatorTableSetCallback(t, "BT") { _, info in
            let m = vecSelf(info); m.tm = [1, 0, 0, 1, 0, 0]; m.tlm = m.tm
        }
        CGPDFOperatorTableSetCallback(t, "Tf") { s, info in
            let m = vecSelf(info)
            var size: CGPDFReal = 0
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopNumber(s, &size), CGPDFScannerPopName(s, &name), let name else { return }
            m.fsz = Double(size)
            m.font = m.loadFont(String(cString: name))
        }
        CGPDFOperatorTableSetCallback(t, "Tm") { s, info in
            let m = vecSelf(info)
            if let a = vecPop(s, 6) { m.tm = a; m.tlm = a }
        }
        CGPDFOperatorTableSetCallback(t, "Td") { s, info in
            let m = vecSelf(info)
            if let a = vecPop(s, 2) { m.tlm = vecMul([1, 0, 0, 1, a[0], a[1]], m.tlm); m.tm = m.tlm }
        }
        CGPDFOperatorTableSetCallback(t, "Tj") { s, info in
            let m = vecSelf(info)
            var str: CGPDFStringRef?
            guard CGPDFScannerPopString(s, &str), let str, let ptr = CGPDFStringGetBytePtr(str) else { return }
            m.showText(UnsafeBufferPointer(start: ptr, count: CGPDFStringGetLength(str)))
        }
        CGPDFOperatorTableSetCallback(t, "m") { s, info in
            let m = vecSelf(info)
            guard let a = vecPop(s, 2) else { return }
            m.path.append([("m", vecAp(m.ctm, a[0], a[1]))])
        }
        CGPDFOperatorTableSetCallback(t, "l") { s, info in
            let m = vecSelf(info)
            guard let a = vecPop(s, 2), !m.path.isEmpty else { return }
            m.path[m.path.count - 1].append(("l", vecAp(m.ctm, a[0], a[1])))
        }
        CGPDFOperatorTableSetCallback(t, "c") { s, info in
            let m = vecSelf(info)
            guard let a = vecPop(s, 6), !m.path.isEmpty else { return }
            m.path[m.path.count - 1].append(("c", vecAp(m.ctm, a[4], a[5])))
        }
        CGPDFOperatorTableSetCallback(t, "re") { s, info in
            let m = vecSelf(info)
            guard let a = vecPop(s, 4) else { return }
            let (x, y, w, h) = (a[0], a[1], a[2], a[3])
            let pts = [vecAp(m.ctm, x, y), vecAp(m.ctm, x + w, y), vecAp(m.ctm, x + w, y + h), vecAp(m.ctm, x, y + h)]
            m.path.append([("m", pts[0]), ("l", pts[1]), ("l", pts[2]), ("l", pts[3])])
        }
        for op in ["S", "s", "f", "f*", "F", "B", "B*", "b", "b*", "n"] {
            op.withCString { name in
                switch op {
                case "S": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("S") }
                case "s": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("s") }
                case "f": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("f") }
                case "f*": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("f*") }
                case "F": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("F") }
                case "B": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("B") }
                case "B*": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("B*") }
                case "b": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("b") }
                case "b*": CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("b*") }
                default: CGPDFOperatorTableSetCallback(t, name) { _, info in vecSelf(info).paint("n") }
                }
            }
        }
    }

    private func showText(_ bytes: UnsafeBufferPointer<UInt8>) {
        guard let font else { return }
        let step = font.twoByte ? 2 : 1
        var i = 0
        while i + step <= bytes.count {
            let cid = step == 2 ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i])
            let m = PDFVectors.mul(tm, ctm)
            let (x, y) = PDFVectors.ap(m, 0, 0)
            glyphs.append(Glyph(p: page, x: PDFVectors.r3(x), y: PDFVectors.r3(pageH - y), f: font.base,
                                u: font.cmap[cid] ?? "?", s: PDFVectors.r3(fsz * abs(m[3]))))
            i += step
        }
    }

    private func paint(_ op: String) {
        let sc = (abs(ctm[0]) + abs(ctm[3])) / 2
        let stroke = op == "S" || op == "s"
        let fill = ["f", "f*", "F", "B", "B*", "b", "b*"].contains(op)
        for sp in path {
            let pts = sp.map { (PDFVectors.r3($0.1.0), PDFVectors.r3(pageH - $0.1.1)) }
            let hasCurve = sp.contains { $0.0 == "c" }
            if hasCurve {
                curves.append(Poly(p: page, pts: pts))
            } else if stroke && pts.count == 2 {
                lines.append(Line(p: page, ax: pts[0].0, ay: pts[0].1, bx: pts[1].0, by: pts[1].1, w: PDFVectors.r3(lw * sc)))
            } else if fill {
                fills.append(Poly(p: page, pts: pts))
            } else if stroke {
                for j in 0..<(max(1, pts.count) - 1) {
                    lines.append(Line(p: page, ax: pts[j].0, ay: pts[j].1, bx: pts[j + 1].0, by: pts[j + 1].1, w: PDFVectors.r3(lw * sc)))
                }
            }
        }
        path = []
    }

    private func loadFont(_ name: String) -> FontInfo? {
        if let f = fontCache[name] { return f }
        guard let cs = content, let obj = CGPDFContentStreamGetResource(cs, "Font", name) else { return nil }
        var dict: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(obj, .dictionary, &dict), let dict else { return nil }
        var baseName: UnsafePointer<CChar>?
        var base = name
        if CGPDFDictionaryGetName(dict, "BaseFont", &baseName), let baseName {
            base = String(cString: baseName)
            if let plus = base.firstIndex(of: "+"), base.distance(from: base.startIndex, to: plus) == 6 {
                base = String(base[base.index(after: plus)...])
            }
        }
        var subtype: UnsafePointer<CChar>?
        var twoByte = false
        if CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype { twoByte = String(cString: subtype) == "Type0" }
        var cmap: [Int: String] = [:]
        var stream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(dict, "ToUnicode", &stream), let stream {
            var format = CGPDFDataFormat.raw
            if let data = CGPDFStreamCopyData(stream, &format) as Data? {
                cmap = PDFVectors.parseCMap(String(data: data, encoding: .isoLatin1) ?? "")
            }
        }
        let f = FontInfo(base: base, cmap: cmap, twoByte: twoByte)
        fontCache[name] = f
        return f
    }

    static func parseCMap(_ t: String) -> [Int: String] {
        var mp: [Int: String] = [:]
        func utf16(_ hex: String) -> String {
            var units: [UInt16] = []
            var i = hex.startIndex
            while i < hex.endIndex {
                let j = hex.index(i, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
                if let v = UInt16(hex[i..<j], radix: 16) { units.append(v) }
                i = j
            }
            return String(decoding: units, as: UTF16.self)
        }
        func blocks(_ start: String, _ end: String) -> [String] {
            var out: [String] = []
            var rest = t[...]
            while let a = rest.range(of: start), let b = rest.range(of: end, range: a.upperBound..<rest.endIndex) {
                out.append(String(rest[a.upperBound..<b.lowerBound]))
                rest = rest[b.upperBound...]
            }
            return out
        }
        let pair = try! NSRegularExpression(pattern: "<([0-9A-Fa-f]+)>\\s*<([0-9A-Fa-f]+)>")
        for blk in blocks("beginbfchar", "endbfchar") {
            let ns = blk as NSString
            for m in pair.matches(in: blk, range: NSRange(location: 0, length: ns.length)) {
                guard let a = Int(ns.substring(with: m.range(at: 1)), radix: 16) else { continue }
                mp[a] = utf16(ns.substring(with: m.range(at: 2)))
            }
        }
        let triple = try! NSRegularExpression(pattern: "<([0-9A-Fa-f]+)>\\s*<([0-9A-Fa-f]+)>\\s*(\\[[^\\]]*\\]|<[0-9A-Fa-f]+>)")
        let hexes = try! NSRegularExpression(pattern: "<([0-9A-Fa-f]+)>")
        for blk in blocks("beginbfrange", "endbfrange") {
            let ns = blk as NSString
            for m in triple.matches(in: blk, range: NSRange(location: 0, length: ns.length)) {
                guard let a = Int(ns.substring(with: m.range(at: 1)), radix: 16),
                      let b = Int(ns.substring(with: m.range(at: 2)), radix: 16) else { continue }
                let c = ns.substring(with: m.range(at: 3))
                if c.hasPrefix("[") {
                    let cn = c as NSString
                    for (k, h) in hexes.matches(in: c, range: NSRange(location: 0, length: cn.length)).enumerated() {
                        mp[a + k] = utf16(cn.substring(with: h.range(at: 1)))
                    }
                } else if let s0 = Int(c.dropFirst().dropLast(), radix: 16), b >= a {
                    for k in a...b {
                        if let sc = Unicode.Scalar(s0 + k - a) { mp[k] = String(Character(sc)) }
                    }
                }
            }
        }
        return mp
    }
}
