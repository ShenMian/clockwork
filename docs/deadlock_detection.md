# Deadlock Detection in Clockwork

Clockwork's deadlock analysis is based on one rule: a detector may only report or prune a state when it can prove that no valid sequence of moves can solve it. Every method below is an optimistic over-approximation of what is still possible, so a crate is never marked dead or frozen if some reachable sequence could still move it. The analysis is used for hints and visual warnings, and the proven-safe parts are also used to prune solver searches.

## Deadlock Types

### Static Dead Squares

Some cells can never deliver a crate to a destination regardless of where crates or pushers are. Typical examples are corners, wall-adjacent dead lines, and narrow pockets whose geometry only allows pushes away from every destination. These deadlocks depend only on walls and destinations.

![Static dead square](imgs/deadlock_static_dead_square.png)

### Frozen Crate Configurations

Crates can become immovable because walls and other crates block every possible push direction. This includes more than simple corners: two crates blocking each other in a corridor, crates locked side-by-side against a wall, 2x2 blocks, and larger clusters can all form a mutually frozen group even though some individual directions look open at first glance.

![Frozen crate configuration](imgs/deadlock_frozen_cluster.png)

### Stranded Crates

Even when a crate can still be pushed, it may be unable to reach any still-uncovered destination. Permanent obstacles such as frozen crates can cut off the remaining reachable area, or the geometry of a region may leave a crate with no valid route to a target.

![Stranded crate](imgs/deadlock_stranded_crate.png)

### Pusher-Related Deadlocks

A crate can be immovable even without being geometrically frozen if the pusher configuration cannot support the needed push. Pushers can only change position or facing direction by pushing one another, and they can only push a crate along their current facing ray. If every reachable pusher state either cannot reach the crate or cannot supply any usable push direction, the crate is permanently stuck. A related case is a state with no pushers at all, where no crate can ever move again unless the level is already solved.

![Pusher-related deadlock](imgs/deadlock_pusher_related.png)

### Destination Assignment Deadlocks

A crate layout may have enough reusable crates and still be unsolvable because destinations cannot be assigned to distinct crates. If two destinations can only be reached by the same single crate, or a destination is unreachable for every crate, the set of destinations is not matchable even though individual crate counts appear sufficient.

![Destination assignment deadlock](imgs/deadlock_destination_assignment.png)

## Detection Methods

### Reverse Reachability from Destinations

The simplest static detector starts from all destinations and walks pushes backward. A push from a cell toward a neighboring cell is possible only when the cell on the opposite side of the crate is also open, because that is where the pusher must act from. Ignoring crate and pusher occupancy gives a conservative set of viable cells. Anything outside this set, excluding destinations and walls, is definitely dead.

The same reverse reachability idea can be re-run dynamically with frozen crates treated as permanent walls and with already-covered destinations removed. This finds crates that are stranded relative to the remaining puzzle rather than to the original level layout.

### Greatest Fixed Point Freeze Analysis

To detect mutually blocking crate clusters, start by assuming all crates are frozen. A crate is removed from the frozen set if it has at least one direction where both the cell immediately in front of it and the cell immediately behind it are free of walls and non-frozen crates. Repeating this removal until stable leaves the greatest fixed point.

Every crate in that set is truly immovable: if one were the first frozen crate to move, it would need an empty cell ahead and an approachable pusher cell behind, but at least one side in that direction is permanently occupied by a wall or another frozen crate that has not moved yet. Unlike naive propagation from corners, this method also finds mutually locked pairs and larger clusters.

The same fixed-point idea is then layered with pusher reachability. Crates proven frozen are treated as permanent walls when computing optimistic pusher states. Any crate that no reachable pusher state can hit as a first object with a free cell ahead is added to the frozen set, then pusher reachability is recomputed with the enlarged blocker set. Iterating until no crate is added proves immovability by induction: a newly frozen crate could not move even if all still-movable crates were ignored, and because previously frozen crates never move, using them as walls only removes impossible trajectories. This catches chains where one immobile crate blocks the pusher ray that otherwise made a second crate look pushable.

### Optimistic Pusher Reachability

To reason about pusher-caused deadlocks, track possible pusher positions and facing directions. The closure starts from the current pusher states and repeatedly applies optimistic pushes between pushers, ignoring movable crates, pipes, and other pusher occupancy as obstacles and assuming expanded pushers can contract first. Walls and crates already proven frozen are permanent blockers: they stop both pusher and crate rays. Sliding endpoints and the rotation applied when a pusher crosses a cube edge follow the board rules.

The result over-approximates every pusher state that can ever be reached. From those states, each cell gets the set of push directions that some reachable pusher configuration could supply. A crate with no possible push direction is permanently immobile and can be treated as frozen. A crate with some possible directions but no path to any remaining destination is stranded. Because the pusher closure is optimistic, failing to find a usable state proves that no real sequence exists.

### Destination-to-Crate Matching

Counting crates is not enough when several crates can only serve the same destination. A bipartite matching check treats each destination as needing a distinct crate that can still reach it. If no complete matching exists, the state is unsolvable even if the raw crate count looks sufficient. On the heuristic side, the same assignment view produces a lower bound on the number of pushes needed to bring crates onto destinations.

### Surplus-Crate Slack

A state may contain more crates than destinations. In that case, a dead or frozen crate is not automatically fatal: it can simply remain unused as long as the remaining crates can still cover every destination. The analysis therefore counts only usable crates toward covering the remaining destinations. A state is deadlocked only when usable crates are fewer than remaining destinations, the destination assignment is infeasible, or no usable pusher exists with destinations still uncovered.

### Combining the Signals

The final deadlock decision combines these conservative signals:

- a crate lies on a static dead square;
- a crate belongs to a frozen cluster or has no reachable pusher force direction;
- a crate is stranded with respect to the remaining destinations and permanent blockers;
- the remaining destinations cannot be matched to distinct usable crates;
- no pusher exists to move crates in an unfinished level.

Because every detector over-approximates reachability, a positive result is a proof of unsolvability. A negative result only means none of the implemented detectors found a deadlock; it does not guarantee that a solution exists.

## Research Directions

Several stronger methods could be added in the future, provided their conservativeness can be established for a cube topology where pushers can themselves be pushed, rotated, and moved across edges:

- tighter pusher reachability that accounts for movable crate occupancy, pipe occupancy, and actual multi-pusher push ordering beyond the current frozen-blocker fixed point;
- corral or connected-region analysis that matches crates and destinations inside enclosed areas;
- parity and invariant constraints specific to the 6-face cube and sliding movement;
- reverse search distances that incorporate dynamic blockers and pusher positions;
- offline tablebases for exact solvability of crate-layout subproblems.
