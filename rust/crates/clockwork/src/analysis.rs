//! Assistive analysis helpers built on top of board rules.

use std::collections::VecDeque;

use thiserror::Error;

use crate::FxHashSet;
use crate::board::{
    BoardState, CELL_CRATE, CELL_WALL, FastApply, Level, MoveEvent, apply_move_fast, is_pipe_value,
    is_pusher_value,
};
use crate::notation::{Move, Solution};
use crate::solver::StateKey;
use crate::topology::{Dir, Topology};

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

/// Computes cells that are definitely dead for a crate.
///
/// A cell is marked `true` when it is a non-wall, non-destination cell from
/// which no crate could ever reach any destination, even when ignoring crate,
/// pusher, and pipe occupancy. This is a conservative over-approximation:
/// reachable cells are never reported as dead.
#[must_use]
pub fn dead_cells(level: &Level) -> Vec<bool> {
    if level.size == 0 {
        return vec![false; level.cells.len()];
    }
    let topology = Topology::new(level.size);
    dead_cells_with_topology(level, &topology)
}

pub(crate) fn dead_cells_with_topology(level: &Level, topology: &Topology) -> Vec<bool> {
    let total = topology.cell_count();
    if level.cells.len() != total || level.dest.len() != total {
        return vec![false; total];
    }
    let mut reverse: Vec<Vec<usize>> = vec![Vec::new(); total];

    for cell in 0..total {
        if level.cells[cell] == CELL_WALL {
            continue;
        }
        for dir in Dir::ALL {
            let (behind, _) = topology.step_index(cell, dir.opp());
            if level.cells[behind] == CELL_WALL {
                continue;
            }
            let (next, _) = topology.step_index(cell, dir);
            if level.cells[next] == CELL_WALL {
                continue;
            }
            if !reverse[next].contains(&cell) {
                reverse[next].push(cell);
            }
        }
    }

    let mut viable = vec![false; total];
    let mut queue = VecDeque::new();
    for cell in 0..total {
        if level.dest[cell] != 0 {
            viable[cell] = true;
            queue.push_back(cell);
        }
    }
    while let Some(cell) = queue.pop_front() {
        for &prev in &reverse[cell] {
            if !viable[prev] {
                viable[prev] = true;
                queue.push_back(prev);
            }
        }
    }

    let mut dead = vec![false; total];
    for cell in 0..total {
        if level.cells[cell] == CELL_WALL || level.dest[cell] != 0 {
            continue;
        }
        dead[cell] = !viable[cell];
    }
    dead
}

/// Returns crates currently occupying dead cells.
#[must_use]
pub fn dead_crates(level: &Level, state: &BoardState) -> Vec<Move> {
    if state.size() != level.size || state.cells().len() != level.cells.len() {
        return Vec::new();
    }
    let dead = dead_cells(level);
    let topology = state.topology();
    state
        .cells()
        .iter()
        .enumerate()
        .filter(|&(index, &value)| value == CELL_CRATE && dead.get(index).copied().unwrap_or(false))
        .map(|(index, _)| {
            let (face, row, col) = topology.coord(index);
            Move::new(face, row, col)
        })
        .collect()
}

/// A reachable destination for the selected crate.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CrateWaypoint {
    /// Destination cell of the selected crate.
    pub cell: Move,
    /// Shortest click sequence from the analyzed state to this waypoint.
    pub path: Solution,
}

/// Reachable positions of a selected crate, split by pusher configuration effect.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CrateWaypoints {
    /// Destinations reachable with every pusher base and orientation restored
    /// and all pipes retracted.
    pub restorable: Vec<CrateWaypoint>,
    /// Destinations reachable only with at least one pusher base or orientation
    /// permanently changed. Positions that are also restorable are listed in
    /// [`CrateWaypoints::restorable`] instead.
    pub mutating: Vec<CrateWaypoint>,
}

/// Limits for [`crate_waypoints`].
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct WaypointOptions {
    /// Maximum number of visited states, including the start state.
    pub max_states: Option<u64>,
    /// Maximum path length in moves.
    pub max_depth: Option<u32>,
}

/// Errors from [`crate_waypoints`].
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum WaypointError {
    /// The state does not match the level.
    #[error("state does not match level")]
    InvalidState,
    /// The requested cell does not contain a crate.
    #[error("no crate at {cell:?}")]
    NoCrate {
        /// Requested cell.
        cell: Move,
    },
    /// A configured state or depth limit was exceeded.
    #[error("waypoint search limit exceeded")]
    LimitExceeded,
}

const NO_PARENT: u32 = u32::MAX;

struct WaypointNode {
    key: StateKey,
    parent: u32,
    move_cell: u32,
    depth: u32,
    crate_cell: usize,
}

fn is_clean_cells(cells: &[u8]) -> bool {
    !cells.iter().any(|&value| is_pipe_value(value))
}

fn pushers_match(cells: &[u8], expected: &[(usize, u8)]) -> bool {
    let mut expected_index = 0usize;
    for (index, &value) in cells.iter().enumerate() {
        if !is_pusher_value(value) {
            continue;
        }
        if expected_index >= expected.len()
            || expected[expected_index].0 != index
            || expected[expected_index].1 != value
        {
            return false;
        }
        expected_index += 1;
    }
    expected_index == expected.len()
}

