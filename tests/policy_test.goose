// The C# PublicSurfaceTests in Goose: core/ declares no cipher or
// decryption code and binds no cryptography library. CrabForge locates
// resources by scanning; it never decrypts an archive's table of contents.

import std;
import os;
import core.fsutil;
import tests.check;
namespace policy_test;

fn banned(line: const u8[:]) -> bool {
    var low: u8[>..] = [];
    low.append(line);
    to_lower(low);
    let t = trim(low);
    let declares = starts_with(t, "fn ") || starts_with(t, "struct ") || starts_with(t, "root struct ")
        || starts_with(t, "enum ") || starts_with(t, "extern ") || starts_with(t, "let ") || starts_with(t, "var ");
    if !declares { return false; }
    for word in ["cipher", "decrypt", "crypto", "openssl", "libssl", "sodium", "bcrypt"] {
        if find(t, word) >= 0 { return true; }
    }
    return false;
}

fn ::test_policy() {
    var files: u8[>..] = [];
    fsutil::find_files(str(resource_dir(), "core"), ".goose", files);
    var count = 0;
    var bad = 0;
    var text: u8[>..] = [];
    each_split(files, '\n') {
        if it.len > 0 {
            count++;
            text.clear();
            if read_file(it, text) {
                each_split(text, '\n') { line =>
                    if policy_test::banned(line) { bad++; print("policy: ", line); }
                };
            }
        }
    };
    check::that(count > 40, "policy test sees the core sources");
    check::eq(bad, 0, "no cipher, decryption or cryptography declarations in core");
}
