use clockwork::prelude::*;
use indoc::indoc;

fn parse_state(cwl: &str) -> BoardState {
    let level = parse_level(cwl).expect("parse level");
    BoardState::from_level(&level)
}

#[test]
fn topology_is_invertible() {
    for size in [4usize, 12] {
        for face in Face::ALL {
            for row in 0..size {
                for col in 0..size {
                    for dir in Dir::ALL {
                        let next = step(face, row, col, dir, size);
                        let back = step(next.face, next.row, next.col, next.dir.opp(), size);
                        assert_eq!(
                            back.face, face,
                            "face mismatch at {face:?}({row},{col},{dir:?})"
                        );
                        assert_eq!(
                            back.row, row,
                            "row mismatch at {face:?}({row},{col},{dir:?})"
                        );
                        assert_eq!(
                            back.col, col,
                            "col mismatch at {face:?}({row},{col},{dir:?})"
                        );
                        assert_eq!(
                            back.dir.opp(),
                            dir,
                            "dir mismatch at {face:?}({row},{col},{dir:?})"
                        );
                    }
                }
            }
        }
    }
}

#[test]
fn notation_round_trip() {
    assert_eq!(Move::new(Face::R, 3, 2).format(4), "R43");
    assert_eq!(Move::parse("R43", 4).unwrap(), Move::new(Face::R, 3, 2));
    assert_eq!(Move::new(Face::B, 9, 11).format(12), "B10,12");
    assert_eq!(
        Move::parse("B10,12", 12).unwrap(),
        Move::new(Face::B, 9, 11)
    );
    assert!(Move::parse("R00", 4).is_err());
    assert!(Move::parse("R50", 4).is_err());
    assert!(Move::parse("Z11", 4).is_err());

    let solution = Solution::parse("U12 F22 R11", 4).unwrap();
    assert_eq!(solution.to_notation(4), "U12 F22 R11");
}

#[test]
fn cwl_net_parser_and_initial_extensions() {
    let net_cwl = indoc! {r#"
format = "cwl/1"
id = "test-net-01"
size = 4
par = 2
extended = ["F11:2"]

net = """
            [U]
            _ _ _ _
            _ _ _ _
            _ _ _ _
            _ _ _ _
[L]         [F]         [R]         [B]
_ _ _ _  |  r _ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ $ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ _ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ _ _ _  |  _ _ _ _  |  _ _ _ _
            [D]
            _ . _ _
            _ _ _ _
            _ _ _ _
            _ _ _ _
"""
"#};
    let level = parse_level(net_cwl).unwrap();
    assert_eq!(level.id, "test-net-01");
    assert_eq!(level.par, 2);
    let state = BoardState::from_level(&level);
    assert!(state.is_expanded(Face::F, 0, 0));
    assert_eq!(state.get_cell(Face::F, 0, 1), pipe_value(Dir::R));
    assert_eq!(state.get_cell(Face::F, 0, 2), pipe_value(Dir::R));
    assert_eq!(
        state.find_owner_pusher(Face::F, 0, 2),
        Some(Move::new(Face::F, 0, 0))
    );
    assert!(state.is_dest(Face::D, 0, 1));
}

#[test]
fn double_crate_push_is_blocked() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ $ _
. . # #
# # # #
# # # #
"""
"#};
    let mut state = parse_state(cwl);
    let before = state.cells().to_vec();
    let event = state.apply_move(Face::F, 0, 0);
    assert!(!event.ok);
    assert_eq!(event.fail_reason, Some(FailReason::Occupied));
    assert_eq!(state.cells(), before.as_slice());
}

#[test]
fn facing_pushers_do_not_mark_each_other_expanded() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r _ _ l
# # # #
# # # #
# # # #
"""
"#};
    let mut state = parse_state(cwl);
    let left = state.apply_move(Face::F, 0, 0);
    assert!(left.ok);
    assert_eq!(left.length, 2);
    assert!(!state.is_expanded(Face::F, 0, 3));
    let right = state.apply_move(Face::F, 0, 3);
    assert!(!right.ok);
}

