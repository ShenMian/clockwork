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

/// Scratch buffers for dynamic crate deadlock analysis.
#[derive(Default)]
pub(crate) struct DeadlockScratch {
    pub(crate) frozen: Vec<bool>,
    pub(crate) viable: Vec<bool>,
    pub(crate) crates: Vec<usize>,
    pub(crate) queue: Vec<usize>,
    pub(crate) frozen_count: usize,
    pub(crate) has_pusher: bool,
}

impl DeadlockScratch {
    fn prepare(&mut self, cells: &[u8]) {
        let total = cells.len();
        if self.frozen.len() == total {
            self.frozen.fill(false);
            self.viable.fill(false);
        } else {
            self.frozen = vec![false; total];
            self.viable = vec![false; total];
        }
        self.crates.clear();
        self.queue.clear();
        self.frozen_count = 0;
        self.has_pusher = false;
    }
}

/// Finds crates that can never be pushed again in the current crate layout.
///
/// This computes the greatest fixed point of mutually blocking crates and
/// walls. A crate stays in the frozen set only when every push direction has a
/// wall or another frozen crate both immediately ahead and immediately behind.
/// The condition is optimistic about pusher placement, so crates outside the
/// set are never reported as frozen by mistake.
pub(crate) fn compute_frozen_crates(
    cells: &[u8],
    topology: &Topology,
    walls: &[bool],
    scratch: &mut DeadlockScratch,
) {
    scratch.prepare(cells);
    for (index, &value) in cells.iter().enumerate() {
        if value == CELL_CRATE {
            scratch.crates.push(index);
            scratch.frozen[index] = true;
        } else if is_pusher_value(value) {
            scratch.has_pusher = true;
        }
    }
    loop {
        let mut changed = false;
        for crate_index in 0..scratch.crates.len() {
            let cell = scratch.crates[crate_index];
            if !scratch.frozen[cell] {
                continue;
            }
            let mut has_open_axis = false;
            for dir in Dir::ALL {
                let (ahead, _) = topology.step_index(cell, dir);
                let (behind, _) = topology.step_index(cell, dir.opp());
                let ahead_blocked = walls[ahead] || scratch.frozen[ahead];
                let behind_blocked = walls[behind] || scratch.frozen[behind];
                if !ahead_blocked && !behind_blocked {
                    has_open_axis = true;
                    break;
                }
            }
            if has_open_axis {
                scratch.frozen[cell] = false;
                changed = true;
            }
        }
        if !changed {
            break;
        }
    }
    scratch.frozen_count = scratch
        .crates
        .iter()
        .filter(|&&cell| scratch.frozen[cell])
        .count();
}

