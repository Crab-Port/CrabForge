// Key names: the stores keep Avalonia's Key names (keybindings.json and
// presets.json come from the C# edition), gfx asks for SDL's scancode names.

import std;
import gui.stores.textmap;
namespace stores;

// Avalonia name, SDL name; the first row for an SDL name is the one written.
let KEY_NAMES = [
    "Enter", "Return",
    "Return", "Return",
    "Back", "Backspace",
    "Prior", "PageUp",
    "Next", "PageDown",
    "OemComma", ",",
    "OemPeriod", ".",
    "OemMinus", "-",
    "OemPlus", "=",
    "OemQuestion", "/",
    "OemSemicolon", ";",
    "OemQuotes", "'",
    "OemOpenBrackets", "[",
    "OemCloseBrackets", "]",
    "OemPipe", "\\",
    "OemTilde", "`",
    "Add", "Keypad +",
    "Subtract", "Keypad -",
    "Multiply", "Keypad *",
    "Divide", "Keypad /",
];

fn is_digit_name(s: const u8[:]) -> bool { s.len == 1 && s[0] >= '0' && s[0] <= '9' }

// The SDL scancode name for an Avalonia key name (any case), or empty.
fn sdl_key(avalonia: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    let n = trim(avalonia);
    if n.len == 0 { return out; }
    var i = 0;
    while i < KEY_NAMES.len {
        if eq_ci(n, KEY_NAMES[i]) { out.append(KEY_NAMES[i + 1]); return out; }
        i += 2;
    }
    if n.len == 2 && (n[0] == 'D' || n[0] == 'd') && is_digit_name(n[1..]) { out.append(n[1..]); return out; }
    if n.len == 7 && starts_with_ci(n, "NumPad") && is_digit_name(n[6..]) { format(out, "Keypad ", n[6..]); return out; }
    if n.len == 1 && ascii::is_alpha(n[0]) { out.push(if n[0] >= 'a' { n[0] - 32 } else { n[0] }); return out; }
    if is_digit_name(n) { out.append(n); return out; }
    if (n[0] == 'F' || n[0] == 'f') && n.len <= 3 {
        let v, ok = parse_int(n[1..]);
        if ok && v >= 1 && v <= 24 { format(out, "F", v); return out; }
    }
    // Space, Tab, Escape, Home, End, Insert, Delete, Up, Down, Left, Right, PageUp, PageDown.
    out.append(n);
    return out;
}

// The Avalonia key name for an SDL scancode name, as Key.ToString writes it.
fn avalonia_key(sdl: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    if sdl.len == 0 { return out; }
    var i = 0;
    while i < KEY_NAMES.len {
        if KEY_NAMES[i + 1] == sdl && KEY_NAMES[i] != "Prior" && KEY_NAMES[i] != "Next" && KEY_NAMES[i] != "Return" {
            out.append(KEY_NAMES[i]);
            return out;
        }
        i += 2;
    }
    if is_digit_name(sdl) { format(out, "D", sdl); return out; }
    if sdl.len == 8 && starts_with(sdl, "Keypad ") && is_digit_name(sdl[7..]) { format(out, "NumPad", sdl[7..]); return out; }
    out.append(sdl);
    return out;
}

// A key that only modifies others, which capture ignores.
fn is_modifier_key(sdl: const u8[:]) -> bool {
    sdl == "Left Shift" || sdl == "Right Shift" || sdl == "Left Ctrl" || sdl == "Right Ctrl" ||
    sdl == "Left Alt" || sdl == "Right Alt" || sdl == "Left GUI" || sdl == "Right GUI"
}
