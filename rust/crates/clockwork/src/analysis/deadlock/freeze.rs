//! Geometric freeze analysis using greatest-fixed-point iteration.

use crate::topology::{Dir, Topology};

/// Marks crates that mutually block every push direction with walls or other
/// frozen crates.
///
/// The algorithm starts with every crate marked frozen and repeatedly unfreezes
/// any crate that still has at least one axis whose immediate front and back
/// cells are both free of walls and remaining frozen crates. Because pusher
/// reachability is ignored here, crates left unmarked are guaranteed not to be
/// geometrically frozen.
///
/// `frozen` is overwritten to contain only the resulting frozen crate flags,
/// and the number of frozen crates is returned.
pub(crate) fn compute_frozen_cluster(
    topology: &Topology,
    walls: &[bool],
    crates: &[usize],
    frozen: &mut [bool],
) -> usize {
    frozen.fill(false);
    for &cell in crates {
        frozen[cell] = true;
    }

    loop {
        let mut changed = false;
        for &cell in crates {
            if !frozen[cell] {
                continue;
            }
            if has_open_push_axis(topology, walls, frozen, cell) {
                frozen[cell] = false;
                changed = true;
            }
        }
        if !changed {
            break;
        }
    }

    crates.iter().filter(|&&cell| frozen[cell]).count()
}

fn has_open_push_axis(topology: &Topology, walls: &[bool], frozen: &[bool], cell: usize) -> bool {
    Dir::ALL.into_iter().any(|dir| {
        let (ahead, _) = topology.step_index(cell, dir);
        let (behind, _) = topology.step_index(cell, dir.opp());
        !walls[ahead] && !frozen[ahead] && !walls[behind] && !frozen[behind]
    })
}
