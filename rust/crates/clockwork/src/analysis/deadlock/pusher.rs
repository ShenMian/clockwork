//! Optimistic pusher reachability closure and derived push constraints.

use crate::board::pusher_dir;
use crate::topology::{Dir, Topology, transition_delta_cw};

/// A push ray originating from a pusher state `(cell, dir)`.
#[derive(Clone, Copy)]
struct ForwardPushRay {
    hit: u32,
    dir: u8,
    dest: u32,
    delta: u8,
}

/// Incoming push ray that can strike a pusher occupying a target cell.
#[derive(Clone, Copy)]
struct ReversePushRay {
    source: u32,
    dest: u32,
    delta: u8,
}

/// Precomputed pusher-to-pusher sliding rays for a fixed `(topology, walls)`.
#[derive(Default)]
struct PusherRayTables {
    cell_count: usize,
    walls: Vec<bool>,
    forward: Vec<Vec<ForwardPushRay>>,
    reverse: Vec<Vec<ReversePushRay>>,
}

impl PusherRayTables {
    fn ensure_built(&mut self, topology: &Topology, walls: &[bool]) {
        let total = walls.len();
        if self.cell_count == total && self.walls == walls && !self.forward.is_empty() {
            return;
        }
        self.cell_count = total;
        self.walls.clear();
        self.walls.extend_from_slice(walls);
        let state_count = total * 4;
        let max_steps = topology.size() * 4;
        self.forward.clear();
        self.forward.resize_with(state_count, Vec::new);
        self.reverse.clear();
        self.reverse.resize_with(total, Vec::new);

        for origin in 0..total {
            if walls[origin] {
                continue;
            }
            for dir in Dir::ALL {
                self.record_rays_from(topology, walls, origin, dir, max_steps);
            }
        }
    }

