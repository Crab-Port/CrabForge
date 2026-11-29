// CrabForge, the command line: goose build crabforge.goose && ./crabforge

import std;
import os;
import cli.dispatch;

fn main() {
    let argv = args();
    exit(cli::run(argv[1..]));
}
