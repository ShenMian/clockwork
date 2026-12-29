use std::hint::black_box;
use std::path::PathBuf;

use clockwork::prelude::*;
use criterion::{Criterion, criterion_group, criterion_main};

fn level_path(pack: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../levels/pm3d_packs")
        .join(format!("{pack}.cwl"))
}

fn bench_parse(c: &mut Criterion) {
    let path = level_path("01_practice");
    let text = std::fs::read_to_string(&path).expect("read practice pack");
    c.bench_function("parse_pack_01_practice", |b| {
        b.iter(|| {
            let levels = parse_pack(black_box(&text)).expect("parse pack");
            black_box(levels.len())
        });
    });
    let impossible_path = level_path("12_impossible");
    c.bench_function("load_level_12_impossible_001", |b| {
        b.iter(|| {
            let level = load_level_from_pack(&impossible_path, 1).expect("load level");
            black_box(level.par)
        });
    });
}

fn bench_solve(c: &mut Criterion) {
    let samples = [
        ("01_practice", 1usize),
        ("04_average", 3),
        ("06_skilled", 1),
        ("08_expert", 1),
        ("11_genius", 59),
        ("12_impossible", 1),
    ];
    for (pack, index) in samples {
        let path = level_path(pack);
        let level = load_level_from_pack(&path, index).expect("load level");
        let solver = Solver::new(&level).expect("solver");
        let opts = SearchOptions::default();
        c.bench_function(&format!("bfs_{pack}_{index:03}"), |b| {
            b.iter(|| {
                let result = solver.search(black_box(&opts)).expect("solve");
                black_box(result.solution.len())
            });
        });
    }
}

criterion_group! {
    name = benches;
    config = Criterion::default().sample_size(10);
    targets = bench_parse, bench_solve
}
criterion_main!(benches);
