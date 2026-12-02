// アプリのアイコンを作る: swift scripts/make-icon.swift <元の画像> <出力.icns>
// 元の画像（icons/NEicon.jpeg）の盾を中心に切り出し、macOS のアイコンの形（1024 の中に角を丸めた 824 の四角・影）に収める。
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1]),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("使い方: swift scripts/make-icon.swift <元の画像> <出力.icns>"); exit(2)
}

/// 1024 の原寸のアイコンを描く
func master() -> CGImage {
    let S = 1024.0
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    // 影（下に少し）
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(shape); ctx.setFillColor(NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()
    // 本体: 元の画像の盾を中心に切り出して敷く（元の背景の炭色がそのまま地になる）
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let W = Double(cg.width), H = Double(cg.height)
    let side = min(W, H) * 0.93                      // 盾の周りに少し余白を残す
    let cx = W * 0.503, cy = H * 0.508               // 盾の中心（元の画像の上からの位置）
    let crop = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side).intersection(CGRect(x: 0, y: 0, width: W, height: H))
    if let part = cg.cropping(to: crop) {
        ctx.interpolationQuality = .high
        ctx.draw(part, in: body)
    }
    // 上をわずかに明るく（奥行き）
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0.0).cgColor] as CFArray,
                          locations: [0, 0.55])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    ctx.restoreGState()
    // 縁の細い光
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 183.5, cornerHeight: 183.5, transform: nil))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor); ctx.setLineWidth(3); ctx.strokePath()
    return ctx.makeImage()!
}

func png(_ img: CGImage, size: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let m = master()
let out = URL(fileURLWithPath: args[2])
let set = out.deletingPathExtension().appendingPathExtension("iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    png(m, size: s, to: set.appendingPathComponent("icon_\(s)x\(s).png"))
    png(m, size: s * 2, to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
png(m, size: 1024, to: out.deletingPathExtension().appendingPathExtension("png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
print(p.terminationStatus == 0 ? "OK: \(out.path)" : "iconutil に失敗しました")
