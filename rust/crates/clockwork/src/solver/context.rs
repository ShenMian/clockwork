//! Precomputed search context for a level.

use std::collections::VecDeque;

use crate::analysis::{DeadlockScratch, configuration_deadlocked, dead_cells_with_topology};
use crate::board::{CELL_CRATE, CELL_WALL, Level};
use crate::topology::{Dir, Topology};

use super::SolverError;

pub(crate) const UNSOLVABLE: u32 = u32::MAX;
const UNREACHABLE: u32 = u32::MAX;
const INF_COST: i64 = 1 << 50;
const SMALL: usize = 16;

/// Static level data and lookup tables shared by search algorithms.
#[derive(Clone, Debug)]
pub(crate) struct Context {
    topology: Topology,
    walls: Vec<bool>,
    targets: Vec<bool>,
    target_cells: Vec<usize>,
    target_rows: Vec<usize>,
    dead_cells: Vec<bool>,
    target_distances: Vec<Vec<u32>>,
}

impl Context {
    pub(crate) fn new(level: &Level) -> Result<Self, SolverError> {
        if level.size == 0 {
            return Err(SolverError::InvalidLevel(format!(
                "invalid board size: {}",
                level.size
            )));
        }
        let expected = level
            .size
            .checked_mul(level.size)
            .and_then(|n| n.checked_mul(crate::topology::FACE_COUNT))
            .ok_or_else(|| SolverError::InvalidLevel("board size overflow".to_owned()))?;
        if level.cells.len() != expected || level.dest.len() != expected {
            return Err(SolverError::InvalidLevel(
                "level buffers do not match board size".to_owned(),
            ));
        }
        let target_cells = level
            .dest
            .iter()
            .enumerate()
            .filter(|&(_, &dest)| dest != 0)
            .map(|(index, _)| index)
            .collect::<Vec<_>>();
        let topology = Topology::new(level.size);
        let walls: Vec<bool> = level
            .cells
            .iter()
            .map(|&value| value == CELL_WALL)
            .collect();
        let targets: Vec<bool> = level.dest.iter().map(|&dest| dest != 0).collect();
        let dead_cells = dead_cells_with_topology(level, &topology);
        let target_distances = target_cells
            .iter()
            .map(|&target| slide_distances(level, &topology, target))
            .collect();
        let target_rows = (0..target_cells.len()).collect();
        Ok(Self {
            topology,
            walls,
            targets,
            target_cells,
            target_rows,
            dead_cells,
            target_distances,
        })
    }

    pub(crate) fn topology(&self) -> &Topology {
        &self.topology
    }

    pub(crate) fn cell_count(&self) -> usize {
        self.topology.cell_count()
    }

    pub(crate) fn missing_targets(&self, cells: &[u8]) -> u32 {
        self.target_cells
            .iter()
            .filter(|&&index| cells[index] != CELL_CRATE)
            .count() as u32
    }

    pub(crate) fn heuristic(&self, cells: &[u8]) -> u32 {
        let mut scratch = DeadlockScratch::default();
        self.heuristic_with_scratch(cells, &mut scratch)
    }

    pub(crate) fn heuristic_with_scratch(
        &self,
        cells: &[u8],
        scratch: &mut DeadlockScratch,
    ) -> u32 {
        if configuration_deadlocked(
            cells,
            &self.topology,
            &self.walls,
            &self.targets,
            &self.dead_cells,
            false,
            scratch,
        ) {
            return UNSOLVABLE;
        }
        let rows = self.target_cells.len();
        if rows == 0 {
            return 0;
        }
        let mut stack_cells = [0usize; SMALL];
        let mut heap_cells = Vec::new();
        let mut crate_count = 0usize;
        for (index, &value) in cells.iter().enumerate() {
            if value != CELL_CRATE {
                continue;
            }
            if crate_count < SMALL {
                stack_cells[crate_count] = index;
            } else {
                if crate_count == SMALL {
                    heap_cells.extend_from_slice(&stack_cells);
                }
                heap_cells.push(index);
            }
            crate_count += 1;
        }
        if crate_count < rows {
            return UNSOLVABLE;
        }
        let crate_cells = if crate_count <= SMALL {
            &stack_cells[..crate_count]
        } else {
            heap_cells.as_slice()
        };
        if scratch.frozen_count == 0 {
            return matching_cost(&self.target_distances, &self.target_rows, crate_cells);
        }
        let target_rows: Vec<usize> = self
            .target_rows
            .iter()
            .copied()
            .filter(|&row| !scratch.frozen[self.target_cells[row]])
            .collect();
        let free_crates: Vec<usize> = crate_cells
            .iter()
            .copied()
            .filter(|&cell| !scratch.frozen[cell])
            .collect();
        if free_crates.len() < target_rows.len() {
            return UNSOLVABLE;
        }
        matching_cost(&self.target_distances, &target_rows, &free_crates)
    }

