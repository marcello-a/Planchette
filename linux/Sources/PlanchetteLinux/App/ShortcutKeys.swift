import CGtk
import Foundation

/// The key a shortcut means, whatever layout is active. A shortcut names a Latin
/// letter (Ctrl+Shift+T); on a Cyrillic, Greek or Hebrew layout the same key types
/// another letter, so the keyval alone never matches. Like other GTK apps, the Latin
/// letter on the same physical key counts: first from another layout the user has
/// (the keycode's level-1 symbols in every group), then from the key's position on a
/// QWERTY keyboard, for a desktop with no Latin layout at all.
enum ShortcutKeys {
    /// The lowercase keyval to match shortcuts against.
    static func latin(keyval: UInt32, keycode: UInt32) -> UInt32 {
        let lower = gdk_keyval_to_lower(keyval)
        if isLatin(lower) || !isLetterLike(lower) { return lower }
        var keys: UnsafeMutablePointer<GdkKeymapKey>?
        var values: UnsafeMutablePointer<guint>?
        var count: Int32 = 0
        if let display = gdk_display_get_default(),
           gdk_display_map_keycode(display, keycode, &keys, &values, &count) != 0, let keys, let values {
            defer { g_free(keys); g_free(values) }
            for index in 0..<Int(count) where keys[index].level == 0 {
                let candidate = gdk_keyval_to_lower(values[index])
                if isLatin(candidate) { return candidate }
            }
        }
        return qwerty[keycode] ?? lower
    }

    /// a–z, 0–9 and the comma: what a shortcut in this app can name.
    static func isLatin(_ keyval: UInt32) -> Bool {
        (UInt32(GDK_KEY_a)...UInt32(GDK_KEY_z)).contains(keyval)
            || (UInt32(GDK_KEY_0)...UInt32(GDK_KEY_9)).contains(keyval)
            || keyval == UInt32(GDK_KEY_comma)
    }

    /// A key that types a character (a letter of another script): only those are
    /// mapped. Tab, the arrows and the function keys stay what they are.
    private static func isLetterLike(_ keyval: UInt32) -> Bool {
        gdk_keyval_to_unicode(keyval) > 0x20 && keyval < 0xfd00
    }

    /// X keycodes (evdev + 8, also what GTK reports on Wayland) of the QWERTY letters,
    /// the comma and the digits.
    static let qwerty: [UInt32: UInt32] = {
        var map: [UInt32: UInt32] = [:]
        for (start, letters) in [(24, "qwertyuiop"), (38, "asdfghjkl"), (52, "zxcvbnm")] {
            for (offset, letter) in letters.unicodeScalars.enumerated() {
                map[UInt32(start + offset)] = letter.value
            }
        }
        map[59] = UInt32(GDK_KEY_comma)
        for digit in 1...9 { map[UInt32(9 + digit)] = UInt32(GDK_KEY_0) + UInt32(digit) }
        map[19] = UInt32(GDK_KEY_0)
        return map
    }()
}
