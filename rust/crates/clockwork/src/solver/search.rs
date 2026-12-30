//! Search algorithm implementations.

use std::cmp::Ordering;
use std::collections::{BinaryHeap, VecDeque};
use std::sync::atomic::{AtomicBool, Ordering as AtomicOrdering};

use crate::analysis::DeadlockWorkspace;
use crate::board::{FastApply, apply_move_fast, is_pusher_value};
use crate::notation::{Move, Solution};
use crate::topology::Topology;

use super::context::{Context, UNSOLVABLE};
use super::node::{Node, StateKey};
use super::observer::Observer;
use super::{FxHashMap, FxHashSet, SearchError, SearchOptions, Strategy};

const NO_PARENT: u32 = u32::MAX;

pub(crate) struct Found {
    pub(crate) solution: Solution,
    pub(crate) optimal: bool,
    pub(crate) expanded: u64,
    pub(crate) generated: u64,
}

struct ArenaNode {
    key: StateKey,
    parent: u32,
    move_cell: u32,
    depth: u32,
    heuristic: u32,
}

fn reconstruct(nodes: &[ArenaNode], goal: u32, topology: &Topology) -> Solution {
    let mut cells = Vec::new();
    let mut id = goal;
    loop {
        let node = &nodes[id as usize];
        if node.parent == NO_PARENT {
            break;
        }
        cells.push(node.move_cell);
        id = node.parent;
    }
    cells.reverse();
    Solution::from_moves(
        cells
            .into_iter()
            .map(|cell| {
                let (face, row, col) = topology.coord(cell as usize);
                Move::new(face, row, col)
            })
            .collect(),
    )
}

fn interrupted(stop: &AtomicBool) -> bool {
    stop.load(AtomicOrdering::Relaxed)
}

fn apply_successor(cells: &mut [u8], topology: &Topology, origin: usize) -> Option<bool> {
    match apply_move_fast(cells, topology, origin) {
        FastApply::Invalid => None,
        FastApply::Applied => Some(false),
        FastApply::CratePushed { .. } => Some(true),
    }
}

fn check_budget(opts: &SearchOptions, expanded: u64) -> Result<(), SearchError> {
    if let Some(max) = opts.max_nodes
        && expanded >= max
    {
        return Err(SearchError::LimitExceeded);
    }
    Ok(())
}

