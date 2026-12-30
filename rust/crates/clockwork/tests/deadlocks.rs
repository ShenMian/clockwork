use clockwork::prelude::*;
use indoc::indoc;

fn parse_state(cwl: &str) -> (Level, BoardState) {
    let level = parse_level(cwl).expect("parse level");
    let state = BoardState::from_level(&level);
    (level, state)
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
    let frozen = frozen_crates(&level, &state);
    assert_eq!(
        frozen,
        vec![Move::new(Face::F, 1, 1), Move::new(Face::F, 1, 2)]
    );
    let report = deadlock_report(&level, &state);
    assert!(report.deadlocked);
    assert!(is_deadlocked(&level, &state));
    assert_eq!(report.frozen_crates, frozen);
    assert_eq!(report.stranded_crates, frozen);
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
    let frozen = frozen_crates(&level, &state);
    assert_eq!(frozen.len(), 4);
    let report = deadlock_report(&level, &state);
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
    assert!(frozen_crates(&level, &state).is_empty());
    assert!(!deadlock_report(&level, &state).deadlocked);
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
    assert_eq!(dead_crates(&level, &state), vec![extra]);
    assert_eq!(frozen_crates(&level, &state), vec![extra]);
    let report = deadlock_report(&level, &state);
    assert!(!report.deadlocked);
    assert_eq!(report.frozen_crates, vec![extra]);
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
    assert!(deadlock_report(&level, &state).deadlocked);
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
    assert!(!deadlock_report(&solved_level, &solved_state).deadlocked);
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
    assert_eq!(dead_crates(&level, &state), vec![crate_cell]);
    let report = deadlock_report(&level, &state);
    assert!(report.deadlocked);
    assert_eq!(report.frozen_crates, vec![crate_cell]);
    assert_eq!(report.stranded_crates, vec![crate_cell]);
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
    assert_eq!(deadlock_report(&level, &other), DeadlockReport::default());
    assert!(frozen_crates(&level, &other).is_empty());
}
