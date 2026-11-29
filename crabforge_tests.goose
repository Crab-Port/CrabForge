// Runs every CrabForge test: goose crabforge_tests.goose
import tests.check;
import tests.zlib_test;
import tests.rpf9_test;
import tests.carve_test;
import tests.awc_test;
import tests.shaders_test;
import tests.ttpf_test;
import tests.world_test;
import tests.model_test;
import tests.update_test;
import tests.peds_test;
import tests.gui_render_test;

fn main() {
    test_zlib();
    test_zlib_cases();
    test_rpf9();
    test_carve();
    test_awc();
    test_shaders();
    test_ttpf();
    test_world();
    test_model();
    test_update();
    test_peds();
    test_gui_render();
    check::finish();
}
