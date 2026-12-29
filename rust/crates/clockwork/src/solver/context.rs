//! Precomputed search context for a level.

use crate::analysis::dead_cells_with_topology;
use crate::board::{CELL_CRATE, Level};
use crate::topology::Topology;

use super::SolverError;

/// Static level data and lookup tables shared by search algorithms.
#[derive(Clone, Debug)]
pub(crate) struct Context {
    topology: Topology,
    target_cells: Vec<usize>,
    dead_cells: Vec<bool>,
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
            .collect();
        let topology = Topology::new(level.size);
        let dead_cells = dead_cells_with_topology(level, &topology);
        Ok(Self {
            topology,
            target_cells,
            dead_cells,
        })
    }

    pub(crate) fn topology(&self) -> &Topology {
        &self.topology
    }

    pub(crate) fn cell_count(&self) -> usize {
        self.topology.cell_count()
    }

    pub(crate) fn heuristic(&self, cells: &[u8]) -> u32 {
        self.target_cells
            .iter()
            .filter(|&&index| cells[index] != CELL_CRATE)
            .count() as u32
    }

    pub(crate) fn is_dead_cell(&self, cell: usize) -> bool {
        self.dead_cells.get(cell).copied().unwrap_or(false)
    }

    pub(crate) fn has_dead_crate(&self, cells: &[u8]) -> bool {
        cells
            .iter()
            .enumerate()
            .any(|(index, &value)| value == CELL_CRATE && self.is_dead_cell(index))
    }
}
