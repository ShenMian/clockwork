use clockwork::prelude::*;
use indoc::indoc;

fn level() -> Level {
    parse_level(indoc! {r#"
format = "cwl/1"
size = 4
par = 2
default_face = "wall"
[faces]
F = """
r _ _ _
_ _ _ _
$ . # #
# # # #
"""
R = """
r _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#})
    .unwrap()
}

#[test]
fn session_records_undoes_and_redoes_moves() {
    let mut session = Session::new(level()).unwrap();
    let mv = Move::new(Face::F, 0, 0);
    assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    assert_eq!(session.moves_count(), 1);
    assert_eq!(session.moves_notation(), "F11");
    assert!(session.undo());
    assert_eq!(session.moves_count(), 0);
    assert!(session.can_redo());
    assert!(session.redo());
    assert_eq!(session.moves_notation(), "F11");
}

#[test]
fn session_allows_unlimited_undo() {
    let mut session = Session::new(level()).unwrap();
    let mv = Move::new(Face::F, 0, 0);
    for _ in 0..6 {
        assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    }
    assert_eq!(session.moves_count(), 6);
    for remaining in (0..6).rev() {
        assert!(session.undo());
        assert_eq!(session.moves_count(), remaining);
    }
    assert!(!session.can_undo());
    assert!(!session.undo());
    assert!(session.redo());
    assert_eq!(session.moves_count(), 1);
}

#[test]
fn session_new_branch_discards_redo_history() {
    let mut session = Session::new(level()).unwrap();
    let mv = Move::new(Face::F, 0, 0);
    assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    assert!(session.undo());
    let mv2 = Move::new(Face::R, 0, 0);
    assert!(session.apply_move(mv2.face, mv2.row, mv2.col).ok);
    assert!(!session.can_redo());
    assert_eq!(session.moves_count(), 1);
    assert_eq!(session.moves_notation(), "R11");
}

#[test]
fn session_unrecorded_move_leaves_history_untouched() {
    let mut session = Session::new(level()).unwrap();
    let mv = Move::new(Face::F, 0, 0);
    assert!(
        session
            .apply_move_with_record(mv.face, mv.row, mv.col, false)
            .ok
    );
    assert_eq!(session.moves_count(), 0);
    assert_eq!(session.moves_notation(), "");
    assert!(!session.can_undo());
}

#[test]
fn session_replays_notation() {
    let mut session = Session::new(level()).unwrap();
    assert!(session.replay_moves("F11 F11 bad"));
    assert_eq!(session.moves_count(), 2);
    assert_eq!(session.moves_notation(), "F11 F11");
    assert!(!session.replay_moves("F11 F13"));
    assert_eq!(session.moves_count(), 1);
}

#[test]
fn session_undo_all_preserves_redo_history() {
    let mut session = Session::new(level()).unwrap();
    let before = session.cells().to_vec();
    let mv = Move::new(Face::F, 0, 0);
    assert!(!session.undo_all());
    for _ in 0..4 {
        assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    }
    assert!(session.undo_all());
    assert_eq!(session.cells(), before.as_slice());
    assert_eq!(session.moves_count(), 0);
    assert!(!session.can_undo());
    assert!(session.can_redo());
    assert!(!session.undo_all());
    for expected in 1..=4 {
        assert!(session.redo());
        assert_eq!(session.moves_count(), expected);
    }
    assert!(!session.can_redo());
}

#[test]
fn session_redo_all_restores_latest_state() {
    let mut session = Session::new(level()).unwrap();
    let mv = Move::new(Face::F, 0, 0);
    assert!(!session.redo_all());
    for _ in 0..4 {
        assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    }
    let latest_cells = session.cells().to_vec();
    assert!(!session.redo_all());
    assert!(session.undo_all());
    assert_eq!(session.moves_count(), 0);
    assert!(session.redo_all());
    assert_eq!(session.cells(), latest_cells.as_slice());
    assert_eq!(session.moves_count(), 4);
    assert!(session.can_undo());
    assert!(!session.can_redo());
    assert!(!session.redo_all());
}

#[test]
fn session_reset_restores_initial_state() {
    let mut session = Session::new(level()).unwrap();
    let before = session.cells().to_vec();
    let mv = Move::new(Face::F, 0, 0);
    assert!(session.apply_move(mv.face, mv.row, mv.col).ok);
    assert_ne!(session.cells(), before.as_slice());
    session.reset();
    assert_eq!(session.cells(), before.as_slice());
    assert_eq!(session.moves_count(), 0);
}
