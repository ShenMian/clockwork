use std::path::PathBuf;

use clockwork::prelude::*;
use indoc::indoc;

fn pack_path(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../levels/pm3d_packs")
        .join(format!("{name}.cwl"))
}

fn simple_level() -> Level {
    parse_level(indoc! {r#"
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
    .unwrap()
}

fn crate_indices(cells: &[u8]) -> Vec<usize> {
    cells
        .iter()
        .enumerate()
        .filter(|&(_, &v)| v == CELL_CRATE)
        .map(|(i, _)| i)
        .collect()
}

fn pusher_config(cells: &[u8]) -> Vec<(usize, u8)> {
    cells
        .iter()
        .enumerate()
        .filter(|&(_, &v)| is_pusher_value(v))
        .map(|(i, &v)| (i, v))
        .collect()
}

fn check_waypoint_replay(
    initial: &BoardState,
    selected_crate: usize,
    waypoint: &CrateWaypoint,
    pushers_must_match: bool,
) {
    let topology = initial.topology();
    let dest_index = topology.cell_index(waypoint.cell.face, waypoint.cell.row, waypoint.cell.col);
    let (start_face, start_row, start_col) = topology.coord(selected_crate);
    assert_eq!(
        waypoint.trajectory.first(),
        Some(&Move::new(start_face, start_row, start_col))
    );
    assert_eq!(waypoint.trajectory.last(), Some(&waypoint.cell));
    for pair in waypoint.trajectory.windows(2) {
        let from = topology.cell_index(pair[0].face, pair[0].row, pair[0].col);
        let to = topology.cell_index(pair[1].face, pair[1].row, pair[1].col);
        let adjacent = (0..4).any(|dir| {
            let dir = Dir::from_index(dir).unwrap();
            topology.step_index(from, dir).0 == to
        });
        assert!(adjacent, "trajectory step must move to an adjacent cell");
    }
    let mut state = initial.clone();
    state.apply_solution(&waypoint.path).unwrap();
    assert_eq!(state.cells()[dest_index], CELL_CRATE);
    let initial_config = pusher_config(initial.cells());
    if pushers_must_match {
        assert_eq!(pusher_config(state.cells()), initial_config);
    } else {
        assert_ne!(pusher_config(state.cells()), initial_config);
    }
    let mut expected_crates = crate_indices(initial.cells());
    expected_crates.retain(|&i| i != selected_crate);
    let mut actual_crates = crate_indices(state.cells());
    actual_crates.retain(|&i| i != dest_index);
    assert_eq!(actual_crates, expected_crates);
}

#[test]
fn simple_waypoints_are_restorable() {
    let level = simple_level();
    let state = BoardState::from_level(&level);
    let start = Move::new(Face::F, 0, 1);
    let result = crate_waypoints(&level, &state, start, &WaypointOptions::default()).unwrap();
    assert!(result.mutating.is_empty());
    assert_eq!(result.restorable.len(), 2);
    let topology = state.topology();
    let start_idx = topology.cell_index(start.face, start.row, start.col);
    let solution = Solution::parse("F11", 4).unwrap();
    let target = Move::new(Face::F, 0, 3);
    assert_eq!(result.restorable[0].cell, start);
    assert!(result.restorable[0].path.is_empty());
    assert_eq!(result.restorable[0].trajectory, vec![start]);
    assert_eq!(result.restorable[1].cell, target);
    assert_eq!(result.restorable[1].path, solution);
    assert_eq!(
        result.restorable[1].trajectory,
        vec![start, Move::new(Face::F, 0, 2), Move::new(Face::F, 0, 3)],
        "single push should record every traversed cell"
    );
    for waypoint in &result.restorable {
        check_waypoint_replay(&state, start_idx, waypoint, true);
    }
}

#[test]
fn builtin_level_waypoints_split_into_two_classes() {
    let level = load_level_from_pack(pack_path("01_practice"), 1).unwrap();
    let state = BoardState::from_level(&level);
    let starts = crate_indices(state.cells());
    assert_eq!(starts.len(), 1);
    let selected = starts[0];
    let (face, row, col) = state.topology().coord(selected);
    let crate_cell = Move::new(face, row, col);
    let result = crate_waypoints(&level, &state, crate_cell, &WaypointOptions::default()).unwrap();
    assert_eq!(result.restorable.len(), 2);
    assert_eq!(result.mutating.len(), 1);

    let restorable_cells: Vec<Move> = result.restorable.iter().map(|w| w.cell).collect();
    let mutating_cells: Vec<Move> = result.mutating.iter().map(|w| w.cell).collect();
    assert!(restorable_cells.contains(&crate_cell));
    assert!(
        !mutating_cells
            .iter()
            .any(|cell| restorable_cells.contains(cell))
    );
    let start_waypoint = result
        .restorable
        .iter()
        .find(|waypoint| waypoint.cell == crate_cell)
        .expect("current crate cell should be restorable");
    assert!(start_waypoint.path.is_empty());

    for waypoint in &result.restorable {
        check_waypoint_replay(&state, selected, waypoint, true);
    }
    for waypoint in &result.mutating {
        check_waypoint_replay(&state, selected, waypoint, false);
        assert!(!restorable_cells.contains(&waypoint.cell));
    }
    assert!(!mutating_cells.is_empty());

    let restorable_target = result
        .restorable
        .iter()
        .find(|waypoint| waypoint.cell == Move::new(Face::F, 0, 0))
        .expect("F(0,0) should be restorable");
    assert_eq!(
        restorable_target.path.moves.len(),
        1,
        "should not append redundant pipe retraction"
    );
    let mutating_target = result
        .mutating
        .iter()
        .find(|waypoint| waypoint.cell == Move::new(Face::F, 1, 0))
        .expect("F(1,0) should be mutating");
    assert_eq!(
        mutating_target.path.moves.len(),
        4,
        "should reach F(1,0) in optimal 4 moves (par)"
    );
}

#[test]
fn skips_unnecessary_intermediate_retractions() {
    let level = load_level_from_pack(pack_path("01_practice"), 4).unwrap();
    let state = BoardState::from_level(&level);
    let crate_cell = Move::new(Face::F, 0, 0);
    let result = crate_waypoints(&level, &state, crate_cell, &WaypointOptions::default()).unwrap();
    let target = result
        .mutating
        .iter()
        .find(|waypoint| waypoint.cell == Move::new(Face::F, 2, 0))
        .expect("F(2,0) should be mutating");
    assert_eq!(
        target.path.moves.len(),
        3,
        "expected optimal 3-move path (F24 F44 U21), got {:?}",
        target.path.to_notation(level.size)
    );
    let start_idx = state.topology().cell_index(Face::F, 0, 0);
    check_waypoint_replay(&state, start_idx, target, false);
}

#[test]
fn other_crates_stay_fixed_for_all_waypoints() {
    let levels = load_pack_file(pack_path("01_practice")).unwrap();
    let level = &levels[1];
    let state = BoardState::from_level(level);
    let crates = crate_indices(state.cells());
    assert!(crates.len() >= 2, "expected a multi-crate level");
    for &selected in &crates {
        let (face, row, col) = state.topology().coord(selected);
        let crate_cell = Move::new(face, row, col);
        let result =
            crate_waypoints(level, &state, crate_cell, &WaypointOptions::default()).unwrap();
        for waypoint in &result.restorable {
            check_waypoint_replay(&state, selected, waypoint, true);
        }
        for waypoint in &result.mutating {
            check_waypoint_replay(&state, selected, waypoint, false);
        }
    }
}

#[test]
fn waypoint_limits_and_errors() {
    let level = simple_level();
    let state = BoardState::from_level(&level);
    let start = Move::new(Face::F, 0, 1);

    let too_small_states = WaypointOptions {
        max_states: Some(2),
        ..WaypointOptions::default()
    };
    assert_eq!(
        crate_waypoints(&level, &state, start, &too_small_states),
        Err(WaypointError::LimitExceeded)
    );
    let zero_states = WaypointOptions {
        max_states: Some(0),
        ..WaypointOptions::default()
    };
    assert_eq!(
        crate_waypoints(&level, &state, start, &zero_states),
        Err(WaypointError::LimitExceeded)
    );
    let zero_depth = WaypointOptions {
        max_depth: Some(0),
        ..WaypointOptions::default()
    };
    assert_eq!(
        crate_waypoints(&level, &state, start, &zero_depth),
        Err(WaypointError::LimitExceeded)
    );
    assert_eq!(
        crate_waypoints(
            &level,
            &state,
            Move::new(Face::F, 0, 2),
            &WaypointOptions::default()
        ),
        Err(WaypointError::NoCrate {
            cell: Move::new(Face::F, 0, 2)
        })
    );
    assert_eq!(
        crate_waypoints(
            &level,
            &state,
            Move::new(Face::F, 4, 0),
            &WaypointOptions::default()
        ),
        Err(WaypointError::NoCrate {
            cell: Move::new(Face::F, 4, 0)
        })
    );
    let other_level = parse_level(indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r _ _ _
_ $ _ _
_ _ . _
_ _ _ _
"""
"#})
    .unwrap();
    assert_eq!(
        crate_waypoints(
            &other_level,
            &state,
            Move::new(Face::F, 0, 1),
            &WaypointOptions::default()
        ),
        Err(WaypointError::InvalidState)
    );
}
