import Foundation
import CoreGraphics

/// バッファを表示する窓（Emacs の window）。ポイントは窓ごとに持つ。
public final class Window {
    private static var nextID = 1
    public let id: Int
    public private(set) var buffer: Buffer
    public private(set) var point: Marker
    /// 表示の先頭行の頭の位置
    public private(set) var start: Marker
    /// 直近の描画で見えた行数（表示側が書き込む。スクロール計算に使う）
    public var visibleLines: Int = 20
    /// 直近の描画で本文に使えた桁数（行番号の欄を除く。行の折り返しと端末の大きさに使う）
    public var visibleColumns: Int = 80
    /// 横にずらしている桁数（横スクロールの表示と、表の中）
    public var hscroll = 0
    /// 手で横にずらしたときのポイントと中身。変わるまでは、ポイントに合わせてずらし直さない
    var manualHScroll: (point: Int, tick: Int)?
    /// 先頭行の番号
    var startLine: Int {
        get { buffer.line(of: start.position) }
        set { start.position = buffer.lineStart(max(0, newValue)) }
    }
    /// 上下移動で保つ桁（goal column）
    public var goalColumn: Int?
    /// 次の描画で再中央化する
    public var recenterRequested = false
    /// この窓にこれまで出ていたバッファの履歴（末尾が最新。quit-window が使う。concepts §2.4・#81）
    var prevBuffers: [Buffer] = []

    public init(buffer: Buffer, id explicitID: Int? = nil) {
        if let explicitID {
            id = explicitID
        } else {
            id = Window.nextID
            Window.nextID += 1
        }
        self.buffer = buffer
        point = buffer.makeMarker(buffer.point.position)
        start = buffer.makeMarker(0)
    }

    public func show(_ b: Buffer) {
        guard b !== buffer else { return }
        prevBuffers.removeAll { $0 === buffer }
        prevBuffers.append(buffer)
        buffer.point.position = point.position
        buffer = b
        point = b.makeMarker(b.point.position)
        start = b.makeMarker(0)
        goalColumn = nil
        hscroll = 0
        manualHScroll = nil
        recenterRequested = true
    }

    public func goto(_ pos: Int) { point.position = buffer.clamp(pos) }
}

/// 窓の並びの木。葉が窓、節が分割。
public indirect enum Layout {
    /// 上下に積む分割（C-x 2）
    case stacked([Layout])
    /// 左右に並べる分割（C-x 3）
    case sideBySide([Layout])
    case leaf(Window)

    public var windows: [Window] {
        switch self {
        case .leaf(let w): return [w]
        case .stacked(let c), .sideBySide(let c): return c.flatMap(\.windows)
        }
    }

    func contains(_ w: Window) -> Bool { windows.contains { $0 === w } }

    /// target を置き換える
    func replacing(_ target: Window, with new: Layout) -> Layout {
        switch self {
        case .leaf(let w): return w === target ? new : self
        case .stacked(let c): return .stacked(c.map { $0.replacing(target, with: new) })
        case .sideBySide(let c): return .sideBySide(c.map { $0.replacing(target, with: new) })
        }
    }

    /// target を取り除く。取り除けない（最後の 1 つ）なら nil
    func removing(_ target: Window) -> Layout? {
        switch self {
        case .leaf(let w): return w === target ? nil : self
        case .stacked(let c), .sideBySide(let c):
            let rest = c.compactMap { $0.removing(target) }
            if rest.isEmpty { return nil }
            if rest.count == 1 { return rest[0] }
            if case .stacked = self { return .stacked(rest) }
            return .sideBySide(rest)
        }
    }

    /// 矩形に窓を割り付ける（等分）。座標は上が 0。
    public func frames(in r: CGRect) -> [(Window, CGRect)] {
        switch self {
        case .leaf(let w): return [(w, r)]
        case .stacked(let c):
            let h = r.height / CGFloat(c.count)
            return c.enumerated().flatMap { i, l in
                l.frames(in: CGRect(x: r.minX, y: r.minY + h * CGFloat(i), width: r.width, height: h).integral)
            }
        case .sideBySide(let c):
            let w = r.width / CGFloat(c.count)
            return c.enumerated().flatMap { i, l in
                l.frames(in: CGRect(x: r.minX + w * CGFloat(i), y: r.minY, width: w, height: r.height).integral)
            }
        }
    }
}
