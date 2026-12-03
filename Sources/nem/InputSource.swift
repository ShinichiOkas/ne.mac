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

    private static func stringProp(_ s: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private static func allSelectableSources() -> [TISInputSource] {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!,
            kTISPropertyInputSourceIsSelectCapable: true,
            kTISPropertyInputSourceIsEnabled: true
        ]
        guard let arr = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        return arr
    }

    static func listNames() -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for s in allSelectableSources() {
            if let name = stringProp(s, kTISPropertyLocalizedName) ?? stringProp(s, kTISPropertyInputSourceID),
               !seen.contains(name) {
                seen.insert(name)
                names.append(name)
            }
        }
        return names
    }

    static func currentName() -> String? {
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return stringProp(cur, kTISPropertyLocalizedName) ?? stringProp(cur, kTISPropertyInputSourceID)
    }

    /// 前回選んだ非英字ソース（IME 開閉トグル用）
    private static var lastNonASCII: TISInputSource?

    static func select(name: String?) -> String? {
        let all = allSelectableSources()
        if let name, !name.isEmpty {
            guard let target = all.first(where: {
                stringProp($0, kTISPropertyLocalizedName) == name || stringProp($0, kTISPropertyInputSourceID) == name
            }) else { return nil }
            if !isASCIICapable(target) { lastNonASCII = target }
            TISSelectInputSource(target)
            return stringProp(target, kTISPropertyLocalizedName) ?? name
        }
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        if isASCIICapable(cur) {
            let target = lastNonASCII ?? all.first(where: { !isASCIICapable($0) })
            guard let t = target else { return nil }
            lastNonASCII = t
            TISSelectInputSource(t)
            return stringProp(t, kTISPropertyLocalizedName) ?? stringProp(t, kTISPropertyInputSourceID)
        } else {
            lastNonASCII = cur
            guard let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() else { return nil }
            TISSelectInputSource(ascii)
            return stringProp(ascii, kTISPropertyLocalizedName) ?? stringProp(ascii, kTISPropertyInputSourceID)
        }
    }
}
