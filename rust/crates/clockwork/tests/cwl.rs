use std::fs;
use std::path::{Path, PathBuf};

use clockwork::prelude::*;
use indoc::indoc;

fn pack_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../levels/pm3d_packs")
}

fn pack_path(name: &str) -> PathBuf {
    pack_dir().join(format!("{name}.cwl"))
}

#[test]
fn load_level_from_pack_matches_known_values() {
    let level = load_level_from_pack(pack_path("12_impossible"), 1).unwrap();
    assert_eq!(level.id, "pm3d-12-001");
    assert_eq!(level.par, 81);
    assert_eq!(level.size, 4);
    let state = BoardState::from_level(&level);
    assert_eq!(state.get_cell(Face::U, 0, 0), pusher_value(Dir::R));
    assert_eq!(state.get_cell(Face::U, 0, 2), CELL_CRATE);
    assert!(state.is_dest(Face::U, 0, 2));
    assert_eq!(state.get_cell(Face::L, 0, 0), CELL_WALL);
}

#[test]
fn parse_all_builtin_packs() {
    let mut files: Vec<PathBuf> = fs::read_dir(pack_dir())
        .unwrap()
        .filter_map(|entry| entry.ok().map(|e| e.path()))
        .filter(|path| path.extension().and_then(|e| e.to_str()) == Some("cwl"))
        .collect();
    files.sort();
    assert_eq!(files.len(), 12);
    let mut total = 0usize;
    for file in files {
        let levels = load_pack_file(&file).unwrap();
        assert_eq!(levels.len(), 900, "pack {}", file.display());
        for level in levels {
            assert_eq!(level.size, 4);
            assert_eq!(level.cells.len(), 96);
            assert_eq!(level.dest.len(), 96);
            assert!(level.par > 0);
            assert!(level.id.starts_with("pm3d-"));
            total += 1;
        }
    }
    assert_eq!(total, 10_800);
}

#[test]
fn parse_pack_metadata() {
    let levels = load_pack_file(pack_path("01_practice")).unwrap();
    let first = &levels[0];
    assert_eq!(first.id, "pm3d-01-001");
    assert_eq!(first.title, "Practice #1");
    assert_eq!(first.pack, "01_practice");
    assert_eq!(first.difficulty, "Practice");
    assert_eq!(first.par, 4);
    assert_eq!(first.default_face, DefaultFace::Wall);
    let last = levels.last().unwrap();
    assert_eq!(last.id, "pm3d-01-900");
}

