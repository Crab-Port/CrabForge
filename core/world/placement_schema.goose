// The PSO schema a map placement resource carries: struct layouts (member
// name hashes and offsets) and enums, so field offsets that moved between
// game builds can be looked up instead of assumed.

import std;
import dictionary;
import core.carve.carver;
import core.carve.resource;
namespace world;

let SCHEMA_STRUCTS_POINTER = 0x28;
let SCHEMA_ENUMS_POINTER = 0x30;
let SCHEMA_STRUCT_COUNT = 0x48;
let SCHEMA_ENUM_COUNT = 0x4a;
let SCHEMA_STRUCT_SIZE = 0x20;
let SCHEMA_MEMBER_SIZE = 0x10;
let SCHEMA_ENUM_SIZE = 0x18;
let SCHEMA_ENUM_VALUE_SIZE = 0x10;

struct SchemaMember { name: u32, offset: i32, kind: u32, reference: u32 }

// Its members are rows `first..first + count` of the members array it was
// read with.
struct SchemaStruct { name: u32, size: i32, first: i64, count: i64 }

struct SchemaEnumValue { key: u32, value: i32 }
struct SchemaEnum { name: u32, first: i64, count: i64 }

fn clamp_i32(v: u32) -> i32 { min(v, 0x7fffffff) as i32 }

fn schema_structs(r: carve::Res, out: SchemaStruct[>..]&, members: SchemaMember[>..]&) {
    let table = carve::sys_off(r, r.u64at(SCHEMA_STRUCTS_POINTER));
    if table < 0 { return; }
    let n: i64 = r.u16at(SCHEMA_STRUCT_COUNT);
    if n > 4096 || table + n * SCHEMA_STRUCT_SIZE > r.sys.len { return; }
    for i in n {
        let row = table + SCHEMA_STRUCT_SIZE * i;
        let count: i64 = r.u16at(row + 0x1e);
        let at = carve::sys_off(r, r.u64at(row + 0x10));
        if at < 0 || at + count * SCHEMA_MEMBER_SIZE > r.sys.len { continue; }
        let first = members.len;
        for k in count {
            let m = at + SCHEMA_MEMBER_SIZE * k;
            members.push(SchemaMember { name: r.u32at(m), offset: clamp_i32(r.u32at(m + 4)),
                                        kind: r.u32at(m + 8), reference: r.u32at(m + 12) });
        }
        out.push(SchemaStruct { name: r.u32at(row), size: clamp_i32(r.u32at(row + 0x18)), first: first, count: count });
    }
}

// The first readable struct called `name`; its members land in `members`.
fn schema_struct(r: carve::Res, name: u32, members: SchemaMember[>..]&) -> SchemaStruct, bool {
    var all: SchemaStruct[>..] = [];
    schema_structs(r, all, members);
    for s in all {
        if s.name == name { return s, true; }
    }
    return default<SchemaStruct>(), false;
}

fn offset_of(s: SchemaStruct, members: const SchemaMember[:], member: u32) -> i32, bool {
    for m in members[s.first..s.first + s.count] {
        if m.name == member { return m.offset, true; }
    }
    return 0, false;
}

// Each enum's values keep the first value given for a key, in file order.
fn schema_enums(r: carve::Res, out: SchemaEnum[>..]&, values: SchemaEnumValue[>..]&) {
    let table = carve::sys_off(r, r.u64at(SCHEMA_ENUMS_POINTER));
    if table < 0 { return; }
    let n: i64 = r.u16at(SCHEMA_ENUM_COUNT);
    if n > 4096 || table + n * SCHEMA_ENUM_SIZE > r.sys.len { return; }
    var seen = dictionary<u32, bool> {};
    for i in n {
        let row = table + SCHEMA_ENUM_SIZE * i;
        let count: i64 = min(r.u32at(row + 0x10), 4096);
        let at = carve::sys_off(r, r.u64at(row + 8));
        if at < 0 || at + count * SCHEMA_ENUM_VALUE_SIZE > r.sys.len { continue; }
        let first = values.len;
        seen.clear();
        for k in count {
            let v = at + SCHEMA_ENUM_VALUE_SIZE * k;
            if seen.insert(r.u32at(v + 8), true) {
                values.push(SchemaEnumValue { key: r.u32at(v + 8), value: r.u32at(v) as! i32 });
            }
        }
        out.push(SchemaEnum { name: r.u32at(row), first: first, count: values.len - first });
    }
}
