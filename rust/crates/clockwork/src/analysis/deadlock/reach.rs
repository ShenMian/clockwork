//! Reverse push reachability and target-to-crate bipartite matching.

use crate::board::{CELL_WALL, Level};
use crate::topology::{Dir, Topology};

/// Source of reverse push transitions for crate reachability queries.
#[derive(Clone, Copy)]
pub(crate) enum ReversePushGraph<'a> {
    /// No push transitions are available (for example, when no pushers exist).
    Empty,
    /// Any push allowed by wall geometry alone, ignoring pusher placement.
    Geometric {
        topology: &'a Topology,
        walls: &'a [bool],
    },
    /// Reverse push edges derived from optimistic pusher reachability.
    Precomputed(&'a [Vec<usize>]),
}

/// Computes static dead cells for a level using a prebuilt [`Topology`].
///
/// A cell is marked `true` when it is neither a wall nor a destination and no
/// sequence of geometrically valid crate pushes can reach any destination from
/// it, ignoring crates, pushers, and pipes.
pub(crate) fn compute_static_dead_cells_for_level(level: &Level, topology: &Topology) -> Vec<bool> {
    let total = topology.cell_count();
    if level.cells.len() != total || level.dest.len() != total {
        return vec![false; total];
    }
    let walls: Vec<bool> = level
        .cells
        .iter()
        .map(|&value| value == CELL_WALL)
        .collect();
    let targets: Vec<bool> = level.dest.iter().map(|&dest| dest != 0).collect();
    compute_static_dead_cells(topology, &walls, &targets)
}

/// Computes static dead cells directly from wall and target masks.
pub(crate) fn compute_static_dead_cells(
    topology: &Topology,
    walls: &[bool],
    targets: &[bool],
) -> Vec<bool> {
    let total = topology.cell_count();
    let sources: Vec<usize> = (0..total).filter(|&cell| targets[cell]).collect();
    let mut reachable = vec![false; total];
    let mut queue = Vec::new();
    fill_reverse_reachable(
        &sources,
        ReversePushGraph::Geometric { topology, walls },
        |cell| walls[cell],
        &mut reachable,
        &mut queue,
    );

    let mut dead = vec![false; total];
    for cell in 0..total {
        if !walls[cell] && !targets[cell] {
            dead[cell] = !reachable[cell];
        }
    }
    dead
}

/// Flood-fills all cells that can reach any cell in `sources` via reverse
/// crate pushes without traversing blocked cells.
pub(crate) fn fill_reverse_reachable(
    sources: &[usize],
    graph: ReversePushGraph<'_>,
    is_blocked: impl Fn(usize) -> bool,
    reachable: &mut [bool],
    queue: &mut Vec<usize>,
) {
    reachable.fill(false);
    queue.clear();
    for &source in sources {
        if is_blocked(source) || reachable[source] {
            continue;
        }
        reachable[source] = true;
        queue.push(source);
    }

    let mut head = 0usize;
    while head < queue.len() {
        let current = queue[head];
        head += 1;
        match graph {
            ReversePushGraph::Empty => {}
            ReversePushGraph::Geometric { topology, walls } => {
                for dir in Dir::ALL {
                    let (previous, previous_dir) = topology.step_index(current, dir);
                    if walls[previous] || is_blocked(previous) {
                        continue;
                    }
                    let (behind, _) = topology.step_index(previous, previous_dir);
                    if walls[behind] || is_blocked(behind) {
                        continue;
                    }
                    if !reachable[previous] {
                        reachable[previous] = true;
                        queue.push(previous);
                    }
                }
            }
            ReversePushGraph::Precomputed(edges) => {
                for &previous in &edges[current] {
                    if is_blocked(previous) || reachable[previous] {
                        continue;
                    }
                    reachable[previous] = true;
                    queue.push(previous);
                }
            }
        }
    }
}

/// Returns whether every target in `targets` can be assigned a distinct crate
/// in `free_crates` that can still reach it along `graph`.
pub(crate) fn can_match_targets(
    graph: ReversePushGraph<'_>,
    is_blocked: impl Fn(usize) -> bool,
    targets: &[usize],
    free_crates: &[usize],
    reachable: &mut [bool],
    queue: &mut Vec<usize>,
) -> bool {
    if free_crates.len() < targets.len() {
        return false;
    }

    let mut adjacency = Vec::with_capacity(targets.len());
    for &target in targets {
        fill_reverse_reachable(&[target], graph, &is_blocked, reachable, queue);
        let candidates: Vec<usize> = free_crates
            .iter()
            .enumerate()
            .filter(|&(_, &cell)| reachable[cell])
            .map(|(index, _)| index)
            .collect();
        if candidates.is_empty() {
            return false;
        }
        adjacency.push(candidates);
    }

    let mut matched_target = vec![usize::MAX; free_crates.len()];
    let mut visited = vec![false; free_crates.len()];
    for target_idx in 0..targets.len() {
        visited.fill(false);
        if !augment_matching(target_idx, &adjacency, &mut visited, &mut matched_target) {
            return false;
        }
    }
    true
}

fn augment_matching(
    target_idx: usize,
    adjacency: &[Vec<usize>],
    visited: &mut [bool],
    matched_target: &mut [usize],
) -> bool {
    for &crate_idx in &adjacency[target_idx] {
        if visited[crate_idx] {
            continue;
        }
        visited[crate_idx] = true;
        if matched_target[crate_idx] == usize::MAX
            || augment_matching(
                matched_target[crate_idx],
                adjacency,
                visited,
                matched_target,
            )
        {
            matched_target[crate_idx] = target_idx;
            return true;
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matching_rejects_hall_violation_when_counts_match() {
        // Reverse edges:
        //   target 3 <- crate 0
        //   target 4 <- crate 0
        //   target 5 <- crate 1, crate 2
        // Every target has a crate and every crate reaches a target, yet
        // targets 3 and 4 compete for crate 0 so no full matching exists.
        let mut edges = vec![Vec::new(); 6];
        edges[3] = vec![0];
        edges[4] = vec![0];
        edges[5] = vec![1, 2];
        let mut reachable = vec![false; 6];
        let mut queue = Vec::new();
        assert!(!can_match_targets(
            ReversePushGraph::Precomputed(&edges),
            |_| false,
            &[3, 4, 5],
            &[0, 1, 2],
            &mut reachable,
            &mut queue,
        ));
    }

    #[test]
    fn matching_accepts_disjoint_assignment() {
        let mut edges = vec![Vec::new(); 6];
        edges[3] = vec![0, 1];
        edges[4] = vec![0];
        edges[5] = vec![2];
        let mut reachable = vec![false; 6];
        let mut queue = Vec::new();
        assert!(can_match_targets(
            ReversePushGraph::Precomputed(&edges),
            |_| false,
            &[3, 4, 5],
            &[0, 1, 2],
            &mut reachable,
            &mut queue,
        ));
    }
}
