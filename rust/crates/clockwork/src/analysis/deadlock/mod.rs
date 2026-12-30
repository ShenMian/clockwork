//! Deadlock detection composed from orthogonal freeze, pusher-reachability,
//! reverse-reachability, and bipartite-matching checks, with frozen crates
//! iterated as permanent blockers for pusher travel.

mod freeze;
mod pusher;
mod reach;

use crate::board::{BoardState, CELL_CRATE, CELL_WALL, Level, is_pusher_value};
use crate::notation::Move;
use crate::topology::Topology;

use super::state_matches_level;
use freeze::compute_frozen_cluster;
use pusher::PusherReachCache;
use reach::{ReversePushGraph, can_match_targets, fill_reverse_reachable};

pub(crate) use reach::compute_static_dead_cells_for_level;

/// Static level geometry shared across deadlock detectors.
pub(crate) struct BoardGeometry<'a> {
    pub(crate) topology: &'a Topology,
    pub(crate) walls: &'a [bool],
    pub(crate) targets: &'a [bool],
    pub(crate) static_dead_cells: &'a [bool],
}

/// Options controlling which deadlock checks run on a board state.
#[derive(Clone, Copy, Debug)]
pub(crate) struct DeadlockOptions {
    /// Whether to tighten freeze and reachability analysis with optimistic
    /// pusher reachability.
    pub(crate) check_pushers: bool,
}

impl DeadlockOptions {
    pub(crate) const GEOMETRIC: Self = Self {
        check_pushers: false,
    };
    pub(crate) const FULL: Self = Self {
        check_pushers: true,
    };
}

#[derive(Default)]
struct PieceSnapshot {
    crates: Vec<usize>,
    pushers: Vec<(usize, u8)>,
}

impl PieceSnapshot {
    fn scan(&mut self, cells: &[u8]) {
        self.crates.clear();
        self.pushers.clear();
        for (index, &value) in cells.iter().enumerate() {
            if value == CELL_CRATE {
                self.crates.push(index);
            } else if is_pusher_value(value) {
                self.pushers.push((index, value));
            }
        }
    }

    fn has_pusher(&self) -> bool {
        !self.pushers.is_empty()
    }
}

/// Reusable scratch buffers and caches for repeated deadlock checks on a
/// single level.
#[derive(Default)]
pub(crate) struct DeadlockWorkspace {
    pieces: PieceSnapshot,
    frozen: Vec<bool>,
    frozen_count: usize,
    reachable: Vec<bool>,
    blocked_walls: Vec<bool>,
    queue: Vec<usize>,
    pusher_cache: PusherReachCache,
}

impl DeadlockWorkspace {
    /// Returns crate cell indices captured by the most recent analysis.
    pub(crate) fn crates(&self) -> &[usize] {
        &self.pieces.crates
    }

    /// Returns how many crates were marked immobile/frozen by the most recent
    /// analysis.
    pub(crate) fn frozen_count(&self) -> usize {
        self.frozen_count
    }

    /// Returns whether `cell` contains a crate marked immobile/frozen by the
    /// most recent analysis.
    pub(crate) fn is_frozen(&self, cell: usize) -> bool {
        self.frozen[cell]
    }

    /// Checks whether the given cell buffer is provably unsolvable.
    ///
    /// Populates `crates`, `frozen`, and `frozen_count` so callers such as the
    /// solver heuristic can reuse the results without rescanning the board.
    pub(crate) fn check_deadlock(
        &mut self,
        geometry: &BoardGeometry<'_>,
        cells: &[u8],
        options: DeadlockOptions,
    ) -> bool {
        self.prepare(geometry, cells, options);

        if !self.pieces.has_pusher() {
            return has_uncovered_target(cells, geometry.targets);
        }

        let target_count = geometry.targets.iter().filter(|&&target| target).count();
        if target_count == 0 {
            return false;
        }

        if self.frozen_count == 0
            && (!options.check_pushers || self.pusher_cache.allows_all_geometric_pushes())
        {
            let usable = self
                .pieces
                .crates
                .iter()
                .filter(|&&cell| !geometry.static_dead_cells[cell])
                .count();
            return usable < target_count;
        }

        let remaining_targets = self.collect_remaining_targets(geometry.targets);
        if remaining_targets.is_empty() {
            return false;
        }

        let graph = reverse_push_graph(
            self.pieces.has_pusher(),
            options.check_pushers,
            &self.pusher_cache,
            geometry.topology,
            geometry.walls,
        );
        let frozen = &self.frozen;
        fill_reverse_reachable(
            &remaining_targets,
            graph,
            |cell| geometry.walls[cell] || frozen[cell],
            &mut self.reachable,
            &mut self.queue,
        );
        let usable = self
            .pieces
            .crates
            .iter()
            .filter(|&&cell| !frozen[cell] && self.reachable[cell])
            .count();
        usable < remaining_targets.len()
    }

