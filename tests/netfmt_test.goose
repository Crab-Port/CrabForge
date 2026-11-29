// netfmt against what .NET 10 printed for the same values (invariant culture).

import std;
import core.netfmt;
import tests.check;
namespace netfmt_test;

fn fixed(v: f64, decimals: i64, want: const u8[:]) {
    var s: u8[>..] = [];
    netfmt::fixed(s, v, decimals);
    check::that(s == want, str("netfmt F", decimals, " of ", v, ": got ", s, ", want ", want));
}

fn optional(v: f64, places: i64, want: const u8[:]) {
    var s: u8[>..] = [];
    netfmt::optional(s, v, places);
    check::that(s == want, str("netfmt 0.## of ", v, ": got ", s, ", want ", want));
}

fn ::test_netfmt() {
    netfmt_test::fixed(345.25, 0, "345");
    netfmt_test::fixed(345.25, 1, "345.2");
    netfmt_test::fixed(345.25, 2, "345.25");
    netfmt_test::fixed(345.25, 3, "345.250");
    netfmt_test::fixed(0.125, 0, "0");
    netfmt_test::fixed(0.125, 1, "0.1");
    netfmt_test::fixed(0.125, 2, "0.12");
    netfmt_test::fixed(0.125, 3, "0.125");
    netfmt_test::fixed(2.5, 0, "2");
    netfmt_test::fixed(3.5, 0, "4");
    netfmt_test::fixed(0.5, 0, "0");
    netfmt_test::fixed(1.5, 0, "2");
    netfmt_test::fixed(100.5, 0, "100");
    netfmt_test::fixed(0.05, 1, "0.1");
    netfmt_test::fixed(2.675, 2, "2.67");
    netfmt_test::fixed(2.675, 1, "2.7");
    netfmt_test::fixed(1.25, 1, "1.2");
    netfmt_test::fixed(1.35, 1, "1.4");
    netfmt_test::fixed(0.25, 1, "0.2");
    netfmt_test::fixed(345.75, 1, "345.8");
    netfmt_test::fixed(12345.65, 1, "12345.6");
    netfmt_test::fixed(0.00001, 2, "0.00");
    netfmt_test::fixed(-0.04, 0, "-0");
    netfmt_test::fixed(-0.04, 1, "-0.0");
    netfmt_test::fixed(-0.04, 3, "-0.040");
    netfmt_test::fixed(-0.0, 1, "-0.0");
    netfmt_test::fixed(-0.5, 0, "-0");
    netfmt_test::fixed(-1.5, 0, "-2");
    netfmt_test::fixed(-2.5, 0, "-2");
    netfmt_test::fixed(9.95, 1, "9.9");
    netfmt_test::fixed(9.96, 0, "10");
    netfmt_test::fixed(9.96, 1, "10.0");
    netfmt_test::fixed(0.995, 1, "1.0");
    netfmt_test::fixed(99.95, 1, "100.0");
    netfmt_test::fixed(1e21, 0, "1000000000000000000000");
    netfmt_test::fixed(123456789012345678.0, 0, "123456789012345680");
    netfmt_test::fixed(29.97002997002997, 3, "29.970");
    netfmt_test::fixed(0.0, 1, "0.0");
    netfmt_test::optional(345.25, 2, "345.25");
    netfmt_test::optional(0.125, 2, "0.13");
    netfmt_test::optional(2.5, 2, "2.5");
    netfmt_test::optional(2.675, 2, "2.68");
    netfmt_test::optional(0.00001, 2, "0");
    netfmt_test::optional(-0.04, 2, "-0.04");
    netfmt_test::optional(-0.0, 2, "-0");
    netfmt_test::optional(9.95, 2, "9.95");
    netfmt_test::optional(0.995, 2, "1");
    netfmt_test::optional(1e21, 2, "1000000000000000000000");
    netfmt_test::optional(123456789012345678.0, 2, "123456789012346000");
    netfmt_test::optional(29.97002997002997, 2, "29.97");
    netfmt_test::optional(30.0, 2, "30");
    netfmt_test::optional(0.0, 2, "0");
    netfmt_test::fixed(1.0 / 0.0, 1, "Infinity");
}
