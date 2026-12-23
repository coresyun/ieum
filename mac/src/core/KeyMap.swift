import CoreGraphics

/// 맥 키코드 → USB 키 번호. 맥 손버릇대로 ⌘→Ctrl, ⌃→Win, ⌥→Alt. F18(오른쪽 ⌘에 할당)→한/영.
enum KeyMap {
    static let toggleKeyCode: UInt16 = 13          // W
    static let capsLock: UInt16 = 57

    static func usage(forKeyCode kc: UInt16) -> UInt16? { table[kc] }

    static func isToggleHotkey(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        keyCode == toggleKeyCode && flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]) == [.maskControl, .maskAlternate]
    }

    /// 보조 키 이벤트가 누름인지 뗌인지. 왼쪽·오른쪽을 따로 본다.
    static func isDown(modifier kc: UInt16, flags: CGEventFlags) -> Bool {
        guard let m = modifiers[kc] else { return false }
        let raw = flags.rawValue
        if raw & m.pair != 0 { return raw & m.own != 0 }
        return flags.contains(m.general)            // 좌우 구분이 없는 키보드
    }

    private static let modifiers: [UInt16: (own: UInt64, pair: UInt64, general: CGEventFlags)] = [
        59: (0x1, 0x2001, .maskControl), 62: (0x2000, 0x2001, .maskControl),
        56: (0x2, 0x6, .maskShift), 60: (0x4, 0x6, .maskShift),
        55: (0x8, 0x18, .maskCommand), 54: (0x10, 0x18, .maskCommand),
        58: (0x20, 0x60, .maskAlternate), 61: (0x40, 0x60, .maskAlternate),
    ]

    private static let table: [UInt16: UInt16] = [
        0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C, 38: 0x0D, 40: 0x0E, 37: 0x0F, 46: 0x10,
        45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14, 15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19, 13: 0x1A, 7: 0x1B, 16: 0x1C, 6: 0x1D,
        18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24, 28: 0x25, 25: 0x26, 29: 0x27,
        36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C, 27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31,
        41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38, 57: 0x39,
        122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43, 103: 0x44, 111: 0x45,
        105: 0x46, 107: 0x47, 113: 0x48,             // F13~F15 자리 = PrintScreen ScrollLock Pause
        114: 0x49, 115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
        71: 0x53, 75: 0x54, 67: 0x55, 78: 0x56, 69: 0x57, 76: 0x58, 83: 0x59, 84: 0x5A, 85: 0x5B, 86: 0x5C, 87: 0x5D, 88: 0x5E,
        89: 0x5F, 91: 0x60, 92: 0x61, 82: 0x62, 65: 0x63, 10: 0x64, 110: 0x65,
        55: 0xE0, 54: 0xE4, 59: 0xE3, 62: 0xE7, 58: 0xE2, 61: 0xE6, 56: 0xE1, 60: 0xE5,
        79: 0x90,
    ]
}
