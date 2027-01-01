use std::fs;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use clockwork::prelude::*;
use indoc::indoc;

fn pack_path(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../levels/pm3d_packs")
        .join(format!("{name}.cwl"))
}

fn load(pack: &str, index: usize) -> Level {
    load_level_from_pack(pack_path(pack), index).expect("load level")
}

fn parse_state(cwl: &str) -> (Level, BoardState) {
    let level = parse_level(cwl).expect("parse level");
    let state = BoardState::from_level(&level);
    (level, state)
}

#[test]
fn bfs_solves_sample_levels_optimally() {
    let samples = [
        ("01_practice", 1usize, 4usize),
        ("02_beginner", 1, 7),
        ("04_average", 3, 14),
        ("06_skilled", 1, 25),
        ("09_extreme", 1, 60),
        ("12_impossible", 1, 81),
    ];
    for (pack, index, expected_par) in samples {
        let level = load(pack, index);
        assert_eq!(level.par as usize, expected_par);
        let solver = Solver::new(&level).unwrap();
        let result = solver.search(&SearchOptions::default()).unwrap();
        assert!(result.optimal, "{pack}#{index} should be optimal");
        assert_eq!(
            result.solution.len(),
            expected_par,
            "{pack}#{index} solution length"
        );
        let report = verify_solution(&level, &result.solution).unwrap();
        assert_eq!(report.moves_applied, expected_par);
        assert!(result.expanded > 0);
    }
}

#[test]
fn a_star_optimal_matches_bfs() {
    for (pack, index) in [
        ("01_practice", 1usize),
        ("04_average", 3),
        ("06_skilled", 1),
    ] {
        let level = load(pack, index);
        let solver = Solver::new(&level).unwrap();
        let opts = SearchOptions {
            algorithm: Algorithm::AStar,
            strategy: Strategy::Optimal,
            ..SearchOptions::default()
        };
        let result = solver.search(&opts).unwrap();
        assert!(result.optimal);
        assert_eq!(result.solution.len(), level.par as usize);
        verify_solution(&level, &result.solution).unwrap();
    }
}

#[test]
fn ida_star_solves_optimally() {
    for (pack, index) in [
        ("01_practice", 1usize),
        ("02_beginner", 1),
        ("04_average", 3),
    ] {
        let level = load(pack, index);
        let solver = Solver::new(&level).unwrap();
        let opts = SearchOptions {
            algorithm: Algorithm::IdaStar,
            ..SearchOptions::default()
        };
        let result = solver.search(&opts).unwrap();
        assert!(result.optimal);
        assert_eq!(result.solution.len(), level.par as usize);
        verify_solution(&level, &result.solution).unwrap();
    }
}

#[test]
fn quick_a_star_finds_valid_solution() {
    for (pack, index) in [("01_practice", 1usize), ("04_average", 3)] {
        let level = load(pack, index);
        let solver = Solver::new(&level).unwrap();
        let opts = SearchOptions {
            algorithm: Algorithm::AStar,
            strategy: Strategy::Quick,
            ..SearchOptions::default()
        };
        let result = solver.search(&opts).unwrap();
        assert!(!result.optimal);
        assert!(result.solution.len() >= level.par as usize);
        verify_solution(&level, &result.solution).unwrap();
    }
}

fn synthetic_five_by_five_level() -> Level {
    let size = 5;
    let rows = ["r$__.", ".__$l", "r$__.", ".__$l", "r$__."];
    let total = FACE_COUNT * size * size;
    let mut cells = vec![CELL_WALL; total];
    let mut dest = vec![0u8; total];
    let face = Face::F;
    for (row, line) in rows.iter().enumerate() {
        for (col, symbol) in line.chars().enumerate() {
            let index = cell_index(face, row, col, size);
            match symbol {
                '_' => cells[index] = CELL_EMPTY,
                '.' => {
                    cells[index] = CELL_EMPTY;
                    dest[index] = 1;
                }
                '$' => cells[index] = CELL_CRATE,
                'r' => cells[index] = pusher_value(Dir::R),
                'l' => cells[index] = pusher_value(Dir::L),
                _ => {}
            }
        }
    }
    Level {
        id: "synthetic-5x5".to_owned(),
        size,
        par: 5,
        default_face: DefaultFace::Wall,
        cells,
        dest,
        ..Level::default()
    }
}