    /// Runs full deadlock analysis including stranded crate reporting and
    /// destination-to-crate bipartite matching.
    fn analyze_state(&mut self, geometry: &BoardGeometry<'_>, cells: &[u8]) -> DeadlockReport {
        self.prepare(geometry, cells, DeadlockOptions::FULL);

        let has_pusher = self.pieces.has_pusher();
        let remaining_targets = self.collect_remaining_targets(geometry.targets);
        let graph = reverse_push_graph(
            has_pusher,
            true,
            &self.pusher_cache,
            geometry.topology,
            geometry.walls,
        );
        let frozen = &self.frozen;

        fill_reverse_reachable(
            &remaining_targets,
            graph,
            |cell| geometry.walls[cell] || frozen[cell],
            &mut self.reachable,
            &mut self.queue,
        );

        let (immobile_crates, stranded_crates) =
            self.collect_reported_crates(geometry, !remaining_targets.is_empty());

        let deadlocked = if !has_pusher {
            has_uncovered_target(cells, geometry.targets)
        } else if remaining_targets.is_empty() {
            false
        } else {
            let free_crates: Vec<usize> = self
                .pieces
                .crates
                .iter()
                .copied()
                .filter(|&cell| !self.frozen[cell] && self.reachable[cell])
                .collect();
            let frozen = &self.frozen;
            free_crates.len() < remaining_targets.len()
                || !can_match_targets(
                    graph,
                    |cell| geometry.walls[cell] || frozen[cell],
                    &remaining_targets,
                    &free_crates,
                    &mut self.reachable,
                    &mut self.queue,
                )
        };

        DeadlockReport {
            immobile_crates,
            stranded_crates,
            deadlocked,
        }
    }

    fn prepare(&mut self, geometry: &BoardGeometry<'_>, cells: &[u8], options: DeadlockOptions) {
        let total = cells.len();
        if self.frozen.len() != total {
            self.frozen.resize(total, false);
            self.reachable.resize(total, false);
            self.blocked_walls.resize(total, false);
        }
        self.pieces.scan(cells);
        self.frozen_count = compute_frozen_cluster(
            geometry.topology,
            geometry.walls,
            &self.pieces.crates,
            &mut self.frozen,
        );
        if options.check_pushers && self.pieces.has_pusher() {
            self.freeze_unreachable_crates(geometry);
        }
    }

    /// Adds crates that no optimistically reachable pusher can push, treating
    /// already-frozen crates as permanent walls, until reaching a fixed point.
    fn freeze_unreachable_crates(&mut self, geometry: &BoardGeometry<'_>) {
        loop {
            for (blocked, &wall) in self.blocked_walls.iter_mut().zip(geometry.walls) {
                *blocked = wall;
            }
            for &cell in &self.pieces.crates {
                if self.frozen[cell] {
                    self.blocked_walls[cell] = true;
                }
            }
            self.pusher_cache
                .update(geometry.topology, &self.blocked_walls, &self.pieces.pushers);
            let mut changed = false;
            for &cell in &self.pieces.crates {
                if !self.frozen[cell] && !self.pusher_cache.is_pushable(cell) {
                    self.frozen[cell] = true;
                    self.frozen_count += 1;
                    changed = true;
                }
            }
            if !changed {
                break;
            }
        }
    }

    fn collect_remaining_targets(&self, targets: &[bool]) -> Vec<usize> {
        targets
            .iter()
            .enumerate()
            .filter(|&(cell, &is_target)| is_target && !self.frozen[cell])
            .map(|(cell, _)| cell)
            .collect()
    }

    fn collect_reported_crates(
        &self,
        geometry: &BoardGeometry<'_>,
        has_remaining_targets: bool,
    ) -> (Vec<Move>, Vec<Move>) {
        let mut immobile = Vec::new();
        let mut stranded = Vec::new();
        for &cell in &self.pieces.crates {
            let is_immobile = self.frozen[cell];
            let is_stranded = if is_immobile {
                !geometry.targets[cell]
            } else {
                has_remaining_targets && !self.reachable[cell]
            };
            if is_immobile || is_stranded {
                let (face, row, col) = geometry.topology.coord(cell);
                let mv = Move::new(face, row, col);
                if is_immobile {
                    immobile.push(mv);
                }
                if is_stranded {
                    stranded.push(mv);
                }
            }
        }
        (immobile, stranded)
    }
}

fn reverse_push_graph<'a>(
    has_pusher: bool,
    check_pushers: bool,
    pusher_cache: &'a PusherReachCache,
    topology: &'a Topology,
    walls: &'a [bool],
) -> ReversePushGraph<'a> {
    if has_pusher && check_pushers {
        ReversePushGraph::Precomputed(pusher_cache.reverse_push_edges())
    } else {
        ReversePushGraph::Geometric { topology, walls }
    }
}