/// Returns whether the crate layout is provably unsolvable.
///
/// Frozen crates are treated as permanent blockers. Only crates that can still
/// reach an uncovered destination count toward covering the remaining targets;
/// surplus crates are allowed to be stranded or frozen off-target.
pub(crate) fn configuration_deadlocked(
    cells: &[u8],
    topology: &Topology,
    walls: &[bool],
    targets: &[bool],
    dead_cells: &[bool],
    scratch: &mut DeadlockScratch,
) -> bool {
    compute_frozen_crates(cells, topology, walls, scratch);
    if !scratch.has_pusher {
        return cells
            .iter()
            .zip(targets)
            .any(|(&cell, &target)| target && cell != CELL_CRATE);
    }
    let target_count = targets.iter().filter(|&&target| target).count();
    if target_count == 0 {
        return false;
    }
    if scratch.frozen_count == 0 {
        let usable = scratch
            .crates
            .iter()
            .filter(|&&cell| !dead_cells[cell])
            .count();
        return usable < target_count;
    }

    scratch.viable.fill(false);
    scratch.queue.clear();
    let mut remaining_targets = 0usize;
    for (cell, &target) in targets.iter().enumerate() {
        if !target || scratch.frozen[cell] {
            continue;
        }
        remaining_targets += 1;
        if walls[cell] {
            continue;
        }
        scratch.viable[cell] = true;
        scratch.queue.push(cell);
    }
    if remaining_targets == 0 {
        return false;
    }
    let mut head = 0usize;
    while head < scratch.queue.len() {
        let current = scratch.queue[head];
        head += 1;
        for dir in Dir::ALL {
            let (previous, previous_dir) = topology.step_index(current, dir);
            if walls[previous] || scratch.frozen[previous] {
                continue;
            }
            let (behind, _) = topology.step_index(previous, previous_dir);
            if walls[behind] || scratch.frozen[behind] {
                continue;
            }
            if !scratch.viable[previous] {
                scratch.viable[previous] = true;
                scratch.queue.push(previous);
            }
        }
    }
    let usable = scratch
        .crates
        .iter()
        .filter(|&&cell| !scratch.frozen[cell] && scratch.viable[cell])
        .count();
    usable < remaining_targets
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
    if state.size() != level.size
        || state.cells().len() != level.cells.len()
        || state.dest() != level.dest.as_slice()
    {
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

/// Dynamic deadlock analysis result for a board state.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct DeadlockReport {
    /// Crates that can never be pushed again, including mutually blocking
    /// crate clusters.
    pub frozen_crates: Vec<Move>,
    /// Crates that cannot reach any still-uncovered destination cell, treating
    /// frozen crates as permanent obstacles. Frozen crates off all
    /// destinations are always listed.
    pub stranded_crates: Vec<Move>,
    /// Whether the state is provably unsolvable under the implemented
    /// deadlock detectors.
    pub deadlocked: bool,
}

/// Returns crates that can never be pushed again from the current state.
///
/// The detector uses the greatest fixed point of crates and walls that
/// mutually block every push direction, covering single corner crates,
/// wall-locked crate pairs, 2x2 blocks, and larger frozen clusters. It ignores
/// pusher placement optimistically, so it never reports a movable crate as
/// frozen.
#[must_use]
pub fn frozen_crates(level: &Level, state: &BoardState) -> Vec<Move> {
    if state.size() != level.size
        || state.cells().len() != level.cells.len()
        || state.dest() != level.dest.as_slice()
    {
        return Vec::new();
    }
    let topology = state.topology();
    let walls: Vec<bool> = level
        .cells
        .iter()
        .map(|&value| value == CELL_WALL)
        .collect();
    let mut scratch = DeadlockScratch::default();
    compute_frozen_crates(state.cells(), topology, &walls, &mut scratch);
    scratch
        .crates
        .iter()
        .copied()
        .filter(|&cell| scratch.frozen[cell])
        .map(|cell| {
            let (face, row, col) = topology.coord(cell);
            Move::new(face, row, col)
        })
        .collect()
}

/// Returns whether the state is provably unsolvable under deadlock analysis.
///
/// This is a convenience wrapper around [`deadlock_report`].
#[must_use]
pub fn is_deadlocked(level: &Level, state: &BoardState) -> bool {
    deadlock_report(level, state).deadlocked
}

/// Analyzes the state for structural crate deadlocks.
///
/// The report combines frozen crate clusters, target-aware slack, dynamic dead
/// cells with frozen crates as permanent blockers, missing pushers, and
/// destination-to-crate matching. Invalid states return the default report.
#[must_use]
pub fn deadlock_report(level: &Level, state: &BoardState) -> DeadlockReport {
    if state.size() != level.size
        || state.cells().len() != level.cells.len()
        || state.dest() != level.dest.as_slice()
    {
        return DeadlockReport::default();
    }
    let topology = state.topology();
    let walls: Vec<bool> = level
        .cells
        .iter()
        .map(|&value| value == CELL_WALL)
        .collect();
    let targets: Vec<bool> = level.dest.iter().map(|&dest| dest != 0).collect();
    let dead_cells = dead_cells_with_topology(level, topology);
    let mut scratch = DeadlockScratch::default();
    let mut deadlocked = configuration_deadlocked(
        state.cells(),
        topology,
        &walls,
        &targets,
        &dead_cells,
        &mut scratch,
    );

    scratch.viable.fill(false);
    scratch.queue.clear();
    let mut remaining_targets = Vec::new();
    for (cell, &target) in targets.iter().enumerate() {
        if !target || scratch.frozen[cell] {
            continue;
        }
        remaining_targets.push(cell);
        if walls[cell] {
            continue;
        }
        scratch.viable[cell] = true;
        scratch.queue.push(cell);
    }
    let mut head = 0usize;
    while head < scratch.queue.len() {
        let current = scratch.queue[head];
        head += 1;
        for dir in Dir::ALL {
            let (previous, previous_dir) = topology.step_index(current, dir);
            if walls[previous] || scratch.frozen[previous] {
                continue;
            }
            let (behind, _) = topology.step_index(previous, previous_dir);
            if walls[behind] || scratch.frozen[behind] {
                continue;
            }
            if !scratch.viable[previous] {
                scratch.viable[previous] = true;
                scratch.queue.push(previous);
            }
        }
    }

    let mut frozen = Vec::new();
    let mut stranded = Vec::new();
    for &cell in &scratch.crates {
        let is_frozen = scratch.frozen[cell];
        let is_stranded = if is_frozen {
            !targets[cell]
        } else {
            !remaining_targets.is_empty() && !scratch.viable[cell]
        };
        if is_stranded || is_frozen {
            let (face, row, col) = topology.coord(cell);
            let mv = Move::new(face, row, col);
            if is_stranded {
                stranded.push(mv);
            }
            if is_frozen {
                frozen.push(mv);
            }
        }
    }

    if !deadlocked && !remaining_targets.is_empty() {
        let free_crates: Vec<usize> = scratch
            .crates
            .iter()
            .copied()
            .filter(|&cell| !scratch.frozen[cell] && scratch.viable[cell])
            .collect();
        if !targets_matchable(
            topology,
            &walls,
            &scratch.frozen,
            &remaining_targets,
            &free_crates,
        ) {
            deadlocked = true;
        }
    }

    DeadlockReport {
        frozen_crates: frozen,
        stranded_crates: stranded,
        deadlocked,
    }
}

fn targets_matchable(
    topology: &Topology,
    walls: &[bool],
    frozen: &[bool],
    targets: &[usize],
    free_crates: &[usize],
) -> bool {
    if free_crates.len() < targets.len() {
        return false;
    }
    let total = walls.len();
    let mut reachable = vec![false; total];
    let mut queue = Vec::new();
    let mut adjacency = Vec::with_capacity(targets.len());
    for &target in targets {
        reachable.fill(false);
        queue.clear();
        if !walls[target] && !frozen[target] {
            reachable[target] = true;
            queue.push(target);
        }
        let mut head = 0usize;
        while head < queue.len() {
            let current = queue[head];
            head += 1;
            for dir in Dir::ALL {
                let (previous, previous_dir) = topology.step_index(current, dir);
                if walls[previous] || frozen[previous] {
                    continue;
                }
                let (behind, _) = topology.step_index(previous, previous_dir);
                if walls[behind] || frozen[behind] {
                    continue;
                }
                if !reachable[previous] {
                    reachable[previous] = true;
                    queue.push(previous);
                }
            }
        }
        let edges: Vec<usize> = free_crates
            .iter()
            .enumerate()
            .filter(|&(_, &cell)| reachable[cell])
            .map(|(index, _)| index)
            .collect();
        if edges.is_empty() {
            return false;
        }
        adjacency.push(edges);
    }
    let mut matched_target = vec![usize::MAX; free_crates.len()];
    let mut visited = vec![false; free_crates.len()];
    for row in 0..targets.len() {
        visited.fill(false);
        if !try_augment(row, &adjacency, &mut visited, &mut matched_target) {
            return false;
        }
    }
    true
}

fn try_augment(
    row: usize,
    adjacency: &[Vec<usize>],
    visited: &mut [bool],
    matched_target: &mut [usize],
) -> bool {
    for &crate_index in &adjacency[row] {
        if visited[crate_index] {
            continue;
        }
        visited[crate_index] = true;
        if matched_target[crate_index] == usize::MAX
            || try_augment(
                matched_target[crate_index],
                adjacency,
                visited,
                matched_target,
            )
        {
            matched_target[crate_index] = row;
            return true;
        }
    }
    false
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
