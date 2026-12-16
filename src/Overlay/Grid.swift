import AppKit

let rows = [Array("QWERTYUIOP"), Array("ASDFGHJKL;"), Array("ZXCVBNM,./")]
let codes: [[UInt16]] = [
    [12,13,14,15,17,16,32,34,31,35],
    [0,1,2,3,5,4,38,40,37,41],
    [6,7,8,9,11,45,46,43,47,44]
]

struct Grid {
    var bounds: CGRect
    var columns: Int
    var history: [CGRect] = []
    var rect: CGRect { history.last ?? bounds }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    var divisible: Bool { rect.width >= CGFloat(count) && rect.height >= 3 }
    var count: Int { history.isEmpty ? rows[0].count : columns }
    func cell(_ row: Int, _ col: Int) -> CGRect {
        let w = rect.width / CGFloat(count), h = rect.height / 3
        return CGRect(x: rect.minX + CGFloat(col)*w, y: rect.minY + CGFloat(row)*h, width: w, height: h)
    }
    @discardableResult mutating func select(_ key: UInt16) -> Bool {
        guard divisible else { return false }
        for r in rows.indices {
            if let c = codes[r].prefix(count).firstIndex(of: key) {
                history.append(cell(r,c))
                return true
            }
        }
        return false
    }
    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        let x = min(max(center.x + dx, 0), bounds.width - 1)
        let y = min(max(center.y + dy, 0), bounds.height - 1)
        history.append(CGRect(x:x, y:y, width:0, height:0))
    }
}