    pub(crate) fn is_deadlocked(&self, cells: &[u8], scratch: &mut DeadlockScratch) -> bool {
        configuration_deadlocked(
            cells,
            &self.topology,
            &self.walls,
            &self.targets,
            &self.dead_cells,
            false,
            scratch,
        )
    }

    pub(crate) fn is_deadlocked_with_pushers(&self, cells: &[u8]) -> bool {
        let mut scratch = DeadlockScratch::default();
        configuration_deadlocked(
            cells,
            &self.topology,
            &self.walls,
            &self.targets,
            &self.dead_cells,
            true,
            &mut scratch,
        )
    }
}

fn slide_distances(level: &Level, topology: &Topology, target: usize) -> Vec<u32> {
    let cell_count = topology.cell_count();
    let mut distances = vec![UNREACHABLE; cell_count];
    if level.cells[target] == CELL_WALL {
        return distances;
    }
    distances[target] = 0;
    let mut queue = VecDeque::new();
    queue.push_back(target);
    let max_steps = topology.size() * 4;
    while let Some(cell) = queue.pop_front() {
        let next_distance = distances[cell].saturating_add(1);
        for dir in Dir::ALL {
            let mut cursor = cell;
            let mut backward_dir = dir.opp();
            let cycle_dir = backward_dir;
            for _ in 0..max_steps {
                let (previous, previous_dir) = topology.step_index(cursor, backward_dir);
                if level.cells[previous] == CELL_WALL {
                    break;
                }
                let (behind, _) = topology.step_index(previous, previous_dir);
                if level.cells[behind] != CELL_WALL && distances[previous] == UNREACHABLE {
                    distances[previous] = next_distance;
                    queue.push_back(previous);
                }
                cursor = previous;
                backward_dir = previous_dir;
                if cursor == cell && backward_dir == cycle_dir {
                    break;
                }
            }
        }
    }
    distances
}

fn matching_cost(
    target_distances: &[Vec<u32>],
    target_rows: &[usize],
    crate_cells: &[usize],
) -> u32 {
    let rows = target_rows.len();
    let cols = crate_cells.len();
    if rows == 0 {
        return 0;
    }
    if cols < rows {
        return UNSOLVABLE;
    }
    if rows == 1 {
        let distances = &target_distances[target_rows[0]];
        let best = crate_cells
            .iter()
            .map(|&cell| distances[cell])
            .min()
            .unwrap_or(UNREACHABLE);
        return if best == UNREACHABLE {
            UNSOLVABLE
        } else {
            best
        };
    }
    if cols <= SMALL && rows <= SMALL {
        let mut u = [0i64; SMALL + 1];
        let mut v = [0i64; SMALL + 1];
        let mut p = [0usize; SMALL + 1];
        let mut way = [0usize; SMALL + 1];
        let mut minv = [INF_COST; SMALL + 1];
        let mut used = [false; SMALL + 1];
        run_matching(
            target_distances,
            target_rows,
            crate_cells,
            &mut u[..=cols],
            &mut v[..=cols],
            &mut p[..=cols],
            &mut way[..=cols],
            &mut minv[..=cols],
            &mut used[..=cols],
        )
    } else {
        let mut u = vec![0i64; cols + 1];
        let mut v = vec![0i64; cols + 1];
        let mut p = vec![0usize; cols + 1];
        let mut way = vec![0usize; cols + 1];
        let mut minv = vec![INF_COST; cols + 1];
        let mut used = vec![false; cols + 1];
        run_matching(
            target_distances,
            target_rows,
            crate_cells,
            &mut u,
            &mut v,
            &mut p,
            &mut way,
            &mut minv,
            &mut used,
        )
    }
}

