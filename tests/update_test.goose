import std;
import core.update.updater;
import tests.check;

fn ::test_update() {
    check::that(update::newer("goose-v0.9.2", "0.9.1"), "update newer patch");
    check::that(update::newer("goose-v1.0", "0.9.9.9"), "update newer major");
    check::that(!update::newer("goose-v0.9.1", "0.9.1"), "update same is not newer");
    check::that(!update::newer("goose-v0.9.0", "0.9.1"), "update older is not newer");
    check::that(update::newer("v0.10.0-rc1", "0.9.1"), "update suffix ignored");
    check::that(!update::newer("goose-vX", "0.9.1"), "update garbage tag");
    let text = """
        [{"tag_name":"v0.9.5","draft":false,"prerelease":false,"html_url":"https://github.com/Crab-Port/CrabForge/releases/tag/v0.9.5","assets":[]},
         {"tag_name":"goose-v0.9.3","draft":false,"prerelease":false,"html_url":"https://github.com/Crab-Port/CrabForge/releases/tag/goose-v0.9.3",
          "assets":[{"name":"CrabForge-goose-linux-x64.tar.gz","browser_download_url":"https://github.com/x/l.tgz"},
                    {"name":"CrabForge-goose-win-x64.zip","browser_download_url":"https://github.com/x/w.zip"}]},
         {"tag_name":"goose-v0.9.4","draft":true,"prerelease":false,"assets":[]},
         {"tag_name":"goose-v0.9.2","draft":false,"prerelease":false,"assets":[]}]
        """;
    var buf: u8[>..] = [];
    buf.append(text);
    var info = update::Info { .. };
    check::that(update::pick_release(buf, "0.9.1", info), "update finds the goose release");
    check::that(info.tag == "goose-v0.9.3", "update picks the newest non-draft goose tag");
    check::that(info.version == "0.9.3", "update version text");
    check::that(info.asset_url.len > 0, "update finds this platform's asset");
    var none = update::Info { .. };
    check::that(!update::pick_release(buf, "0.9.3", none), "update nothing newer");
}
