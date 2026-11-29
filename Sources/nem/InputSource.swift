import AppKit
import Carbon

/// IME の制御。
/// - 前置きキー（ESC・C-x など）の直後の 1 打は IME を通さず、英字の配列でキーに直す（入力ソースは切り替えない）
/// - 英字だけを打つ入力（M-x）の間は入力ソースを英字に切り替え、終わったら元に戻す
enum InputSource {
    /// キーの物理位置を、英字の配列（ASCII を打てる配列）で文字に直す。修飾は Shift だけ見る
    static func asciiKey(for e: NSEvent) -> String? {
        if e.keyCode == 49 { return "SPC" }
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        let shift: UInt32 = e.modifierFlags.contains(.shift) ? UInt32(shiftKey >> 8) & 0xFF : 0
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return UCKeyTranslate(layout, e.keyCode, UInt16(kUCKeyActionDown), shift, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &len, &chars)
        }
        guard status == noErr, len > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: len)
        guard let c = s.unicodeScalars.first, c.isASCII, c.value >= 0x21, c.value < 0x7F else { return nil }
        return s
    }

    /// 英字へ切り替える前の入力ソース（戻すため）
    private static var saved: TISInputSource?

    /// 英字だけの入力の始まり・終わりに合わせて入力ソースを切り替える
    static func sync(wantsASCII: Bool) {
        if wantsASCII && saved == nil {
            guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
            if isASCIICapable(cur) { return }   // すでに英字なら何もしない
            guard let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() else { return }
            saved = cur
            TISSelectInputSource(ascii)
        } else if !wantsASCII, let s = saved {
            saved = nil
            TISSelectInputSource(s)
        }
    }

    private static func isASCIICapable(_ s: TISInputSource) -> Bool {
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceIsASCIICapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
    }
}