#[test]
fn parse_level_single_document() {
    let text = indoc! {r#"
format = "cwl/1"
id = "single-1"
title = "Single"
size = 4
par = 3
default_face = "wall"
solution = "F11 bad F12"

[faces]
F = """
r $ _ .
# # # #
# # # #
# # # #
"""
"#};
    let level = parse_level(text).unwrap();
    assert_eq!(level.id, "single-1");
    assert_eq!(level.title, "Single");
    assert_eq!(level.par, 3);
    assert_eq!(level.solution.len(), 2);
    assert_eq!(level.solution.moves[0], Move::new(Face::F, 0, 0));
    assert_eq!(level.solution.moves[1], Move::new(Face::F, 0, 1));
}

#[test]
fn parse_extended_with_comma_coordinates() {
    let size = 10usize;
    let total = FACE_COUNT * size * size;
    let mut cells = vec![CELL_EMPTY; total];
    // F(10,1) facing up -> F(9,1) pipe, serialized as "F10,1:1"
    cells[cell_index(Face::F, 9, 0, size)] = pusher_value(Dir::U);
    cells[cell_index(Face::F, 8, 0, size)] = pipe_value(Dir::U);
    // R(1,10) facing right -> B(1,1) pipe, serialized as "R1,10:1"
    cells[cell_index(Face::R, 0, 9, size)] = pusher_value(Dir::R);
    cells[cell_index(Face::B, 0, 0, size)] = pipe_value(Dir::R);
    let level = Level {
        id: "large-ext".to_owned(),
        size,
        par: 4,
        default_face: DefaultFace::Empty,
        cells,
        dest: vec![0; total],
        ..Level::default()
    };
    let text = write_level(&level).unwrap();
    assert!(text.contains("F10,1:1"), "{text}");
    assert!(text.contains("R1,10:1"), "{text}");
    let roundtrip = parse_level(&text).unwrap();
    assert_eq!(roundtrip.cells, level.cells);
    assert_eq!(roundtrip.extended.len(), 2);
}

#[test]
fn write_level_round_trip() {
    let level = load_level_from_pack(pack_path("12_impossible"), 1).unwrap();
    let text = write_level(&level).unwrap();
    let parsed = parse_level(&text).unwrap();
    assert_eq!(parsed.id, level.id);
    assert_eq!(parsed.title, level.title);
    assert_eq!(parsed.pack, level.pack);
    assert_eq!(parsed.difficulty, level.difficulty);
    assert_eq!(parsed.size, level.size);
    assert_eq!(parsed.par, level.par);
    assert_eq!(parsed.default_face, level.default_face);
    assert_eq!(parsed.cells, level.cells);
    assert_eq!(parsed.dest, level.dest);
    assert_eq!(parsed.solution, level.solution);
}

#[test]
fn write_level_preserves_extended_pipes() {
    let text = indoc! {r#"
format = "cwl/1"
id = "ext"
size = 4
par = 2
default_face = "wall"
extended = ["F11:2"]

[faces]
F = """
r _ _ _
_ $ _ _
_ _ _ _
_ . _ _
"""
"#};
    let level = parse_level(text).unwrap();
    let written = write_level(&level).unwrap();
    let parsed = parse_level(&written).unwrap();
    assert_eq!(parsed.cells, level.cells);
    assert_eq!(parsed.dest, level.dest);
    assert_eq!(parsed.extended, vec!["F11:2".to_owned()]);
}

#[test]
fn write_pack_round_trip() {
    let levels = load_pack_file(pack_path("02_beginner")).unwrap();
    let subset = &levels[..8];
    let text = write_pack(subset).unwrap();
    let parsed = parse_pack(&text).unwrap();
    assert_eq!(parsed.len(), subset.len());
    for (a, b) in subset.iter().zip(parsed.iter()) {
        assert_eq!(a.id, b.id);
        assert_eq!(a.par, b.par);
        assert_eq!(a.size, b.size);
        assert_eq!(a.cells, b.cells);
        assert_eq!(a.dest, b.dest);
    }
}

#[test]
fn parse_errors_are_reported() {
    let unknown_face = indoc! {r#"
format = "cwl/1"
size = 4
[faces]
Z = """
r _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#};
    assert!(parse_level(unknown_face).is_err());

    let invalid_symbol = indoc! {r#"
format = "cwl/1"
size = 4
[faces]
F = """
r ? _ _
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#};
    assert!(parse_level(invalid_symbol).is_err());

    let count_mismatch = indoc! {r#"
format = "cwl/1"
size = 4
[faces]
F = """
r $ . .
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#};
    assert!(parse_level(count_mismatch).is_err());

    let bad_extended = indoc! {r#"
format = "cwl/1"
size = 4
extended = ["F11:2"]
[faces]
F = """
r $ _ .
# # # #
# # # #
# # # #
"""
"#};
    assert!(parse_level(bad_extended).is_err());

    let unsupported = indoc! {r#"
format = "cwl/2"
size = 4
"#};
    assert!(parse_level(unsupported).is_err());

    assert!(parse_level("").is_err());
    assert!(load_level_from_pack(pack_path("01_practice"), 0).is_err());
    assert!(load_level_from_pack(pack_path("01_practice"), 901).is_err());
}

#[test]
fn target_face_load_is_lazy_and_correct() {
    let path = pack_path("12_impossible");
    let level = load_level_from_pack(&path, 900).unwrap();
    assert_eq!(level.id, "pm3d-12-900");
    let trail = Path::new(&path);
    assert!(trail.exists());
}

#[test]
fn pack_previews_match_parsed_levels() {
    let path = pack_path("01_practice");
    let previews = load_pack_previews(&path).unwrap();
    let levels = load_pack_file(&path).unwrap();
    assert_eq!(previews.len(), 900);
    assert_eq!(levels.len(), 900);
    for (preview, level) in previews.iter().zip(levels.iter()) {
        assert_eq!(preview.par, level.par);
        assert_eq!(preview.grid.chars().count(), 48);
        let mut expected = String::new();
        for face in [Face::U, Face::F, Face::R] {
            for row in 0..4 {
                for col in 0..4 {
                    let index = cell_index(face, row, col, 4);
                    let cell = level.cells[index];
                    let is_dest = level.dest[index] != 0;
                    let symbol = match cell {
                        CELL_WALL => '#',
                        CELL_EMPTY => {
                            if is_dest {
                                '.'
                            } else {
                                '_'
                            }
                        }
                        CELL_CRATE => {
                            if is_dest {
                                '*'
                            } else {
                                '$'
                            }
                        }
                        value if is_pusher_value(value) => {
                            let ch = pusher_dir(value).code();
                            if is_dest { ch.to_ascii_uppercase() } else { ch }
                        }
                        _ => '?',
                    };
                    expected.push(symbol);
                }
            }
        }
        assert_eq!(preview.grid, expected, "preview mismatch at {}", level.id);
    }
    assert_eq!(
        load_pack_previews(pack_path("12_impossible"))
            .unwrap()
            .len(),
        900
    );
    assert!(load_pack_previews(pack_path("missing")).is_err());
}

#[test]
fn text_pack_helpers_match_file_helpers() {
    let path = pack_path("01_practice");
    let text = fs::read_to_string(&path).unwrap();
    let previews = parse_pack_previews_text(&text).unwrap();
    assert_eq!(previews.len(), 900);
    assert_eq!(previews[0].par, 4);
    assert_eq!(previews[0].grid.chars().count(), 48);

    let level = parse_level_from_pack_text(&text, 900).unwrap();
    assert_eq!(level.id, "pm3d-01-900");
    assert!(parse_level_from_pack_text(&text, 0).is_err());
    assert!(parse_level_from_pack_text(&text, 901).is_err());

    let entries = parse_pack_entries("[ [levels] ]\n");
    assert!(entries.is_empty());
}
