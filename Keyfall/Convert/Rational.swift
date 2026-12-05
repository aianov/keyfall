import Foundation

/// Exact fraction for note timing, like Python's Fraction.
struct Q: Hashable, Comparable, CustomStringConvertible {
    let n: Int
    let d: Int

    init(_ n: Int, _ d: Int = 1) {
        precondition(d != 0)
        var a = n, b = d
        if b < 0 { a = -a; b = -b }
        let g = Q.gcd(abs(a), b)
        self.n = g == 0 ? 0 : a / g
        self.d = g == 0 ? 1 : b / g
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = a, y = b
        while y != 0 { (x, y) = (y, x % y) }
        return x
    }

    static let zero = Q(0)
    var double: Double { Double(n) / Double(d) }
    var description: String { d == 1 ? "\(n)" : "\(n)/\(d)" }

    static func + (a: Q, b: Q) -> Q { Q(a.n * b.d + b.n * a.d, a.d * b.d) }
    static func - (a: Q, b: Q) -> Q { Q(a.n * b.d - b.n * a.d, a.d * b.d) }
    static func * (a: Q, b: Q) -> Q { Q(a.n * b.n, a.d * b.d) }
    static func / (a: Q, b: Q) -> Q { Q(a.n * b.d, a.d * b.n) }
    static func < (a: Q, b: Q) -> Bool { a.n * b.d < b.n * a.d }
}