pub(crate) fn bfs<O: Observer>(
    ctx: &Context,
    start_cells: &[u8],
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
) -> Result<Found, SearchError> {
    let topology = ctx.topology();
    let cell_count = ctx.cell_count();
    let start_h = ctx.missing_targets(start_cells);
    if start_h == 0 {
        return Ok(Found {
            solution: Solution::new(),
            optimal: true,
            expanded: 0,
            generated: 0,
        });
    }
    if opts.max_depth == Some(0) {
        return Err(SearchError::LimitExceeded);
    }

    let start_key = StateKey::from_cells(start_cells);
    let mut nodes = Vec::with_capacity(256);
    nodes.push(ArenaNode {
        key: start_key.clone(),
        parent: NO_PARENT,
        move_cell: 0,
        depth: 0,
        heuristic: start_h,
    });
    let mut visited = FxHashSet::default();
    visited.insert(start_key);
    let mut queue = VecDeque::new();
    queue.push_back(0u32);

    let mut cells = Vec::with_capacity(cell_count);
    let mut child_cells = vec![0u8; cell_count];
    let mut deadlock_workspace = DeadlockWorkspace::default();
    let mut expanded = 0u64;
    let mut generated = 0u64;
    let mut depth_pruned = false;

    while let Some(id) = queue.pop_front() {
        if interrupted(stop) {
            return Err(SearchError::Interrupted);
        }
        check_budget(opts, expanded)?;
        let depth;
        let h;
        {
            let node = &nodes[id as usize];
            depth = node.depth;
            h = node.heuristic;
            node.key.write_cells(&mut cells, cell_count);
        }
        expanded += 1;
        let parent_node = Node::new(&cells, depth, h);
        observer.on_node_expanded(&parent_node);
        if h == 0 {
            return Ok(Found {
                solution: reconstruct(&nodes, id, topology),
                optimal: true,
                expanded,
                generated,
            });
        }
        if let Some(limit) = opts.max_depth
            && depth >= limit
        {
            depth_pruned = true;
            continue;
        }
        for origin in 0..cell_count {
            if !is_pusher_value(cells[origin]) {
                continue;
            }
            child_cells.copy_from_slice(&cells);
            let Some(crate_moved) = apply_successor(&mut child_cells, topology, origin) else {
                continue;
            };
            let child_h = if crate_moved {
                if ctx.is_deadlocked(&child_cells, &mut deadlock_workspace) {
                    continue;
                }
                ctx.missing_targets(&child_cells)
            } else {
                h
            };
            generated += 1;
            let child_node = Node::new(&child_cells, depth + 1, child_h);
            observer.on_successor(&parent_node, &child_node);
            let key = StateKey::from_cells(&child_cells);
            if visited.insert(key.clone()) {
                let child_id = nodes.len() as u32;
                nodes.push(ArenaNode {
                    key,
                    parent: id,
                    move_cell: origin as u32,
                    depth: depth + 1,
                    heuristic: child_h,
                });
                if child_h == 0 {
                    return Ok(Found {
                        solution: reconstruct(&nodes, child_id, topology),
                        optimal: true,
                        expanded,
                        generated,
                    });
                }
                queue.push_back(child_id);
            }
        }
    }
    if depth_pruned {
        Err(SearchError::LimitExceeded)
    } else {
        Err(SearchError::NoSolution)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct QueueItem {
    priority: u32,
    h: u32,
    g: u32,
    id: u32,
}

impl Ord for QueueItem {
    fn cmp(&self, other: &Self) -> Ordering {
        other
            .priority
            .cmp(&self.priority)
            .then_with(|| other.h.cmp(&self.h))
            .then_with(|| self.g.cmp(&other.g))
            .then_with(|| other.id.cmp(&self.id))
    }
}

impl PartialOrd for QueueItem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

pub(crate) fn a_star<O: Observer>(
    ctx: &Context,
    start_cells: &[u8],
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
) -> Result<Found, SearchError> {
    let start_h = ctx.heuristic(start_cells);
    if start_h == UNSOLVABLE {
        return Err(SearchError::NoSolution);
    }
    if start_h == 0 {
        return Ok(Found {
            solution: Solution::new(),
            optimal: true,
            expanded: 0,
            generated: 0,
        });
    }
    if opts.max_depth == Some(0) {
        return Err(SearchError::LimitExceeded);
    }
    if opts.strategy == Strategy::Quick {
        greedy_search(ctx, start_cells, opts, stop, observer)
    } else {
        optimal_a_star(ctx, start_cells, start_h, opts, stop, observer)
    }
}

fn greedy_search<O: Observer>(
    ctx: &Context,
    start_cells: &[u8],
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
) -> Result<Found, SearchError> {
    let topology = ctx.topology();
    let cell_count = ctx.cell_count();
    let start_h = ctx.heuristic(start_cells);
    if start_h == UNSOLVABLE {
        return Err(SearchError::NoSolution);
    }
    let start_key = StateKey::from_cells(start_cells);
    let mut nodes = Vec::with_capacity(256);
    nodes.push(ArenaNode {
        key: start_key.clone(),
        parent: NO_PARENT,
        move_cell: 0,
        depth: 0,
        heuristic: start_h,
    });
    let mut visited = FxHashSet::default();
    visited.insert(start_key);
    let mut heap = BinaryHeap::new();
    heap.push(QueueItem {
        priority: start_h,
        h: start_h,
        g: 0,
        id: 0,
    });
    let mut cells = Vec::with_capacity(cell_count);
    let mut child_cells = vec![0u8; cell_count];
    let mut deadlock_workspace = DeadlockWorkspace::default();
    let mut expanded = 0u64;
    let mut generated = 0u64;
    let mut depth_pruned = false;

    while let Some(item) = heap.pop() {
        if interrupted(stop) {
            return Err(SearchError::Interrupted);
        }
        check_budget(opts, expanded)?;
        let id = item.id;
        let depth;
        let h;
        {
            let node = &nodes[id as usize];
            depth = node.depth;
            h = node.heuristic;
            node.key.write_cells(&mut cells, cell_count);
        }
        expanded += 1;
        let parent_node = Node::new(&cells, depth, h);
        observer.on_node_expanded(&parent_node);
        if h == 0 {
            return Ok(Found {
                solution: reconstruct(&nodes, id, topology),
                optimal: false,
                expanded,
                generated,
            });
        }
        if let Some(limit) = opts.max_depth
            && depth >= limit
        {
            depth_pruned = true;
            continue;
        }
        for origin in 0..cell_count {
            if !is_pusher_value(cells[origin]) {
                continue;
            }
            child_cells.copy_from_slice(&cells);
            let Some(crate_moved) = apply_successor(&mut child_cells, topology, origin) else {
                continue;
            };
            let child_h = if crate_moved {
                let heuristic = ctx.heuristic_with_workspace(&child_cells, &mut deadlock_workspace);
                if heuristic == UNSOLVABLE {
                    continue;
                }
                heuristic
            } else {
                h
            };
            generated += 1;
            let child_node = Node::new(&child_cells, depth + 1, child_h);
            observer.on_successor(&parent_node, &child_node);
            let key = StateKey::from_cells(&child_cells);
            if visited.insert(key.clone()) {
                let child_id = nodes.len() as u32;
                nodes.push(ArenaNode {
                    key,
                    parent: id,
                    move_cell: origin as u32,
                    depth: depth + 1,
                    heuristic: child_h,
                });
                if child_h == 0 {
                    return Ok(Found {
                        solution: reconstruct(&nodes, child_id, topology),
                        optimal: false,
                        expanded,
                        generated,
                    });
                }
                heap.push(QueueItem {
                    priority: child_h,
                    h: child_h,
                    g: depth + 1,
                    id: child_id,
                });
            }
        }
    }
    if depth_pruned {
        Err(SearchError::LimitExceeded)
    } else {
        Err(SearchError::NoSolution)
    }
}

fn optimal_a_star<O: Observer>(
    ctx: &Context,
    start_cells: &[u8],
    start_h: u32,
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
) -> Result<Found, SearchError> {
    let topology = ctx.topology();
    let cell_count = ctx.cell_count();
    let start_key = StateKey::from_cells(start_cells);
    let mut nodes = Vec::with_capacity(256);
    nodes.push(ArenaNode {
        key: start_key.clone(),
        parent: NO_PARENT,
        move_cell: 0,
        depth: 0,
        heuristic: start_h,
    });
    let mut id_by_key: FxHashMap<StateKey, u32> = FxHashMap::default();
    id_by_key.insert(start_key, 0);
    let mut closed = vec![false];
    let mut heap = BinaryHeap::new();
    heap.push(QueueItem {
        priority: start_h,
        h: start_h,
        g: 0,
        id: 0,
    });
    let mut cells = Vec::with_capacity(cell_count);
    let mut child_cells = vec![0u8; cell_count];
    let mut deadlock_workspace = DeadlockWorkspace::default();
    let mut expanded = 0u64;
    let mut generated = 0u64;
    let mut depth_pruned = false;

    while let Some(item) = heap.pop() {
        if interrupted(stop) {
            return Err(SearchError::Interrupted);
        }
        let id = item.id;
        if closed[id as usize] {
            continue;
        }
        let depth;
        let h;
        {
            let node = &nodes[id as usize];
            depth = node.depth;
            if item.g != depth {
                continue;
            }
            h = node.heuristic;
            node.key.write_cells(&mut cells, cell_count);
        }
        check_budget(opts, expanded)?;
        closed[id as usize] = true;
        expanded += 1;
        let parent_node = Node::new(&cells, depth, h);
        observer.on_node_expanded(&parent_node);
        if h == 0 {
            return Ok(Found {
                solution: reconstruct(&nodes, id, topology),
                optimal: true,
                expanded,
                generated,
            });
        }
        if let Some(limit) = opts.max_depth
            && depth >= limit
        {
            depth_pruned = true;
            continue;
        }
        for origin in 0..cell_count {
            if !is_pusher_value(cells[origin]) {
                continue;
            }
            child_cells.copy_from_slice(&cells);
            let Some(crate_moved) = apply_successor(&mut child_cells, topology, origin) else {
                continue;
            };
            let child_h = if crate_moved {
                let heuristic = ctx.heuristic_with_workspace(&child_cells, &mut deadlock_workspace);
                if heuristic == UNSOLVABLE {
                    continue;
                }
                heuristic
            } else {
                h
            };
            generated += 1;
            let child_g = depth + 1;
            let child_node = Node::new(&child_cells, child_g, child_h);
            observer.on_successor(&parent_node, &child_node);
            let key = StateKey::from_cells(&child_cells);
            if let Some(&existing_id) = id_by_key.get(&key) {
                if child_g < nodes[existing_id as usize].depth {
                    let existing = &mut nodes[existing_id as usize];
                    existing.depth = child_g;
                    existing.parent = id;
                    existing.move_cell = origin as u32;
                    existing.heuristic = child_h;
                    closed[existing_id as usize] = false;
                    heap.push(QueueItem {
                        priority: child_g.saturating_add(child_h),
                        h: child_h,
                        g: child_g,
                        id: existing_id,
                    });
                }
            } else {
                let child_id = nodes.len() as u32;
                id_by_key.insert(key.clone(), child_id);
                nodes.push(ArenaNode {
                    key,
                    parent: id,
                    move_cell: origin as u32,
                    depth: child_g,
                    heuristic: child_h,
                });
                closed.push(false);
                heap.push(QueueItem {
                    priority: child_g.saturating_add(child_h),
                    h: child_h,
                    g: child_g,
                    id: child_id,
                });
            }
        }
    }
    if depth_pruned {
        Err(SearchError::LimitExceeded)
    } else {
        Err(SearchError::NoSolution)
    }
}

enum DfsResult {
    Found,
    Exceeded(u32),
    Exhausted,
    Interrupted,
    LimitExceeded,
}

#[allow(clippy::too_many_arguments)]
fn ida_dfs<O: Observer>(
    ctx: &Context,
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
    cells: &[u8],
    g: u32,
    threshold: u32,
    best_g: &mut FxHashMap<StateKey, u32>,
    path: &mut Vec<u32>,
    scratch_pool: &mut Vec<Vec<u8>>,
    deadlock_workspace: &mut DeadlockWorkspace,
    expanded: &mut u64,
    generated: &mut u64,
) -> DfsResult {
    if interrupted(stop) {
        return DfsResult::Interrupted;
    }
    if let Some(max) = opts.max_nodes
        && *expanded >= max
    {
        return DfsResult::LimitExceeded;
    }
    let h = ctx.heuristic_with_workspace(cells, deadlock_workspace);
    if h == UNSOLVABLE {
        return DfsResult::Exhausted;
    }
    *expanded += 1;
    let node = Node::new(cells, g, h);
    observer.on_node_expanded(&node);
    let f = g.saturating_add(h);
    if f > threshold {
        return DfsResult::Exceeded(f);
    }
    if h == 0 {
        return DfsResult::Found;
    }
    if let Some(limit) = opts.max_depth
        && g >= limit
    {
        return DfsResult::Exceeded(u32::MAX);
    }
    let topology = ctx.topology();
    let cell_count = ctx.cell_count();
    let mut child_cells = scratch_pool.pop().unwrap_or_else(|| vec![0u8; cell_count]);
    let mut min_exceeded = u32::MAX;
    for origin in 0..cell_count {
        if !is_pusher_value(cells[origin]) {
            continue;
        }
        child_cells.copy_from_slice(cells);
        let Some(crate_moved) = apply_successor(&mut child_cells, topology, origin) else {
            continue;
        };
        let child_h = if crate_moved {
            let heuristic = ctx.heuristic_with_workspace(&child_cells, deadlock_workspace);
            if heuristic == UNSOLVABLE {
                continue;
            }
            heuristic
        } else {
            h
        };
        *generated += 1;
        let child_g = g + 1;
        let child_node = Node::new(&child_cells, child_g, child_h);
        observer.on_successor(&node, &child_node);
        let child_f = child_g.saturating_add(child_h);
        if child_f > threshold {
            min_exceeded = min_exceeded.min(child_f);
            continue;
        }
        let key = StateKey::from_cells(&child_cells);
        if let Some(&best) = best_g.get(&key)
            && child_g >= best
        {
            continue;
        }
        best_g.insert(key, child_g);
        path.push(origin as u32);
        let result = ida_dfs(
            ctx,
            opts,
            stop,
            observer,
            &child_cells,
            child_g,
            threshold,
            best_g,
            path,
            scratch_pool,
            deadlock_workspace,
            expanded,
            generated,
        );
        match result {
            DfsResult::Found => {
                scratch_pool.push(child_cells);
                return DfsResult::Found;
            }
            DfsResult::Interrupted => {
                scratch_pool.push(child_cells);
                return DfsResult::Interrupted;
            }
            DfsResult::LimitExceeded => {
                scratch_pool.push(child_cells);
                return DfsResult::LimitExceeded;
            }
            DfsResult::Exhausted => {}
            DfsResult::Exceeded(value) => {
                min_exceeded = min_exceeded.min(value);
            }
        }
        path.pop();
    }
    scratch_pool.push(child_cells);
    if min_exceeded == u32::MAX {
        DfsResult::Exhausted
    } else {
        DfsResult::Exceeded(min_exceeded)
    }
}

pub(crate) fn ida_star<O: Observer>(
    ctx: &Context,
    start_cells: &[u8],
    opts: &SearchOptions,
    stop: &AtomicBool,
    observer: &mut O,
) -> Result<Found, SearchError> {
    let topology = ctx.topology();
    let start_h = ctx.heuristic(start_cells);
    if start_h == UNSOLVABLE {
        return Err(SearchError::NoSolution);
    }
    if start_h == 0 {
        return Ok(Found {
            solution: Solution::new(),
            optimal: true,
            expanded: 0,
            generated: 0,
        });
    }
    let mut threshold = start_h;
    if let Some(limit) = opts.max_depth
        && threshold > limit
    {
        return Err(SearchError::LimitExceeded);
    }
    let mut expanded = 0u64;
    let mut generated = 0u64;
    let mut scratch_pool = Vec::new();
    let mut deadlock_workspace = DeadlockWorkspace::default();
    loop {
        let mut best_g = FxHashMap::default();
        best_g.insert(StateKey::from_cells(start_cells), 0);
        let mut path = Vec::new();
        match ida_dfs(
            ctx,
            opts,
            stop,
            observer,
            start_cells,
            0,
            threshold,
            &mut best_g,
            &mut path,
            &mut scratch_pool,
            &mut deadlock_workspace,
            &mut expanded,
            &mut generated,
        ) {
            DfsResult::Found => {
                let solution = Solution::from_moves(
                    path.iter()
                        .map(|&cell| {
                            let (face, row, col) = topology.coord(cell as usize);
                            Move::new(face, row, col)
                        })
                        .collect(),
                );
                return Ok(Found {
                    solution,
                    optimal: true,
                    expanded,
                    generated,
                });
            }
            DfsResult::Interrupted => return Err(SearchError::Interrupted),
            DfsResult::LimitExceeded => return Err(SearchError::LimitExceeded),
            DfsResult::Exhausted => return Err(SearchError::NoSolution),
            DfsResult::Exceeded(next) => {
                if next == u32::MAX {
                    return Err(SearchError::LimitExceeded);
                }
                if let Some(limit) = opts.max_depth
                    && next > limit
                {
                    return Err(SearchError::LimitExceeded);
                }
                threshold = next;
            }
        }
    }
}
