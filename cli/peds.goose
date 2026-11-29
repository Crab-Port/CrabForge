// The peds command: characters and animals, as the Peds page lists them.

import std;
import core.index.game_index;
import core.peds.ped_library;
import cli.text;
import cli.index_view;
namespace cli;

fn cmd_peds(root: const u8[:], has_filter: bool, filter: const u8[:]) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    var lib = peds::PedLibrary { .. };
    peds::build_peds(lib, ix);
    var shown = 0;
    for c in lib.characters {
        let name = peds::character_name(lib, c);
        if has_filter && !contains_ci(name, filter) { continue; }
        let pieces = peds::pieces_of(lib, c);
        var line: u8[>..] = [];
        col(line, name, 44);
        line.push(' ');
        col(line, peds::kind_label(c.kind), 10);
        line.push(' ');
        col(line, c.body, 5);
        line.push(' ');
        rcol(line, str(pieces.len), 3);
        line.append(" pieces   ");
        for p, i in pieces {
            if i > 0 { line.append(", "); }
            line.append(index::name(ix, ix.entries[p.entry]));
        }
        print(line);
        shown++;
    }
    print(n0(shown), " characters");
    return if ix.entries.len == 0 { 1 } else { 0 };
}
