use std::path::PathBuf;

use clockwork::prelude::*;
use indoc::indoc;

fn parse_state(cwl: &str) -> (Level, BoardState) {
    let level = parse_level(cwl).expect("parse level");
    let state = BoardState::from_level(&level);
    (level, state)
}

fn load(pack: &str, index: usize) -> Level {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../levels/pm3d_packs")
        .join(format!("{pack}.cwl"));
    load_level_from_pack(path, index).expect("load level")
}

fn assert_unsolvable(level: &Level) {
    for algorithm in [Algorithm::Bfs, Algorithm::AStar, Algorithm::IdaStar] {
        let solver = Solver::new(level).unwrap();
        let opts = SearchOptions {
            algorithm,
            ..SearchOptions::default()
        };
        let mut stats = SearchStats::new();
        assert_eq!(
            solver.search_with_observer(&opts, &mut stats),
            Err(SearchError::NoSolution),
            "algorithm {algorithm:?}"
        );
        assert_eq!(stats.expanded(), 0, "algorithm {algorithm:?}");
    }
}

#[test]
fn frozen_cluster_detects_mutually_blocked_corridor_crates() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
r $ $ .
# # # #
. # # #
"""
"#});
    let immobile = immobile_crates(&level, &state);
    assert_eq!(
        immobile,
        vec![Move::new(Face::F, 1, 1), Move::new(Face::F, 1, 2)]
    );
    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert!(is_deadlocked(&level, &state));
    assert_eq!(report.immobile_crates, immobile);
    assert_eq!(report.stranded_crates, immobile);
    assert_unsolvable(&level);
}

#[test]
fn frozen_cluster_detects_wall_locked_block() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
# $ $ #
# $ $ .
. . . #
"""
"#});
    let immobile = immobile_crates(&level, &state);
    assert_eq!(immobile.len(), 4);
    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert_unsolvable(&level);
}

#[test]
fn movable_crate_is_not_frozen() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
r $ _ .
# # # #
# # # #
"""
"#});
    assert!(immobile_crates(&level, &state).is_empty());
    assert!(!analyze_deadlock(&level, &state).deadlocked);
}

#[test]
fn frozen_extra_crate_does_not_block_solution() {
    let (mut level, _) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
r $ . _
# # # #
# # # #
"""
"#});
    let topology = Topology::new(level.size);
    let extra_index = topology.cell_index(Face::F, 1, 3);
    level.cells[extra_index] = CELL_CRATE;
    let state = BoardState::from_level(&level);
    let extra = Move::new(Face::F, 1, 3);
    assert_eq!(static_dead_crates(&level, &state), vec![extra]);
    assert_eq!(immobile_crates(&level, &state), vec![extra]);
    let report = analyze_deadlock(&level, &state);
    assert!(!report.deadlocked);
    assert_eq!(report.immobile_crates, vec![extra]);
    assert_eq!(report.stranded_crates, vec![extra]);

    for algorithm in [Algorithm::Bfs, Algorithm::AStar, Algorithm::IdaStar] {
        let solver = Solver::new(&level).unwrap();
        let opts = SearchOptions {
            algorithm,
            strategy: Strategy::Optimal,
            ..SearchOptions::default()
        };
        let result = solver.search(&opts).unwrap();
        assert_eq!(result.solution.len(), 1, "algorithm {algorithm:?}");
        assert_eq!(result.solution.moves[0], Move::new(Face::F, 1, 0));
        verify_solution(&level, &result.solution).unwrap();
    }

    let solver = Solver::new(&level).unwrap();
    let quick = SearchOptions {
        algorithm: Algorithm::AStar,
        strategy: Strategy::Quick,
        ..SearchOptions::default()
    };
    let result = solver.search(&quick).unwrap();
    assert_eq!(result.solution.len(), 1);
    verify_solution(&level, &result.solution).unwrap();
}

#[test]
fn no_pusher_state_is_deadlocked_unless_solved() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
_ $ _ .
# # # #
# # # #
"""
"#});
    assert!(analyze_deadlock(&level, &state).deadlocked);
    assert_unsolvable(&level);

    let (solved_level, _) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
_ _ * _
# # # #
# # # #
"""
"#});
    let solved_state = BoardState::from_level(&solved_level);
    assert!(!analyze_deadlock(&solved_level, &solved_state).deadlocked);
}

