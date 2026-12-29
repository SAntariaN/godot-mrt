@tool
extends CompositorEffect

var callbacks := 0
var saw_albedo_lighting := false

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_albedo_lighting = true

func _render_callback(_callback_type: int, render_data: RenderData) -> void:
	var rb := render_data.get_render_scene_buffers()
	if rb == null:
		return
	callbacks += 1
	if rb.has_albedo_texture() or rb.has_lighting_texture():
		saw_albedo_lighting = true