#[test]
fn single_push_and_contract_do_not_pull() {
    let cwl = indoc! {r#"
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
"#};
    let mut state = parse_state(cwl);
    let push = state.apply_move(Face::F, 0, 0);
    assert!(push.ok);
    assert_eq!(push.length, 2);
    assert_eq!(push.kind, Some(MoveKind::Expand));
    assert!(push.solved);
    let pushed = push.pushed.as_ref().unwrap();
    assert_eq!(pushed.from, Move::new(Face::F, 0, 1));
    assert_eq!(pushed.to, Move::new(Face::F, 0, 3));
    assert_eq!(state.get_cell(Face::F, 0, 3), CELL_CRATE);
    assert_eq!(pushed.path.len(), 3);
    assert!(state.is_solved());

    let contract = state.apply_move(Face::F, 0, 0);
    assert!(contract.ok);
    assert_eq!(contract.kind, Some(MoveKind::Contract));
    assert_eq!(contract.length, 2);
    assert!(state.is_solved());
    assert_eq!(state.get_cell(Face::F, 0, 3), CELL_CRATE);
}

#[test]
fn open_ring_max_extend_without_object() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "empty"
[faces]
F = """
r _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#};
    let mut state = parse_state(cwl);
    let event = state.apply_move(Face::F, 0, 0);
    assert!(event.ok);
    assert_eq!(event.length, 15);
    assert_eq!(state.get_cell(Face::F, 0, 0), pusher_value(Dir::R));
}

#[test]
fn open_ring_max_extend_with_crate() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "empty"
[faces]
F = """
r _ $ _
_ _ _ _
_ _ _ _
_ _ _ .
"""
"#};
    let mut state = parse_state(cwl);
    let event = state.apply_move(Face::F, 0, 0);
    assert!(event.ok);
    assert_eq!(event.length, 14);
    assert_eq!(state.get_cell(Face::L, 0, 3), CELL_CRATE);
}

#[test]
fn pushed_pusher_rotates_across_180_edge() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
U = """
u _ _ _
u _ _ _
_ _ _ _
_ _ _ _
"""
B = """
_ _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#};
    let mut state = parse_state(cwl);
    let event = state.apply_move(Face::U, 1, 0);
    assert!(event.ok);
    assert_eq!(state.get_cell(Face::B, 3, 3), pusher_value(Dir::D));
    assert_eq!(
        state.find_owner_pusher(Face::B, 2, 3),
        Some(Move::new(Face::U, 1, 0))
    );
}

#[test]
fn preview_does_not_mutate_and_matches_apply() {
    let cwl = indoc! {r#"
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
"#};
    let mut state = parse_state(cwl);
    let before = state.cells().to_vec();
    let preview = state.preview_move(Face::F, 0, 0);
    assert_eq!(state.cells(), before.as_slice());
    let applied = state.apply_move(Face::F, 0, 0);
    assert_eq!(preview.ok, applied.ok);
    assert_eq!(preview.kind, applied.kind);
    assert_eq!(preview.length, applied.length);
    assert_eq!(preview.solved, applied.solved);
    assert_eq!(preview.pipes, applied.pipes);
    assert_eq!(preview.pushed, applied.pushed);

    let preview_contract = state.preview_move(Face::F, 0, 0);
    assert_eq!(preview_contract.kind, Some(MoveKind::Contract));
    assert_eq!(preview_contract.length, 2);
    assert_eq!(preview_contract.pipes.len(), 2);
}

#[test]
fn click_resolves_pipe_owner() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r _ _ l
# # # #
# # # #
# # # #
"""
"#};
    let mut state = parse_state(cwl);
    let event = state.click(Face::F, 0, 0);
    assert!(event.ok);
    assert_eq!(event.head, Move::new(Face::F, 0, 0));
    let contract = state.click(Face::F, 0, 2);
    assert!(contract.ok);
    assert_eq!(contract.kind, Some(MoveKind::Contract));
    assert_eq!(contract.head, Move::new(Face::F, 0, 0));
    let no_pusher = state.click(Face::F, 1, 0);
    assert!(!no_pusher.ok);
    assert_eq!(no_pusher.fail_reason, Some(FailReason::NoPusher));
}

#[test]
fn star_computation_matches_original_thresholds() {
    assert_eq!(compute_stars(9, 10), 3);
    assert_eq!(compute_stars(8, 10), 2);
    assert_eq!(compute_stars(5, 10), 2);
    assert_eq!(compute_stars(4, 10), 1);
    assert_eq!(compute_stars(0, 10), 0);
    assert_eq!(compute_stars(4, 0), 0);
    assert_eq!(star_message_key(3), "UI_VICTORY_PERFECT");
}

#[test]
fn verify_solution_reports_success_and_errors() {
    let cwl = indoc! {r#"
format = "cwl/1"
size = 4
par = 1
default_face = "wall"
[faces]
F = """
r $ _ .
# # # #
# # # #
# # # #
"""
"#};
    let level = parse_level(cwl).unwrap();
    let ok = Solution::parse("F11", 4).unwrap();
    let report = verify_solution(&level, &ok).unwrap();
    assert_eq!(report.moves_applied, 1);

    let empty = Solution::new();
    assert_eq!(
        verify_solution(&level, &empty),
        Err(ReplayError::NotSolved { moves: 0 })
    );

    let invalid = Solution::parse("F11 F11 F11", 4).unwrap();
    // First move solves, second contracts, third expands again; all valid.
    assert_eq!(verify_solution(&level, &invalid).unwrap().moves_applied, 3);

    let bad = Solution::parse("F41", 4).unwrap();
    assert!(matches!(
        verify_solution(&level, &bad),
        Err(ReplayError::InvalidMove { index: 0, .. })
    ));
}
