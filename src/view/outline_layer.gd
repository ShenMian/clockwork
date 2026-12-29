extends RefCounted
## Shared outline render-layer helpers.
## Layer 20 (mask bit 19) is reserved for silhouettes rendered into the
## screen-space outline SubViewport. Highlighted meshes keep their normal
## layers and only gain this extra bit.

const LAYER_NUMBER: int = 20
const LAYER_MASK: int = 1 << (LAYER_NUMBER - 1)


static func set_recursive(node: Node, enabled: bool) -> void:
	if node is VisualInstance3D:
		var visual: VisualInstance3D = node as VisualInstance3D
		if enabled:
			visual.layers |= LAYER_MASK
		else:
			visual.layers &= ~LAYER_MASK
	for child in node.get_children():
		set_recursive(child, enabled)
