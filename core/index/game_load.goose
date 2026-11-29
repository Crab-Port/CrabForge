// Everything the GUI keeps for a game: the index from the RFIX caches, and
// its model lookup and ped library from the snapshot when that is current,
// else built and written to a fresh snapshot for next time.

import std;
import core.index.game_index;
import core.index.indexer;
import core.index.snapshot;
import core.index.model_lookup;
import core.peds.ped_library;
namespace index;

fn load_game(ix: Index&, ml: ModelLookup&, lib: peds::PedLibrary&, game_root: const u8[:], index_dir: const u8[:]) {
    load_cached(ix, game_root, index_dir);
    if ix.entries.len == 0 || load_snapshot(ix, ml, lib, game_root, index_dir) { return; }
    build_model_lookup(ml, ix);
    peds::build_peds(lib, ix);
    save_snapshot(ix, ml, lib, game_root, index_dir);
}