#[test]
fn static_dead_crate_is_reported_as_frozen_and_stranded() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
# $ # .
# # # _
r # # _
"""
"#});
    let crate_cell = Move::new(Face::F, 1, 1);
    assert_eq!(static_dead_crates(&level, &state), vec![crate_cell]);
    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert_eq!(report.immobile_crates, vec![crate_cell]);
    assert_eq!(report.stranded_crates, vec![crate_cell]);
}

#[test]
fn immobile_pushers_strand_crate_on_first_level() {
    let level = load("01_practice", 1);
    let mut state = BoardState::from_level(&level);
    let event = state.apply_move(Face::R, 1, 0);
    assert!(event.ok);
    let pushed = event.pushed.expect("pusher pushed");
    assert!(is_pusher_value(pushed.old_value));
    assert_eq!(pushed.from, Move::new(Face::R, 0, 0));

    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert_eq!(report.immobile_crates, vec![Move::new(Face::F, 0, 3)]);
    assert_eq!(report.stranded_crates, vec![Move::new(Face::F, 0, 3)]);
    assert_eq!(
        immobile_crates(&level, &state),
        vec![Move::new(Face::F, 0, 3)]
    );
    assert!(is_deadlocked(&level, &state));

    for algorithm in [Algorithm::Bfs, Algorithm::AStar, Algorithm::IdaStar] {
        let solver = Solver::from_state(&level, &state).unwrap();
        let opts = SearchOptions {
            algorithm,
            ..SearchOptions::default()
        };
        let mut stats = SearchStats::new();
        assert_eq!(
            solver.search_with_observer(&opts, &mut stats),
            Err(SearchError::NoSolution),
            "algorithm {algorithm:?}"
        );
        assert_eq!(stats.expanded(), 0, "algorithm {algorithm:?}");
    }
}

#[test]
fn other_first_move_on_first_level_remains_solvable() {
    let level = load("01_practice", 1);
    let mut state = BoardState::from_level(&level);
    assert!(state.apply_move(Face::R, 0, 0).ok);
    assert!(!is_deadlocked(&level, &state));
    let solver = Solver::from_state(&level, &state).unwrap();
    let result = solver.search(&SearchOptions::default()).unwrap();
    let mut replay = state.clone();
    replay.apply_solution(&result.solution).unwrap();
    assert!(replay.is_solved());
    assert_eq!(result.solution.len(), 3);
}

#[test]
fn invalid_state_returns_default_report() {
    let (level, _) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
r $ _ .
# # # #
# # # #
"""
"#});
    let other = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ _ .
# # # #
# # # #
# # # #
"""
"#})
    .1;
    assert_eq!(analyze_deadlock(&level, &other), DeadlockReport::default());
    assert!(immobile_crates(&level, &other).is_empty());
    assert!(static_dead_crates(&level, &other).is_empty());
}

#[test]
fn frozen_crate_blocks_pusher_ray_and_freezes_chain() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
_ _ _ _
r $ $ #
. . _ _
_ _ _ _
"""
"#});
    let blocked = Move::new(Face::F, 1, 2);
    let behind = Move::new(Face::F, 1, 1);
    assert_eq!(immobile_crates(&level, &state), vec![behind, blocked]);
    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert_eq!(report.immobile_crates, vec![behind, blocked]);
    assert_eq!(report.stranded_crates, vec![behind, blocked]);
    assert_unsolvable(&level);
}

#[test]
fn stranded_crate_in_separate_corridor_causes_deadlock() {
    let (level, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ . .
# # # #
r $ _ _
# # # #
"""
"#});
    let report = analyze_deadlock(&level, &state);
    assert!(report.deadlocked);
    assert!(report.immobile_crates.is_empty());
    assert_eq!(report.stranded_crates, vec![Move::new(Face::F, 2, 1)]);
}

#[test]
fn crates_on_cells_filters_by_mask() {
    let (_, state) = parse_state(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
# # # #
r $ . $
# # # #
. # # #
"""
"#});
    let topology = state.topology();
    let mut mask = vec![false; topology.cell_count()];
    let first = topology.cell_index(Face::F, 1, 1);
    mask[first] = true;
    assert_eq!(
        crates_on_cells(&state, &mask),
        vec![Move::new(Face::F, 1, 1)]
    );
}
