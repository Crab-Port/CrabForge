// The carver on every core: the data region is cut into 256 MiB segments
// and workers scan them independently. Workers share nothing, so results
// come back through queues; streams found by any segment are merged and
// grouped exactly as the sequential scan_archive does.
//
// Threads need `goose build`: only the CLI and GUI import this file, so the
// tests keep running in-process.

import std;
import core.carve.carver;
namespace carve;

struct ScanJob { seg: i64, start: u64, end: u64, size: u64, path: u8[] }
struct ScanProgress { bytes: u64, last: bool }
struct ScanDone { seg: i64, streams: RawStream[], blobs: RawBlob[] }

thread_fn scan_worker() {
    loop {
        let job = qget<ScanJob>();
        guard job.seg >= 0 else { break; }
        var streams: RawStream[>..] = [];
        var blobs: RawBlob[>..] = [];
        scan_range(job.path, job.start, job.end, job.size, streams, blobs) { step =>
            qput(ScanProgress { bytes: step, last: false });
        };
        // The result goes first, so a reader that sees `last` can take it.
        qput(ScanDone { seg: job.seg, streams: copy(streams), blobs: copy(blobs) });
        qput(ScanProgress { bytes: 0, last: true });
    }
}

fn scan_archive_parallel<F>(path: const u8[:], entries: Entry[>..]&, table: ZStream[>..]&,
                            start_bytes: u64 = 0, max_bytes: u64 = 0) {
    let data, ok = data_start(path);
    if !ok { return; }
    let size = file_size(path);
    let start = data + start_bytes;
    let end = if max_bytes > 0 { min(size, start + max_bytes) } else { size };
    if end <= start { return; }

    let total = end - start;
    let nseg = ((total + SEGMENT - 1) / SEGMENT) as i64;
    for i in nseg {
        let s = start + i as u64 * SEGMENT;
        qput(ScanJob { seg: i, start: s, end: min(s + SEGMENT, end), size: size, path: path });
    }
    let workers = min(nseg, max(1, hardware_threads()));
    for i in workers { qput(ScanJob { seg: -1, start: 0, end: 0, size: 0, path: "" }); }
    var ids: i64[>..] = [];
    for i in workers { ids.push(thread_spawn(scan_worker)); }

    var streams: RawStream[>..] = [];
    var blobs: RawBlob[>..] = [];
    var done: u64 = 0;
    var finished = 0;
    while finished < nseg {
        let p = qget<ScanProgress>();
        if p.last {
            let d = qget<ScanDone>();
            streams.append(d.streams);
            blobs.append(d.blobs);
            finished++;
        } else {
            done += p.bytes;
            F(min(done, total), total);
        }
    }
    for id in ids { thread_wait(id); }
    F(total, total);

    let first = entries.len;
    group_streams(streams, entries, table);
    add_blobs(blobs, entries, table);
    sort(entries[first..]) { a, b => a.offset < b.offset };
}