fn has_uncovered_target(cells: &[u8], targets: &[bool]) -> bool {
    cells
        .iter()
        .zip(targets)
        .any(|(&cell, &is_target)| is_target && cell != CELL_CRATE)
}

fn wall_mask(level: &Level) -> Vec<bool> {
    level
        .cells
        .iter()
        .map(|&value| value == CELL_WALL)
        .collect()
}

fn target_mask(level: &Level) -> Vec<bool> {
    level.dest.iter().map(|&dest| dest != 0).collect()
}

/// Computes cells that are statically dead for any crate.
///
/// A cell is marked `true` when it is a non-wall, non-destination cell from
/// which no crate could ever reach any destination, ignoring crate, pusher, and
/// pipe occupancy. This is a conservative over-approximation: reachable cells
/// are never reported as dead.
#[must_use]
pub fn static_dead_cells(level: &Level) -> Vec<bool> {
    if level.size == 0 {
        return vec![false; level.cells.len()];
    }
    let topology = Topology::new(level.size);
    compute_static_dead_cells_for_level(level, &topology)
}

/// Returns crates occupying cells marked `true` in `mask`.
#[must_use]
pub fn crates_on_cells(state: &BoardState, mask: &[bool]) -> Vec<Move> {
    let topology = state.topology();
    state
        .cells()
        .iter()
        .enumerate()
        .filter(|&(index, &value)| value == CELL_CRATE && mask.get(index).copied().unwrap_or(false))
        .map(|(index, _)| {
            let (face, row, col) = topology.coord(index);
            Move::new(face, row, col)
        })
        .collect()
}

/// Returns crates currently occupying statically dead cells.
#[must_use]
pub fn static_dead_crates(level: &Level, state: &BoardState) -> Vec<Move> {
    if !state_matches_level(level, state) {
        return Vec::new();
    }
    let dead = static_dead_cells(level);
    crates_on_cells(state, &dead)
}

/// Dynamic deadlock analysis result for a board state.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct DeadlockReport {
    /// Crates that can never be pushed again, combining mutually blocking
    /// frozen clusters and crates unreachable by any reachable pusher state.
    pub immobile_crates: Vec<Move>,
    /// Crates that cannot reach any still-uncovered destination cell, treating
    /// immobile crates as permanent obstacles and respecting optimistic pusher
    /// reachability. Immobile crates off all destinations are always listed.
    pub stranded_crates: Vec<Move>,
    /// Whether the state is provably unsolvable under the implemented
    /// deadlock detectors.
    pub deadlocked: bool,
}

/// Returns crates that can never be pushed again from the current state.
///
/// Combines the greatest fixed point of mutually blocking crates and walls
/// with optimistic pusher reachability. The analysis is conservative, so it
/// never reports a movable crate as immobile.
#[must_use]
pub fn immobile_crates(level: &Level, state: &BoardState) -> Vec<Move> {
    if !state_matches_level(level, state) {
        return Vec::new();
    }
    let topology = state.topology();
    let walls = wall_mask(level);
    let targets = [];
    let static_dead = [];
    let geometry = BoardGeometry {
        topology,
        walls: &walls,
        targets: &targets,
        static_dead_cells: &static_dead,
    };
    let mut workspace = DeadlockWorkspace::default();
    workspace.prepare(&geometry, state.cells(), DeadlockOptions::FULL);
    workspace
        .crates()
        .iter()
        .copied()
        .filter(|&cell| workspace.is_frozen(cell))
        .map(|cell| {
            let (face, row, col) = topology.coord(cell);
            Move::new(face, row, col)
        })
        .collect()
}

/// Returns whether the state is provably unsolvable under deadlock analysis.
///
/// This is a convenience wrapper around [`analyze_deadlock`].
#[must_use]
pub fn is_deadlocked(level: &Level, state: &BoardState) -> bool {
    analyze_deadlock(level, state).deadlocked
}

/// Analyzes the state for structural and pusher-induced crate deadlocks.
///
/// Combines mutually frozen crate clusters, optimistic pusher reachability and
/// push-direction constraints, surplus-crate slack, dynamic reachability with
/// immobile crates as permanent blockers, missing pushers, and bipartite
/// destination-to-crate matching. Invalid states return the default report.
#[must_use]
pub fn analyze_deadlock(level: &Level, state: &BoardState) -> DeadlockReport {
    if !state_matches_level(level, state) {
        return DeadlockReport::default();
    }
    let topology = state.topology();
    let walls = wall_mask(level);
    let targets = target_mask(level);
    let dead_cells = compute_static_dead_cells_for_level(level, topology);
    let geometry = BoardGeometry {
        topology,
        walls: &walls,
        targets: &targets,
        static_dead_cells: &dead_cells,
    };
    let mut workspace = DeadlockWorkspace::default();
    workspace.analyze_state(&geometry, state.cells())
}
