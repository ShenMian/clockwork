//! Per-crate waypoint reachability analysis.

use std::collections::VecDeque;

use thiserror::Error;

use crate::FxHashSet;
use crate::board::{
    BoardState, CELL_CRATE, FastApply, Level, MoveEvent, apply_move_fast, is_pusher_value,
};
use crate::notation::{Move, Solution};
use crate::solver::StateKey;
use crate::topology::Topology;

use super::state_matches_level;

/// A reachable destination for the selected crate.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CrateWaypoint {
    /// Destination cell of the selected crate.
    pub cell: Move,
    /// Shortest click sequence from the analyzed state to this waypoint.
    pub path: Solution,
    /// Cells traversed by the selected crate, starting at its initial cell and
    /// ending at [`CrateWaypoint::cell`]. A single push that slides the crate
    /// across several cells contributes every intermediate cell.
    pub trajectory: Vec<Move>,
}

/// Reachable positions of a selected crate, split by pusher configuration effect.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CrateWaypoints {
    /// Destinations reachable with every pusher base and orientation matching
    /// the starting state (pipes may remain extended and can be retracted
    /// without altering pushers).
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

fn push_trajectory(event: &MoveEvent, trajectory: &mut Vec<Move>) {
    let Some(pushed) = event.pushed.as_ref() else {
        return;
    };
    if pushed.old_value != CELL_CRATE {
        return;
    }
    for step in &pushed.path {
        let cell = Move::new(step.face, step.row, step.col);
        if trajectory.last() != Some(&cell) {
            trajectory.push(cell);
        }
    }
}

fn reconstruct_waypoint(
    nodes: &[WaypointNode],
    node_id: u32,
    topology: &Topology,
    cell: usize,
    initial_state: &BoardState,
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
    let (face, row, col) = topology.coord(cell);
    let target = Move::new(face, row, col);
    let path_moves: Vec<Move> = moves
        .iter()
        .map(|&move_cell| {
            let (face, row, col) = topology.coord(move_cell as usize);
            Move::new(face, row, col)
        })
        .collect();
    let mut simulated = initial_state.clone();
    let (start_face, start_row, start_col) = topology.coord(nodes[0].crate_cell);
    let mut trajectory = vec![Move::new(start_face, start_row, start_col)];
    for mv in &path_moves {
        let event = simulated.apply_move(mv.face, mv.row, mv.col);
        push_trajectory(&event, &mut trajectory);
    }
    if trajectory.last() != Some(&target) {
        trajectory.push(target);
    }
    CrateWaypoint {
        cell: target,
        path: Solution::from_moves(path_moves),
        trajectory,
    }
}

/// Explores all positions the selected crate can be pushed to while all other
/// crates stay fixed, classifying destinations by whether the pusher
/// configuration can be restored.
///
/// The search explores the full reachable state graph, allowing pusher-pusher
/// pushes and temporary pipe blocking. Moves that would push another crate are
/// ignored. Each destination records the shortest click sequence in its class
/// without forcing trailing or intermediate pipe retractions.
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
    if !state_matches_level(level, state) {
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
        let matches = pushers_match(&cells, &expected_pushers);
        if matches {
            if linked_restorable[crate_idx].is_none() {
                linked_restorable[crate_idx] = Some(id);
            }
        } else if linked_mutating[crate_idx].is_none() {
            linked_mutating[crate_idx] = Some(id);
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
            restorable.push(reconstruct_waypoint(&nodes, id, topology, cell, state));
        } else if let Some(id) = linked_mutating[cell] {
            mutating.push(reconstruct_waypoint(&nodes, id, topology, cell, state));
        }
    }
    Ok(CrateWaypoints {
        restorable,
        mutating,
    })
}
