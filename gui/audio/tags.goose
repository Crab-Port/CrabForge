// AudioRowItem.SyncTags / RadioBankItem.SyncTags: what the favorites
// store says about a row, filtered by the tag visibility settings.

import std;
import gui.stores.favorites;
import gui.stores.settings_stores;
import gui.audio.rows;
namespace audioplay;

struct Tags { favorite: bool, custom: bool, has_color: bool, color: u32 }

// Writes the row's DisplayName to `display` and its raw custom label (the
// favorite's label, else the plain label; shown or not) to `raw_label`.
fn sync_tags(key: const u8[:], name: const u8[:], display: u8[>..]&, raw_label: u8[>..]&) -> Tags {
    let cat = stores::category_enabled("Audio");
    let show_names = stores::show_custom_names && cat;
    let show_colors = stores::show_color_tags && cat;
    let packed, fav = stores::favorite(key);
    raw_label.clear();
    raw_label.append(if fav { stores::favorite_label(key) } else { stores::label_of(key) });
    let raw_color = stores::color_of(key);

    display.clear();
    if show_names && raw_label.len > 0 && raw_label != name {
        display.append(raw_label);
        display.append("  [");
        display.append(name);
        display.push(']');
    } else {
        display.append(name);
    }
    var t = Tags { favorite: fav, custom: fav || trim(raw_label).len > 0 || trim(raw_color).len > 0,
                   has_color: false, color: 0 };
    if show_colors {
        let c, ok = parse_hex_color(trim(raw_color));
        t.has_color = ok;
        t.color = c;
    }
    return t;
}

// The stores' version counters, summed: changes whenever a tag or a
// visibility setting does.
fn tags_stamp() -> i64 { stores::tags_version + stores::visibility_version }