#[allow(clippy::too_many_arguments)]
fn run_matching(
    target_distances: &[Vec<u32>],
    target_rows: &[usize],
    crate_cells: &[usize],
    u: &mut [i64],
    v: &mut [i64],
    p: &mut [usize],
    way: &mut [usize],
    minv: &mut [i64],
    used: &mut [bool],
) -> u32 {
    let rows = target_rows.len();
    let cols = crate_cells.len();
    for row in 1..=rows {
        p[0] = row;
        minv.fill(INF_COST);
        used.fill(false);
        let mut j0 = 0usize;
        loop {
            used[j0] = true;
            let i0 = p[j0];
            let mut delta = INF_COST;
            let mut j1 = 0usize;
            for col in 1..=cols {
                if used[col] {
                    continue;
                }
                let raw = target_distances[target_rows[i0 - 1]][crate_cells[col - 1]];
                let cost = if raw == UNREACHABLE {
                    INF_COST
                } else {
                    i64::from(raw)
                };
                let current = cost - u[i0] - v[col];
                if current < minv[col] {
                    minv[col] = current;
                    way[col] = j0;
                }
                if minv[col] < delta {
                    delta = minv[col];
                    j1 = col;
                }
            }
            if delta >= INF_COST / 2 {
                return UNSOLVABLE;
            }
            for col in 0..=cols {
                if used[col] {
                    u[p[col]] += delta;
                    v[col] -= delta;
                } else if col != 0 {
                    minv[col] -= delta;
                }
            }
            j0 = j1;
            if p[j0] == 0 {
                break;
            }
        }
        loop {
            let previous_col = way[j0];
            p[j0] = p[previous_col];
            j0 = previous_col;
            if j0 == 0 {
                break;
            }
        }
    }
    let mut total = 0u64;
    for col in 1..=cols {
        let row = p[col];
        if row == 0 {
            continue;
        }
        let raw = target_distances[target_rows[row - 1]][crate_cells[col - 1]];
        if raw == UNREACHABLE {
            return UNSOLVABLE;
        }
        total += u64::from(raw);
    }
    if total >= u64::from(UNSOLVABLE) {
        UNSOLVABLE
    } else {
        total as u32
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cwl::parse_level;

    fn context_and_level(cwl: &str) -> (Context, Level) {
        let level = parse_level(cwl).expect("parse level");
        let ctx = Context::new(&level).expect("context");
        (ctx, level)
    }

    #[test]
    fn single_slide_counts_as_one_move() {
        let (ctx, level) = context_and_level(
            r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ _ .
# # # #
# # # #
# # # #
"""
"#,
        );
        assert_eq!(ctx.heuristic(&level.cells), 1);
    }

    #[test]
    fn unreachable_target_is_unsolvable() {
        let (ctx, level) = context_and_level(
            r#"
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = """
r $ # .
# # # #
# # # #
# # # #
"""
"#,
        );
        assert_eq!(ctx.heuristic(&level.cells), UNSOLVABLE);
    }

    #[test]
    fn matching_uses_joint_assignment() {
        let distances = vec![vec![0, 1], vec![1, 100]];
        assert_eq!(matching_cost(&distances, &[0, 1], &[0, 1]), 2);

        let impossible = vec![vec![0, UNREACHABLE], vec![0, UNREACHABLE]];
        assert_eq!(matching_cost(&impossible, &[0, 1], &[0, 1]), UNSOLVABLE);
    }

    #[test]
    fn geodesic_orbits_fit_pipeline_limit() {
        for size in 1..=6 {
            let topology = Topology::new(size);
            let limit = size * 4;
            for cell in 0..topology.cell_count() {
                for dir in Dir::ALL {
                    let mut cursor = cell;
                    let mut direction = dir;
                    let mut steps = 0usize;
                    loop {
                        let (next, next_dir) = topology.step_index(cursor, direction);
                        cursor = next;
                        direction = next_dir;
                        steps += 1;
                        assert!(steps <= limit, "orbit exceeded limit at size {size}");
                        if cursor == cell && direction == dir {
                            break;
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn heuristic_never_exceeds_optimal_distance() {
        let path = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../../levels/pm3d_packs/04_average.cwl");
        let level = crate::cwl::load_level_from_pack(path, 3).expect("level");
        let solver = crate::solver::Solver::new(&level).expect("solver");
        let result = solver
            .search(&crate::solver::SearchOptions::default())
            .unwrap();
        let ctx = Context::new(&level).expect("context");
        let mut state = crate::board::BoardState::from_level(&level);
        let total = result.solution.len();
        assert!(ctx.heuristic(state.cells()) <= total as u32);
        for (index, mv) in result.solution.moves.iter().enumerate() {
            assert!(state.apply_move(mv.face, mv.row, mv.col).ok);
            let remaining = (total - index - 1) as u32;
            assert!(
                ctx.heuristic(state.cells()) <= remaining,
                "heuristic exceeds remaining optimal distance at step {index}"
            );
        }
    }
}
