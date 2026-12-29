//! Search progress observers and statistics.

use super::node::Node;

/// Callback interface for observing search progress.
pub trait Observer {
    /// Called when a node is expanded.
    fn on_node_expanded(&mut self, _node: &Node<'_>) {}

    /// Called for every generated successor, before duplicate filtering.
    fn on_successor(&mut self, _parent: &Node<'_>, _child: &Node<'_>) {}
}

impl Observer for () {}

/// Simple expanded/generated node counters.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SearchStats {
    expanded: u64,
    generated: u64,
}

impl SearchStats {
    /// Creates zeroed statistics.
    #[must_use]
    pub const fn new() -> Self {
        Self {
            expanded: 0,
            generated: 0,
        }
    }

    /// Returns the number of expanded nodes.
    #[must_use]
    pub const fn expanded(&self) -> u64 {
        self.expanded
    }

    /// Returns the number of generated successors.
    #[must_use]
    pub const fn generated(&self) -> u64 {
        self.generated
    }
}

impl Observer for SearchStats {
    fn on_node_expanded(&mut self, _node: &Node<'_>) {
        self.expanded += 1;
    }

    fn on_successor(&mut self, _parent: &Node<'_>, _child: &Node<'_>) {
        self.generated += 1;
    }
}