#[test]
fn five_by_five_heap_keys_match_search_modes() {
    let level = synthetic_five_by_five_level();
    let solver = Solver::new(&level).unwrap();
    let bfs = solver.search(&SearchOptions::default()).unwrap();
    assert!(bfs.optimal);
    assert_eq!(bfs.solution.len(), 5);
    verify_solution(&level, &bfs.solution).unwrap();
    let optimal = solver
        .search(&SearchOptions {
            algorithm: Algorithm::AStar,
            strategy: Strategy::Optimal,
            ..SearchOptions::default()
        })
        .unwrap();
    assert!(optimal.optimal);
    assert_eq!(optimal.solution.len(), bfs.solution.len());
    let quick = solver
        .search(&SearchOptions {
            algorithm: Algorithm::AStar,
            strategy: Strategy::Quick,
            ..SearchOptions::default()
        })
        .unwrap();
    assert!(quick.solution.len() >= level.par as usize);
    verify_solution(&level, &quick.solution).unwrap();
}

#[test]
fn search_limits_are_respected() {
    let level = load("04_average", 3);
    let solver = Solver::new(&level).unwrap();

    let node_limit = SearchOptions {
        max_nodes: Some(1),
        ..SearchOptions::default()
    };
    assert_eq!(solver.search(&node_limit), Err(SearchError::LimitExceeded));

    let depth_limit = SearchOptions {
        max_depth: Some(level.par - 1),
        ..SearchOptions::default()
    };
    assert_eq!(solver.search(&depth_limit), Err(SearchError::LimitExceeded));

    let enough_depth = SearchOptions {
        max_depth: Some(level.par),
        ..SearchOptions::default()
    };
    let result = solver.search(&enough_depth).unwrap();
    assert_eq!(result.solution.len(), level.par as usize);

    let impossible_depth = SearchOptions {
        max_depth: Some(0),
        ..SearchOptions::default()
    };
    assert_eq!(
        solver.search(&impossible_depth),
        Err(SearchError::LimitExceeded)
    );

    let ida_depth = SearchOptions {
        algorithm: Algorithm::IdaStar,
        max_depth: Some(level.par - 1),
        ..SearchOptions::default()
    };
    assert_eq!(solver.search(&ida_depth), Err(SearchError::LimitExceeded));
}

