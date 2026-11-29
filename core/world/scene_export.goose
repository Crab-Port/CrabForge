// The models and instances of a set of entities, for a glTF scene export
// (model::write_scene). Unlike a viewer scene nothing is baked or dropped.

import std;
import dictionary;
import mat;
import core.model.mesh;
import core.model.texture_catalog;
import core.model.gltf_export;
import core.world.map_placement;
import core.world.scene;
import core.index.game_index;
import core.index.model_lookup;
namespace world;

fn keep_all_meshes(hash: u32, first: i64, count: i64) -> bool { true }
fn no_progress(done: i64, total: i64) {}

// C# SceneExport.Collect: fills `set` with one mesh group per model (in
// archetype hash order) and `instances` with every finite entity whose
// model loaded. Returns how many models are missing.
fn collect_scene(set: model::MeshSet&, instances: model::Instance[>..]&, entities: const MapEntity[:],
                 ml: index::ModelLookup&, ix: index::Index&, game_root: const u8[:],
                 catalog: const model::TextureCatalog?) -> i64 {
    clear_set(set);
    var ents: MapEntity[>..] = [];
    for e in entities { if is_finite_entity(e) { ents.push(e); } }
    var loaded: LoadedModel[>..] = [];
    let missing = load_models(set, ents, ml, ix, game_root, catalog, false, loaded, keep_all_meshes, no_progress);
    stable_sort(loaded) { a, b => a.hash < b.hash };
    var index_of = dictionary<u32, i64> {};
    for l, i in loaded {
        index_of.insert(l.hash, i);
        for &m in set.meshes[l.first_mesh..l.first_mesh + l.mesh_count] { m.group = i; }
    }
    for e in ents {
        let m = index_of.get(e.archetype);
        if m { instances.push(model::Instance { model: m, transform: entity_transform(e) }); }
    }
    return missing;
}
