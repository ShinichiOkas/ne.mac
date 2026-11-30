import Foundation

// 罫線（U+2500〜257F）の形と線の位置。端末と文章のバッファが同じものを描く。AppKit に依存しない。
// 表は Unicode の文字の名前（BOX DRAWINGS …）から作った。斜線（╱╲╳）は線を引かず、フォントの字形で出す。

/// 罫線 1 字の形
public struct BoxGlyph: Equatable {
    /// 上・右・下・左の腕（0 無し・1 細・2 太・3 二重）
    public let up, right, down, left: Int
    /// 破線の 1 マスの本数（0 なら実線）
    public let dashes: Int
    /// 角を丸める（╭╮╯╰）
    public let round: Bool
}

public enum BoxDrawing {
    /// 上・右・下・左の順の 4 桁。続く "d3" は破線の本数、"r" は丸い角
    private static let table: [String] = [
        "0101", "0202", "1010", "2020", "0101d3", "0202d3", "1010d3", "2020d3",  // 2500
        "0101d4", "0202d4", "1010d4", "2020d4", "0110", "0210", "0120", "0220",  // 2508
        "0011", "0012", "0021", "0022", "1100", "1200", "2100", "2200",  // 2510
        "1001", "1002", "2001", "2002", "1110", "1210", "2110", "1120",  // 2518
        "2120", "2210", "1220", "2220", "1011", "1012", "2011", "1021",  // 2520
        "2021", "2012", "1022", "2022", "0111", "0112", "0211", "0212",  // 2528
        "0121", "0122", "0221", "0222", "1101", "1102", "1201", "1202",  // 2530
        "2101", "2102", "2201", "2202", "1111", "1112", "1211", "1212",  // 2538
        "2111", "1121", "2121", "2112", "2211", "1122", "1221", "2212",  // 2540
        "1222", "2122", "2221", "2222", "0101d2", "0202d2", "1010d2", "2020d2",  // 2548
        "0303", "3030", "0310", "0130", "0330", "0013", "0031", "0033",  // 2550
        "1300", "3100", "3300", "1003", "3001", "3003", "1310", "3130",  // 2558
        "3330", "1013", "3031", "3033", "0313", "0131", "0333", "1303",  // 2560
        "3101", "3303", "1313", "3131", "3333", "0110r", "0011r", "1001r",  // 2568
        "1100r", "", "", "", "0001", "1000", "0100", "0010",  // 2570
        "0002", "2000", "0200", "0020", "0201", "1020", "0102", "2010",  // 2578
    ]

    public static func glyph(_ scalar: UInt32) -> BoxGlyph? {
        guard scalar >= 0x2500, scalar <= 0x257F else { return nil }
        let s = Array(table[Int(scalar - 0x2500)].utf8)
        guard s.count >= 4 else { return nil }
        func n(_ i: Int) -> Int { Int(s[i]) - 48 }
        return BoxGlyph(up: n(0), right: n(1), down: n(2), left: n(3),
                        dashes: s.count == 6 ? n(5) : 0, round: s.count == 5)
    }

    /// マス cell の中で、中心 center に引く線を、塗る矩形で返す（丸い角は表示側が曲線で引く）。light は細い線の太さ。
    /// 二重線は中心から light × 1.5 ずつ離した 2 本。交点では、内側の線が交わらないように手前で止める
    public static func rects(_ g: BoxGlyph, cell: CGRect, center: CGPoint, light: CGFloat) -> [CGRect] {
        let o = light * 1.5
        func thick(_ w: Int) -> CGFloat { w == 2 ? light * 2 : light }
        var out: [CGRect] = []

        if g.dashes > 0 {
            let horizontal = g.left > 0
            let w = horizontal ? g.left : g.up
            let length = horizontal ? cell.width : cell.height
            let period = length / CGFloat(g.dashes)
            let gap = min(period / 2, max(light, period * 0.3))
            for i in 0..<g.dashes {
                let at = CGFloat(i) * period + gap / 2
                out.append(horizontal
                    ? CGRect(x: cell.minX + at, y: center.y - thick(w) / 2, width: period - gap, height: thick(w))
                    : CGRect(x: center.x - thick(w) / 2, y: cell.minY + at, width: thick(w), height: period - gap))
            }
            return out
        }

        /// 腕を 1 本。sign は中心から端への向き。perpA は座標の小さい側（上か左）、perpB は大きい側の直交する腕
        func arm(_ w: Int, horizontal: Bool, sign: CGFloat, opposite: Int, perpA: Int, perpB: Int) {
            guard w > 0 else { return }
            let along = horizontal ? center.x : center.y
            let across = horizontal ? center.y : center.x
            let edge = horizontal ? (sign > 0 ? cell.maxX : cell.minX) : (sign > 0 ? cell.maxY : cell.minY)
            /// 中心から stop だけ端へ寄った所から端まで。join は角を埋めるために手前へ延ばす長さ
            func line(offset: CGFloat, thickness t: CGFloat, stop: CGFloat, join: CGFloat) {
                let inner = along + sign * (stop - join)
                let lo = min(inner, edge), length = abs(edge - inner), side = across + offset - t / 2
                out.append(horizontal ? CGRect(x: lo, y: side, width: length, height: t)
                                      : CGRect(x: side, y: lo, width: t, height: length))
            }
            if w == 3 {
                for s in [CGFloat(-1), 1] {
                    let near = s < 0 ? perpA : perpB, far = s < 0 ? perpB : perpA
                    // 同じ側に二重の腕があれば手前の線で折れる。反対側だけなら、通り抜けないときは奥の線まで回り込む
                    let stop: CGFloat = near == 3 ? o : (far == 3 ? (opposite == 3 ? 0 : -o) : 0)
                    line(offset: s * o, thickness: light, stop: stop, join: light / 2)
                }
            } else if perpA == 3 || perpB == 3 {
                // 二重線に突き当たる細い線: 通り抜けるなら中心まで。T の字は手前の線で、角は奥の線で止める
                let stop: CGFloat = opposite > 0 ? 0 : (perpA == 3 && perpB == 3 ? o : -o)
                line(offset: 0, thickness: thick(w), stop: stop, join: light / 2)
            } else {
                let cross = max(perpA, perpB)
                line(offset: 0, thickness: thick(w), stop: 0, join: cross > 0 ? thick(cross) / 2 : 0)
            }
        }
        arm(g.up, horizontal: false, sign: -1, opposite: g.down, perpA: g.left, perpB: g.right)
        arm(g.down, horizontal: false, sign: 1, opposite: g.up, perpA: g.left, perpB: g.right)
        arm(g.left, horizontal: true, sign: -1, opposite: g.right, perpA: g.up, perpB: g.down)
        arm(g.right, horizontal: true, sign: 1, opposite: g.left, perpA: g.up, perpB: g.down)
        return out
    }
}