fn reconstruct_waypoint(
    nodes: &[WaypointNode],
    node_id: u32,
    topology: &Topology,
    cell: usize,
) -> CrateWaypoint {
    let mut moves = Vec::new();
    let mut id = node_id;
    loop {
        let node = &nodes[id as usize];
        if node.parent == NO_PARENT {
            break;
        }
        moves.push(node.move_cell);
        id = node.parent;
    }
    moves.reverse();
    let path = Solution::from_moves(
        moves
            .into_iter()
            .map(|move_cell| {
                let (face, row, col) = topology.coord(move_cell as usize);
                Move::new(face, row, col)
            })
            .collect(),
    );
    let (face, row, col) = topology.coord(cell);
    CrateWaypoint {
        cell: Move::new(face, row, col),
        path,
    }
}

/// Explores all positions the selected crate can be pushed to while all other
/// crates stay fixed, classifying destinations by whether the pusher
/// configuration can be restored.
///
/// The search explores the full reachable state graph, allowing pusher-pusher
/// pushes and temporary pipe blocking. Moves that would push another crate are
/// ignored. Destinations are recorded at clean states (no pipes present).
///
/// # Errors
///
/// Returns [`WaypointError`] if the state does not match the level, the cell
/// has no crate, or a configured limit is exceeded.
pub fn crate_waypoints(
    level: &Level,
    state: &BoardState,
    crate_cell: Move,
    opts: &WaypointOptions,
) -> Result<CrateWaypoints, WaypointError> {
    if state.size() != level.size
        || state.cells().len() != level.cells.len()
        || state.dest() != level.dest.as_slice()
    {
        return Err(WaypointError::InvalidState);
    }
    let topology = state.topology();
    if crate_cell.row >= state.size() || crate_cell.col >= state.size() {
        return Err(WaypointError::NoCrate { cell: crate_cell });
    }
    let start_crate = topology.cell_index(crate_cell.face, crate_cell.row, crate_cell.col);
    if state.cells()[start_crate] != CELL_CRATE {
        return Err(WaypointError::NoCrate { cell: crate_cell });
    }
    if let Some(max_states) = opts.max_states
        && max_states == 0
    {
        return Err(WaypointError::LimitExceeded);
    }
    let expected_pushers: Vec<(usize, u8)> = state
        .cells()
        .iter()
        .enumerate()
        .filter(|&(_, &value)| is_pusher_value(value))
        .map(|(index, &value)| (index, value))
        .collect();

    let cell_count = topology.cell_count();
    let start_key = StateKey::from_cells(state.cells());
    let mut nodes = Vec::with_capacity(256);
    nodes.push(WaypointNode {
        key: start_key.clone(),
        parent: NO_PARENT,
        move_cell: 0,
        depth: 0,
        crate_cell: start_crate,
    });
    let mut visited = FxHashSet::default();
    visited.insert(start_key);
    let mut queue = VecDeque::new();
    queue.push_back(0u32);
    let mut linked_restorable: Vec<Option<u32>> = vec![None; cell_count];
    let mut linked_mutating: Vec<Option<u32>> = vec![None; cell_count];
    let mut cells = Vec::with_capacity(cell_count);
    let mut child_cells = vec![0u8; cell_count];
    let mut depth_pruned = false;

    while let Some(id) = queue.pop_front() {
        let depth;
        let crate_idx;
        {
            let node = &nodes[id as usize];
            depth = node.depth;
            crate_idx = node.crate_cell;
            node.key.write_cells(&mut cells, cell_count);
        }
        if is_clean_cells(&cells) {
            let matches = pushers_match(&cells, &expected_pushers);
            if matches {
                if linked_restorable[crate_idx].is_none() {
                    linked_restorable[crate_idx] = Some(id);
                }
            } else if linked_mutating[crate_idx].is_none() {
                linked_mutating[crate_idx] = Some(id);
            }
        }
        for origin in 0..cell_count {
            if !is_pusher_value(cells[origin]) {
                continue;
            }
            child_cells.copy_from_slice(&cells);
            let (allowed, next_crate) = match apply_move_fast(&mut child_cells, topology, origin) {
                FastApply::Invalid => continue,
                FastApply::Applied => (true, crate_idx),
                FastApply::CratePushed { from, to } => {
                    if from == crate_idx {
                        (true, to)
                    } else {
                        (false, crate_idx)
                    }
                }
            };
            if !allowed {
                continue;
            }
            if let Some(max_depth) = opts.max_depth
                && depth >= max_depth
            {
                depth_pruned = true;
                continue;
            }
            let key = StateKey::from_cells(&child_cells);
            if !visited.insert(key.clone()) {
                continue;
            }
            let child_id = nodes.len() as u32;
            nodes.push(WaypointNode {
                key,
                parent: id,
                move_cell: origin as u32,
                depth: depth + 1,
                crate_cell: next_crate,
            });
            if let Some(max_states) = opts.max_states
                && nodes.len() as u64 > max_states
            {
                return Err(WaypointError::LimitExceeded);
            }
            queue.push_back(child_id);
        }
    }
    if depth_pruned {
        return Err(WaypointError::LimitExceeded);
    }

    let mut restorable = Vec::new();
    let mut mutating = Vec::new();
    for cell in 0..cell_count {
        if let Some(id) = linked_restorable[cell] {
            restorable.push(reconstruct_waypoint(&nodes, id, topology, cell));
        } else if let Some(id) = linked_mutating[cell] {
            mutating.push(reconstruct_waypoint(&nodes, id, topology, cell));
        }
    }
    Ok(CrateWaypoints {
        restorable,
        mutating,
    })
}

/// Returns the next move toward `solution` from the current state, if the
/// state matches a prefix of the solution replay.
#[must_use]
pub fn hint_next_move(level: &Level, state: &BoardState, solution: &Solution) -> Option<Move> {
    if state.size() != level.size
        || state.cells().len() != level.cells.len()
        || state.dest() != level.dest.as_slice()
    {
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
