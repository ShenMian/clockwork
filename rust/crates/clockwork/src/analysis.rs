//! Assistive analysis helpers built on top of board rules.

use std::collections::VecDeque;

use thiserror::Error;

use crate::FxHashSet;
use crate::board::{
    BoardState, CELL_CRATE, CELL_WALL, FastApply, Level, MoveEvent, apply_move_fast,
    is_pusher_value, pusher_dir,
};
use crate::notation::{Move, Solution};
use crate::solver::StateKey;
use crate::topology::{Dir, Topology, transition_delta_cw};

#[derive(Clone, Copy)]
struct PusherRayMove {
    hit: u32,
    dir: u8,
    dest: u32,
    delta: u8,
}

#[derive(Clone, Copy)]
struct PusherReverseMove {
    source: u32,
    dest: u32,
    delta: u8,
}

/// Scratch buffers for dynamic crate deadlock analysis.
#[derive(Default)]
pub(crate) struct DeadlockScratch {
    pub(crate) frozen: Vec<bool>,
    pub(crate) viable: Vec<bool>,
    pub(crate) crates: Vec<usize>,
    pub(crate) queue: Vec<usize>,
    pub(crate) frozen_count: usize,
    pub(crate) has_pusher: bool,
    pusher_layout: Vec<(usize, u8)>,
    cached_pusher_layout: Vec<(usize, u8)>,
    pusher_graph_ready: bool,
    pusher_graph_unrestricted: bool,
    pusher_pushable: Vec<bool>,
    ray_tables_ready: bool,
    forward_pusher_moves: Vec<Vec<PusherRayMove>>,
    reverse_pusher_moves: Vec<Vec<PusherReverseMove>>,
    pub(crate) reverse_push_edges: Vec<Vec<usize>>,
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
        self.pusher_layout.clear();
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
            scratch.pusher_layout.push((index, value));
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

fn build_pusher_ray_tables(topology: &Topology, walls: &[bool], scratch: &mut DeadlockScratch) {
    if scratch.ray_tables_ready {
        return;
    }
    scratch.ray_tables_ready = true;
    let total = walls.len();
    let state_count = total * 4;
    let max_steps = topology.size() * 4;
    scratch.forward_pusher_moves.clear();
    scratch
        .forward_pusher_moves
        .resize_with(state_count, Vec::new);
    scratch.reverse_pusher_moves.clear();
    scratch.reverse_pusher_moves.resize_with(total, Vec::new);
    for cell in 0..total {
        if walls[cell] {
            continue;
        }
        for dir in Dir::ALL {
            let source_state = cell * 4 + dir.index();
            let mut cursor = cell;
            let mut current_dir = dir;
            for _ in 0..max_steps {
                let (hit, hit_dir) = topology.step_index(cursor, current_dir);
                if hit == cell || walls[hit] {
                    break;
                }
                let (ahead, _) = topology.step_index(hit, hit_dir);
                if ahead != cell && !walls[ahead] {
                    let mut dest_cursor = hit;
                    let mut dest_dir = hit_dir;
                    for _ in 0..max_steps {
                        let (dest, next_dir) = topology.step_index(dest_cursor, dest_dir);
                        if dest == cell || walls[dest] {
                            break;
                        }
                        let delta = transition_delta_cw(hit_dir, next_dir);
                        scratch.forward_pusher_moves[source_state].push(PusherRayMove {
                            hit: hit as u32,
                            dir: hit_dir.index() as u8,
                            dest: dest as u32,
                            delta,
                        });
                        scratch.reverse_pusher_moves[hit].push(PusherReverseMove {
                            source: source_state as u32,
                            dest: dest as u32,
                            delta,
                        });
                        dest_cursor = dest;
                        dest_dir = next_dir;
                    }
                }
                cursor = hit;
                current_dir = hit_dir;
            }
        }
    }
}

fn add_pusher_state(
    reach: &mut [Vec<bool>],
    holders: &mut [u64],
    words: usize,
    queue: &mut Vec<(usize, usize)>,
    pusher: usize,
    state: usize,
) {
    if !reach[pusher][state] {
        reach[pusher][state] = true;
        holders[state * words + pusher / 64] |= 1u64 << (pusher % 64);
        queue.push((pusher, state));
    }
}

fn compute_pusher_graph(topology: &Topology, walls: &[bool], scratch: &mut DeadlockScratch) {
    if scratch.pusher_graph_ready && scratch.pusher_layout == scratch.cached_pusher_layout {
        return;
    }
    let layout = scratch.pusher_layout.clone();
    scratch.cached_pusher_layout.clear();
    scratch.cached_pusher_layout.extend_from_slice(&layout);
    scratch.pusher_graph_ready = true;
    let total = walls.len();
    scratch.reverse_push_edges.clear();
    scratch.reverse_push_edges.resize_with(total, Vec::new);
    scratch.pusher_pushable.clear();
    scratch.pusher_pushable.resize(total, false);
    scratch.pusher_graph_unrestricted = !layout.is_empty();
    if layout.is_empty() {
        return;
    }
    build_pusher_ray_tables(topology, walls, scratch);
    let state_count = total * 4;
    let pusher_count = layout.len();
    let words = pusher_count.div_ceil(64);
    let mut reach = vec![vec![false; state_count]; pusher_count];
    let mut holders = vec![0u64; state_count * words];
    let mut queue = Vec::new();
    for (pusher, &(cell, value)) in layout.iter().enumerate() {
        let dir = pusher_dir(value);
        add_pusher_state(
            &mut reach,
            &mut holders,
            words,
            &mut queue,
            pusher,
            cell * 4 + dir.index(),
        );
    }
    let mut head = 0usize;
    while head < queue.len() {
        let (pusher, state) = queue[head];
        head += 1;
        for transition in &scratch.forward_pusher_moves[state] {
            let hit_cell = transition.hit as usize;
            let dest = transition.dest as usize;
            for target_dir in Dir::ALL {
                let target_state = hit_cell * 4 + target_dir.index();
                let base = target_state * words;
                for word in 0..words {
                    let mut mask = holders[base + word];
                    if word == pusher / 64 {
                        mask &= !(1u64 << (pusher % 64));
                    }
                    while mask != 0 {
                        let bit = mask.trailing_zeros() as usize;
                        let target = word * 64 + bit;
                        let new_dir = target_dir.rotate_cw(transition.delta);
                        add_pusher_state(
                            &mut reach,
                            &mut holders,
                            words,
                            &mut queue,
                            target,
                            dest * 4 + new_dir.index(),
                        );
                        mask &= mask - 1;
                    }
                }
            }
        }
        let cell = state / 4;
        let target_dir = Dir::ALL[state % 4];
        for transition in &scratch.reverse_pusher_moves[cell] {
            let source_state = transition.source as usize;
            let base = source_state * words;
            let mut has_other_source = false;
            for word in 0..words {
                let mut mask = holders[base + word];
                if word == pusher / 64 {
                    mask &= !(1u64 << (pusher % 64));
                }
                if mask != 0 {
                    has_other_source = true;
                    break;
                }
            }
            if has_other_source {
                let dest = transition.dest as usize;
                let new_dir = target_dir.rotate_cw(transition.delta);
                add_pusher_state(
                    &mut reach,
                    &mut holders,
                    words,
                    &mut queue,
                    pusher,
                    dest * 4 + new_dir.index(),
                );
            }
        }
    }
    let mut allowed = vec![[false; 4]; total];
    for states in &reach {
        for (state, &reachable) in states.iter().enumerate() {
            if !reachable {
                continue;
            }
            for transition in &scratch.forward_pusher_moves[state] {
                allowed[transition.hit as usize][transition.dir as usize] = true;
            }
        }
    }
    for cell in 0..total {
        if walls[cell] {
            continue;
        }
        for dir in Dir::ALL {
            let (next, _) = topology.step_index(cell, dir);
            let (behind, _) = topology.step_index(cell, dir.opp());
            let expected = !walls[next] && !walls[behind];
            if expected && !allowed[cell][dir.index()] {
                scratch.pusher_graph_unrestricted = false;
            }
            if allowed[cell][dir.index()] && !walls[next] {
                scratch.pusher_pushable[cell] = true;
                scratch.reverse_push_edges[next].push(cell);
            }
        }
    }
}

fn mark_pusher_immobile_frozen(scratch: &mut DeadlockScratch) {
    if !scratch.has_pusher {
        return;
    }
    for index in 0..scratch.crates.len() {
        let cell = scratch.crates[index];
        if !scratch.frozen[cell] && !scratch.pusher_pushable[cell] {
            scratch.frozen[cell] = true;
            scratch.frozen_count += 1;
        }
    }
}

/// Returns whether the crate layout is provably unsolvable.
///
/// Frozen crates are treated as permanent blockers. Pusher placement is
/// relaxed optimistically before deriving which push directions a crate could
/// ever receive, so crates unreachable because every pusher is immobile or
/// misaligned are also reported. Only crates that can still reach an uncovered
/// destination count toward covering the remaining targets; surplus crates are
/// allowed to be stranded or frozen off-target.
pub(crate) fn configuration_deadlocked(
    cells: &[u8],
    topology: &Topology,
    walls: &[bool],
    targets: &[bool],
    dead_cells: &[bool],
    with_pusher_reachability: bool,
    scratch: &mut DeadlockScratch,
) -> bool {
    compute_frozen_crates(cells, topology, walls, scratch);
    if with_pusher_reachability {
        compute_pusher_graph(topology, walls, scratch);
        mark_pusher_immobile_frozen(scratch);
    }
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
    if scratch.frozen_count == 0 && (!with_pusher_reachability || scratch.pusher_graph_unrestricted)
    {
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
        if with_pusher_reachability {
            for &previous in &scratch.reverse_push_edges[current] {
                if walls[previous] || scratch.frozen[previous] {
                    continue;
                }
                if !scratch.viable[previous] {
                    scratch.viable[previous] = true;
                    scratch.queue.push(previous);
                }
            }
        } else {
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
    /// crate clusters and crates unreachable by any reachable pusher state.
    pub frozen_crates: Vec<Move>,
    /// Crates that cannot reach any still-uncovered destination cell, treating
    /// frozen crates as permanent obstacles and respecting optimistic pusher
    /// reachability. Frozen crates off all destinations are always listed.
    pub stranded_crates: Vec<Move>,
    /// Whether the state is provably unsolvable under the implemented
    /// deadlock detectors.
    pub deadlocked: bool,
}

/// Returns crates that can never be pushed again from the current state.
///
/// The detector combines the greatest fixed point of crates and walls that
/// mutually block every push direction (single corner crates, wall-locked crate
/// pairs, 2x2 blocks, and larger frozen clusters) with optimistic pusher
/// reachability. Crates that no reachable pusher state can push are also
/// frozen. The analysis is pessimistic, so it never reports a movable crate as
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
    compute_pusher_graph(topology, &walls, &mut scratch);
    mark_pusher_immobile_frozen(&mut scratch);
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
/// The report combines frozen crate clusters, optimistic pusher reachability
/// and push-direction constraints, target-aware slack, dynamic dead cells with
/// frozen crates as permanent blockers, missing pushers, and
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
        true,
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
        if scratch.has_pusher {
            for &previous in &scratch.reverse_push_edges[current] {
                if walls[previous] || scratch.frozen[previous] {
                    continue;
                }
                if !scratch.viable[previous] {
                    scratch.viable[previous] = true;
                    scratch.queue.push(previous);
                }
            }
        } else {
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
            &scratch.reverse_push_edges,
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
    reverse_push_edges: &[Vec<usize>],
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
            for &previous in &reverse_push_edges[current] {
                if walls[previous] || frozen[previous] {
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
