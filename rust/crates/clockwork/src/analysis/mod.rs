//! Assistive analysis helpers built on top of board rules.

mod deadlock;
mod waypoints;

use crate::board::{BoardState, CELL_CRATE, Level, MoveEvent, is_pusher_value};
use crate::notation::{Move, Solution};

pub use deadlock::{
    DeadlockReport, analyze_deadlock, crates_on_cells, immobile_crates, is_deadlocked,
    static_dead_cells, static_dead_crates,
};
pub use waypoints::{
    CrateWaypoint, CrateWaypoints, WaypointError, WaypointOptions, crate_waypoints,
};

pub(crate) use deadlock::{
    BoardGeometry, DeadlockOptions, DeadlockWorkspace, compute_static_dead_cells_for_level,
};

pub(crate) fn state_matches_level(level: &Level, state: &BoardState) -> bool {
    state.size() == level.size
        && state.cells().len() == level.cells.len()
        && state.dest() == level.dest.as_slice()
}

/// A pusher move and its simulated event.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MovePreview {
    /// Pusher head coordinate.
    pub mv: Move,
    /// Simulated move result.
    pub event: MoveEvent,
}

/// Returns coordinates of all pusher heads on the board.
#[must_use]
pub fn pushers(state: &BoardState) -> Vec<Move> {
    let topology = state.topology();
    let mut result = Vec::new();
    for (index, &value) in state.cells().iter().enumerate() {
        if is_pusher_value(value) {
            let (face, row, col) = topology.coord(index);
            result.push(Move::new(face, row, col));
        }
    }
    result
}

/// Simulates clicking every pusher head on the board.
#[must_use]
pub fn preview_moves(state: &BoardState) -> Vec<MovePreview> {
    let topology = state.topology();
    let mut result = Vec::new();
    for (index, &value) in state.cells().iter().enumerate() {
        if is_pusher_value(value) {
            let (face, row, col) = topology.coord(index);
            let mv = Move::new(face, row, col);
            let event = state.preview_move_index(index);
            result.push(MovePreview { mv, event });
        }
    }
    result
}

/// Returns pusher heads whose next click produces a valid move.
#[must_use]
pub fn active_pushers(state: &BoardState) -> Vec<Move> {
    preview_moves(state)
        .into_iter()
        .filter(|preview| preview.event.ok)
        .map(|preview| preview.mv)
        .collect()
}

/// Returns crates that can be pushed by some single move in the current state.
#[must_use]
pub fn pushable_crates(state: &BoardState) -> Vec<Move> {
    let mut result = Vec::new();
    for preview in preview_moves(state) {
        if !preview.event.ok {
            continue;
        }
        if let Some(pushed) = preview.event.pushed
            && pushed.old_value == CELL_CRATE
            && !result.contains(&pushed.from)
        {
            result.push(pushed.from);
        }
    }
    result
}

/// Returns the next move toward `solution` from the current state, if the
/// state matches a prefix of the solution replay.
#[must_use]
pub fn hint_next_move(level: &Level, state: &BoardState, solution: &Solution) -> Option<Move> {
    if !state_matches_level(level, state) {
        return None;
    }
    let mut simulated = BoardState::from_level(level);
    if simulated.cells() == state.cells() {
        return solution.moves.first().copied();
    }
    for (index, mv) in solution.moves.iter().enumerate() {
        let event = simulated.apply_move(mv.face, mv.row, mv.col);
        if !event.ok {
            return None;
        }
        if simulated.cells() == state.cells() {
            return solution.moves.get(index + 1).copied();
        }
    }
    None
}
