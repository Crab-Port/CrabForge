// The game folder's .ttpf texture stores for the tree and the file list
// (LoadTextureStoresAsync). A worker opens them, as the C# did on the
// thread pool, and hands each store's texture index back; the main thread
// adds them to the tree as they arrive.

import std;
import core.fsutil;
import core.ttpf.texture;
import core.ttpf.store;
import gui.game;
import gui.stores.textmap;
import gui.explorer.tree;
namespace explorer;

struct TexStore { path_at: i64, path_len: i64, file_len: i64, first: i64, count: i64, node: i64 }

var tex_stores: TexStore[>..];
var tex_paths: u8[>..];
var textures: ttpf::TtpfTexture[>..];
var tex_worker: i64 = -1;
var tex_generation: i64 = 0;

fn store_path(s: TexStore) -> const u8[:] { tex_paths[s.path_at..s.path_at + s.path_len] }

fn store_textures(s: TexStore) -> const ttpf::TtpfTexture[:] { textures[s.first..s.first + s.count] }

struct StoreJob { root: u8[], generation: i64 }
struct StoreFound { generation: i64, path: u8[], file_len: i64, textures: ttpf::TtpfTexture[] }
struct StoresDone { generation: i64 }

thread_fn store_worker(job: StoreJob) {
    var listing: u8[>..] = [];
    fsutil::find_files(job.root, ".ttpf", listing);
    let files = split(listing, '\n');
    var order: i64[>..] = [];
    for f, i in files { if f.len > 0 { order.push(i); } }
    stable_sort(order) { a, b => stores::compare_ci(files[a], files[b]) < 0 };
    var st = ttpf::TtpfStore { .. };
    for i in order {
        let err = ttpf::open(files[i], st);
        if err.len > 0 { continue; }
        qput(StoreFound { generation: job.generation, path: copy(st.path), file_len: st.file_len, textures: copy(st.textures) });
    }
    qput(StoresDone { generation: job.generation });
}

fn load_texture_stores() {
    tex_stores.clear();
    tex_paths.clear();
    textures.clear();
    tex_generation++;
    if game::root.len == 0 || !is_dir(game::root) { return; }
    if tex_worker >= 0 { thread_wait(tex_worker); tex_worker = -1; }
    tex_worker = thread_spawn(store_worker, StoreJob { root: copy(game::root), generation: tex_generation });
}

// Takes what the worker found; true when the tree changed.
fn poll_texture_stores() -> bool {
    var changed = false;
    loop {
        let s, got = qpoll<StoreFound>();
        if !got { break; }
        if s.generation != tex_generation { continue; }
        let node = add_file_node(NK_TEXTURE_STORE, s.path);
        nodes[node].count = s.textures.len;
        nodes[node].store = tex_stores.len;
        tex_stores.push(TexStore { path_at: tex_paths.len, path_len: s.path.len, file_len: s.file_len,
                                   first: textures.len, count: s.textures.len, node: node });
        tex_paths.append(s.path);
        textures.append(s.textures);
        changed = true;
    }
    loop {
        let d, got = qpoll<StoresDone>();
        if !got { break; }
        if d.generation == tex_generation && tex_worker >= 0 { thread_wait(tex_worker); tex_worker = -1; }
    }
    return changed;
}
