@tool
extends CompositorEffect

var readback_requested := false
var last_data := PackedByteArray()
var last_size := Vector2i.ZERO
var has_texture := false

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

func _render_callback(_callback_type: int, render_data: RenderData) -> void:
	var rb := render_data.get_render_scene_buffers()
	if rb == null:
		return
	has_texture = rb.has_render_object_id_texture()
	if readback_requested:
		readback_requested = false
		last_data = PackedByteArray()
		if has_texture:
			last_size = rb.get_internal_size()
			var rd := RenderingServer.get_rendering_device()
			last_data = rd.texture_get_data(rb.get_render_object_id_texture(), 0)