#[test]
fn unsolvable_level_reports_no_solution() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ # .
# # # #
# # # #
# # # #
"""
"#};
    let level = parse_level(cwl).unwrap();
    let solver = Solver::new(&level).unwrap();
    let state = BoardState::from_level(&level);
    assert!(!static_dead_crates(&level, &state).is_empty());
    for algorithm in [Algorithm::Bfs, Algorithm::AStar, Algorithm::IdaStar] {
        let opts = SearchOptions {
            algorithm,
            ..SearchOptions::default()
        };
        let mut stats = SearchStats::new();
        assert_eq!(
            solver.search_with_observer(&opts, &mut stats),
            Err(SearchError::NoSolution)
        );
        assert_eq!(stats.expanded(), 0);
    }
}

#[test]
fn request_stop_interrupts_search() {
    struct StopAfter {
        handle: Arc<AtomicBool>,
        remaining: u64,
    }
    impl Observer for StopAfter {
        fn on_node_expanded(&mut self, _node: &Node<'_>) {
            if self.remaining == 0 {
                self.handle.store(true, Ordering::Relaxed);
            } else {
                self.remaining -= 1;
            }
        }
    }

    let level = load("04_average", 3);
    let solver = Solver::new(&level).unwrap();
    let handle = solver.stop_handle();
    let mut observer = StopAfter {
        handle,
        remaining: 3,
    };
    let result = solver.search_with_observer(&SearchOptions::default(), &mut observer);
    assert_eq!(result, Err(SearchError::Interrupted));
}

#[test]
fn observer_stats_match_result() {
    let level = load("01_practice", 1);
    let solver = Solver::new(&level).unwrap();
    let mut stats = SearchStats::new();
    let result = solver
        .search_with_observer(&SearchOptions::default(), &mut stats)
        .unwrap();
    assert_eq!(stats.expanded(), result.expanded);
    assert_eq!(stats.generated(), result.generated);
}

#[test]
fn solve_from_current_state() {
    let level = load("01_practice", 1);
    let solver = Solver::new(&level).unwrap();
    let first = solver.search(&SearchOptions::default()).unwrap();
    let mut state = BoardState::from_level(&level);
    assert!(
        state
            .apply_move(
                first.solution.moves[0].face,
                first.solution.moves[0].row,
                first.solution.moves[0].col
            )
            .ok
    );

    let state_solver = Solver::from_state(&level, &state).unwrap();
    let rest = state_solver.search(&SearchOptions::default()).unwrap();
    assert!(rest.optimal);
    assert_eq!(rest.solution.len() + 1, first.solution.len());
    state.apply_solution(&rest.solution).unwrap();
    assert!(state.is_solved());

    let other = load("02_beginner", 1);
    assert_eq!(
        Solver::from_state(&other, &state).err(),
        Some(SolverError::StateMismatch)
    );
}

#[test]
fn analysis_previews_and_pushable_crates() {
    let (_, mut state) = parse_state(indoc! {r#"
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
"#});
    assert_eq!(pushers(&state), vec![Move::new(Face::F, 0, 0)]);
    let previews = preview_moves(&state);
    assert_eq!(previews.len(), 1);
    assert!(previews[0].event.ok);
    assert_eq!(active_pushers(&state), vec![Move::new(Face::F, 0, 0)]);
    assert_eq!(pushable_crates(&state), vec![Move::new(Face::F, 0, 1)]);
    let before = state.cells().to_vec();
    let _ = preview_moves(&state);
    assert_eq!(state.cells(), before.as_slice());

    state.apply_move(Face::F, 0, 0);
    assert_eq!(active_pushers(&state), vec![Move::new(Face::F, 0, 0)]);
    assert!(pushable_crates(&state).is_empty());
}

#[test]
fn analysis_dead_cells_are_conservative() {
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
    let dead = static_dead_cells(&level);
    let topology = state.topology();
    let crate_cell = topology.cell_index(Face::F, 1, 1);
    let target_cell = topology.cell_index(Face::F, 1, 3);
    let open_cell = topology.cell_index(Face::F, 2, 3);
    assert!(dead[crate_cell]);
    assert!(!dead[target_cell]);
    assert!(!dead[open_cell]);
    assert_eq!(
        static_dead_crates(&level, &state),
        vec![Move::new(Face::F, 1, 1)]
    );
}

#[test]
fn analysis_hint_next_move() {
    let level = load("01_practice", 1);
    let solver = Solver::new(&level).unwrap();
    let result = solver.search(&SearchOptions::default()).unwrap();
    let mut state = BoardState::from_level(&level);
    assert_eq!(
        hint_next_move(&level, &state, &result.solution),
        result.solution.moves.first().copied()
    );
    for (index, mv) in result.solution.moves.iter().enumerate() {
        let event = state.apply_move(mv.face, mv.row, mv.col);
        assert!(event.ok);
        let expected = result.solution.moves.get(index + 1).copied();
        assert_eq!(hint_next_move(&level, &state, &result.solution), expected);
    }
    assert!(state.is_solved());
}

#[test]
#[ignore = "full 10,800-level optimal solve sweep"]
fn solve_all_builtin_levels_optimally() {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};

    let mut files: Vec<PathBuf> = fs::read_dir(pack_path("01_practice").parent().unwrap())
        .unwrap()
        .filter_map(|entry| entry.ok().map(|e| e.path()))
        .filter(|path| path.extension().and_then(|e| e.to_str()) == Some("cwl"))
        .collect();
    files.sort();
    let mut entries: Vec<Level> = Vec::new();
    for file in files {
        entries.extend(load_pack_file(&file).unwrap());
    }
    assert_eq!(entries.len(), 10_800);
    let entries = Arc::new(entries);
    let next = Arc::new(AtomicUsize::new(0));
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get());
    let handles: Vec<_> = (0..threads)
        .map(|_| {
            let entries = Arc::clone(&entries);
            let next = Arc::clone(&next);
            std::thread::spawn(move || {
                let mut count = 0usize;
                loop {
                    let index = next.fetch_add(1, Ordering::Relaxed);
                    if index >= entries.len() {
                        break;
                    }
                    let level = &entries[index];
                    let solver = Solver::new(level).unwrap();
                    let opts = SearchOptions {
                        max_nodes: Some(2_000_000),
                        ..SearchOptions::default()
                    };
                    let result = solver.search(&opts).unwrap_or_else(|err| {
                        panic!("{} failed: {err:?}", level.id);
                    });
                    assert!(result.optimal);
                    assert_eq!(
                        result.solution.len(),
                        level.par as usize,
                        "{} optimal {} != par {}",
                        level.id,
                        result.solution.len(),
                        level.par
                    );
                    verify_solution(level, &result.solution)
                        .unwrap_or_else(|err| panic!("{} replay failed: {err:?}", level.id));
                    count += 1;
                }
                count
            })
        })
        .collect();
    let mut total = 0usize;
    for handle in handles {
        total += handle.join().unwrap();
    }
    assert_eq!(total, 10_800);
}