    fn record_rays_from(
        &mut self,
        topology: &Topology,
        walls: &[bool],
        origin: usize,
        dir: Dir,
        max_steps: usize,
    ) {
        let source_state = state_index(origin, dir);
        let mut cursor = origin;
        let mut current_dir = dir;
        for _ in 0..max_steps {
            let (hit, hit_dir) = topology.step_index(cursor, current_dir);
            if hit == origin || walls[hit] {
                break;
            }
            let (ahead, _) = topology.step_index(hit, hit_dir);
            if ahead != origin && !walls[ahead] {
                let mut dest_cursor = hit;
                let mut dest_dir = hit_dir;
                for _ in 0..max_steps {
                    let (dest, next_dir) = topology.step_index(dest_cursor, dest_dir);
                    if dest == origin || walls[dest] {
                        break;
                    }
                    let delta = transition_delta_cw(hit_dir, next_dir);
                    self.forward[source_state].push(ForwardPushRay {
                        hit: hit as u32,
                        dir: hit_dir.index() as u8,
                        dest: dest as u32,
                        delta,
                    });
                    self.reverse[hit].push(ReversePushRay {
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

/// Bitset-backed frontier used during optimistic pusher reachability closure.
struct ReachClosure {
    reach: Vec<Vec<bool>>,
    holders: Vec<u64>,
    words: usize,
    queue: Vec<(usize, usize)>,
}

impl ReachClosure {
    fn new(pusher_count: usize, state_count: usize) -> Self {
        let words = pusher_count.div_ceil(64);
        Self {
            reach: vec![vec![false; state_count]; pusher_count],
            holders: vec![0u64; state_count * words],
            words,
            queue: Vec::new(),
        }
    }

    fn enqueue(&mut self, pusher: usize, state: usize) {
        if !self.reach[pusher][state] {
            self.reach[pusher][state] = true;
            self.holders[state * self.words + pusher / 64] |= 1u64 << (pusher % 64);
            self.queue.push((pusher, state));
        }
    }

    fn holder_mask_excluding(&self, state: usize, word: usize, excluded_pusher: usize) -> u64 {
        let mut mask = self.holders[state * self.words + word];
        if word == excluded_pusher / 64 {
            mask &= !(1u64 << (excluded_pusher % 64));
        }
        mask
    }

    fn has_other_holder(&self, state: usize, excluded_pusher: usize) -> bool {
        (0..self.words).any(|word| self.holder_mask_excluding(state, word, excluded_pusher) != 0)
    }

    fn expand(&mut self, tables: &PusherRayTables, layout: &[(usize, u8)]) {
        for (pusher, &(cell, value)) in layout.iter().enumerate() {
            let dir = pusher_dir(value);
            self.enqueue(pusher, state_index(cell, dir));
        }

        let mut head = 0usize;
        while head < self.queue.len() {
            let (pusher, state) = self.queue[head];
            head += 1;
            self.expand_as_actor(tables, pusher, state);
            self.expand_as_target(tables, pusher, state);
        }
    }

    fn expand_as_actor(&mut self, tables: &PusherRayTables, pusher: usize, state: usize) {
        for ray in &tables.forward[state] {
            let hit_cell = ray.hit as usize;
            let dest = ray.dest as usize;
            for target_dir in Dir::ALL {
                let target_state = state_index(hit_cell, target_dir);
                let new_dir = target_dir.rotate_cw(ray.delta);
                let dest_state = state_index(dest, new_dir);
                for word in 0..self.words {
                    let mut mask = self.holder_mask_excluding(target_state, word, pusher);
                    while mask != 0 {
                        let bit = mask.trailing_zeros() as usize;
                        let target = word * 64 + bit;
                        self.enqueue(target, dest_state);
                        mask &= mask - 1;
                    }
                }
            }
        }
    }

    fn expand_as_target(&mut self, tables: &PusherRayTables, pusher: usize, state: usize) {
        let cell = state / 4;
        let target_dir = Dir::ALL[state % 4];
        for ray in &tables.reverse[cell] {
            if self.has_other_holder(ray.source as usize, pusher) {
                let new_dir = target_dir.rotate_cw(ray.delta);
                self.enqueue(pusher, state_index(ray.dest as usize, new_dir));
            }
        }
    }

    fn allowed_push_directions(
        &self,
        tables: &PusherRayTables,
        cell_count: usize,
    ) -> Vec<[bool; 4]> {
        let mut allowed = vec![[false; 4]; cell_count];
        for states in &self.reach {
            for (state, &reachable) in states.iter().enumerate() {
                if !reachable {
                    continue;
                }
                for ray in &tables.forward[state] {
                    allowed[ray.hit as usize][ray.dir as usize] = true;
                }
            }
        }
        allowed
    }
}

/// Cached optimistic pusher reachability analysis for a fixed level geometry.
#[derive(Default)]
pub(crate) struct PusherReachCache {
    ray_tables: PusherRayTables,
    cached_layout: Vec<(usize, u8)>,
    cached_walls: Vec<bool>,
    ready: bool,
    all_geometric_pushes_allowed: bool,
    pushable_cells: Vec<bool>,
    reverse_push_edges: Vec<Vec<usize>>,
}

impl PusherReachCache {
    /// Recomputes reachability if `walls` or `layout` differ from the cached
    /// geometry and pusher layout.
    pub(crate) fn update(&mut self, topology: &Topology, walls: &[bool], layout: &[(usize, u8)]) {
        let total = walls.len();
        if self.ready
            && self.ray_tables.cell_count == total
            && self.cached_layout == layout
            && self.cached_walls == walls
        {
            return;
        }
        self.cached_layout.clear();
        self.cached_layout.extend_from_slice(layout);
        self.cached_walls.clear();
        self.cached_walls.extend_from_slice(walls);
        self.ready = true;
        self.reverse_push_edges.clear();
        self.reverse_push_edges.resize_with(total, Vec::new);
        self.pushable_cells.clear();
        self.pushable_cells.resize(total, false);
        self.all_geometric_pushes_allowed = !layout.is_empty();
        if layout.is_empty() {
            return;
        }

        self.ray_tables.ensure_built(topology, walls);
        let mut closure = ReachClosure::new(layout.len(), total * 4);
        closure.expand(&self.ray_tables, layout);
        let allowed = closure.allowed_push_directions(&self.ray_tables, total);
        self.derive_push_constraints(topology, walls, &allowed);
    }

    pub(crate) fn allows_all_geometric_pushes(&self) -> bool {
        self.all_geometric_pushes_allowed
    }

    pub(crate) fn is_pushable(&self, cell: usize) -> bool {
        self.pushable_cells[cell]
    }

    pub(crate) fn reverse_push_edges(&self) -> &[Vec<usize>] {
        &self.reverse_push_edges
    }

    fn derive_push_constraints(
        &mut self,
        topology: &Topology,
        walls: &[bool],
        allowed: &[[bool; 4]],
    ) {
        for cell in 0..walls.len() {
            if walls[cell] {
                continue;
            }
            for dir in Dir::ALL {
                let (next, _) = topology.step_index(cell, dir);
                let (behind, _) = topology.step_index(cell, dir.opp());
                let geometrically_valid = !walls[next] && !walls[behind];
                let reachable = allowed[cell][dir.index()];
                if geometrically_valid && !reachable {
                    self.all_geometric_pushes_allowed = false;
                }
                if reachable && !walls[next] {
                    self.pushable_cells[cell] = true;
                    self.reverse_push_edges[next].push(cell);
                }
            }
        }
    }
}

const fn state_index(cell: usize, dir: Dir) -> usize {
    cell * 4 + dir.index()
}
