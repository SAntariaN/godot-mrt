extends Node

const SIZE := 64
const COMPOSITE_TOLERANCE := 1e-3
const EFFECT_SCRIPT := preload("res://effect.gd")
const ERROR_LOGGER := preload("res://error_logger.gd")

const SHADER_OPAQUE := """
shader_type spatial;
uniform vec3 albedo = vec3(0.8, 0.3, 0.2);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}
"""

const SHADER_OPAQUE_UNSHADED := """
shader_type spatial;
render_mode unshaded;
uniform vec3 albedo = vec3(0.2, 0.4, 0.8);
void fragment() {
	ALBEDO = albedo;
}
"""

const SHADER_TRANSPARENT_MIX := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.8, 0.4, 0.2);
uniform float alpha = 0.5;
void fragment() {
	ALBEDO = albedo;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_PREMUL := """
shader_type spatial;
render_mode blend_premul_alpha, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.8, 0.4, 0.2);
uniform float alpha = 0.5;
void fragment() {
	ALBEDO = albedo * alpha;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_ADD := """
shader_type spatial;
render_mode blend_add, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.2, 0.6, 1.0);
uniform float alpha = 0.35;
void fragment() {
	ALBEDO = albedo;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_ATC := """
shader_type spatial;
render_mode alpha_to_coverage, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.7, 0.5, 0.3);
uniform float alpha = 0.5;
void fragment() {
	ALBEDO = albedo;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_ATC_AND_ONE := """
shader_type spatial;
render_mode alpha_to_coverage_and_one, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.7, 0.5, 0.3);
uniform float alpha = 1.0;
void fragment() {
	ALBEDO = albedo;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_MIX_OPAQUE := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.7, 0.5, 0.3);
uniform float alpha = 1.0;
void fragment() {
	ALBEDO = albedo;
	ALPHA = alpha;
}
"""

const SHADER_TRANSPARENT_SUB := """
shader_type spatial;
render_mode blend_sub, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.2, 0.3, 0.4);
void fragment() {
	ALBEDO = albedo;
	ALPHA = 0.5;
}
"""

const SHADER_TRANSPARENT_MUL := """
shader_type spatial;
render_mode blend_mul, depth_draw_never, unshaded;
uniform vec3 albedo = vec3(0.5, 0.6, 0.7);
void fragment() {
	ALBEDO = albedo;
	ALPHA = 0.5;
}
"""

var failures := 0
var views: Array[Dictionary] = []
var _error_logger: Logger = null


func _ready() -> void:
	_error_logger = ERROR_LOGGER.new()
	OS.add_logger(_error_logger)
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _wait_frames(count: int = 3) -> void:
	for i in count:
		await get_tree().process_frame


func _create_view(options: Dictionary = {}) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = options.get("size", Vector2i(SIZE, SIZE))
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	viewport.msaa_3d = options.get("msaa", Viewport.MSAA_DISABLED)
	add_child(viewport)

	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	environment.ambient_light_color = Color.BLACK
	environment.ambient_light_energy = 0.0
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.0

	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	var compositor := Compositor.new()
	world_environment.compositor = compositor
	viewport.add_child(world_environment)

	var attributes := CameraAttributesPractical.new()
	attributes.auto_exposure_enabled = false
	attributes.exposure_multiplier = 1.0

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 0.0, 3.0)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.0
	camera.attributes = attributes
	viewport.add_child(camera)
	camera.current = true

	var view := {
		"viewport": viewport,
		"size": viewport.size,
		"environment": environment,
		"compositor": compositor,
		"camera": camera,
		"effects": [],
	}
	views.append(view)
	return view


func _destroy_view(view: Dictionary) -> void:
	for effect in view.effects:
		effect.cleanup_requested = true
	await _wait_frames(2)
	view.viewport.queue_free()
	views.erase(view)
	await _wait_frames(1)


func _make_material(source: String, params: Dictionary = {}) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = source
	var material := ShaderMaterial.new()
	material.shader = shader
	for key in params:
		material.set_shader_parameter(key, params[key])
	return material


func _make_effect(options: Dictionary = {}) -> CompositorEffect:
	var effect: CompositorEffect = EFFECT_SCRIPT.new()
	effect.effect_callback_type = options.get("callback_type", CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT)
	effect.needs_surface_buffers = options.get("needs_surface_buffers", false)
	return effect


func _add_effect(view: Dictionary, callback_type: int = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, options: Dictionary = {}) -> CompositorEffect:
	var effect := _make_effect(options)
	effect.effect_callback_type = callback_type
	view.effects.append(effect)
	view.compositor.compositor_effects = view.effects
	return effect


func _add_quad(view: Dictionary, material: Material, quad_size: float = 3.0, position: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = quad
	mesh_instance.material_override = material
	mesh_instance.position = position
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _add_transparent(view: Dictionary, shader: String, params: Dictionary, quad_size: float, position: Vector3, priority: int = 0) -> MeshInstance3D:
	var material := _make_material(shader, params)
	material.render_priority = priority
	return _add_quad(view, material, quad_size, position)


func _add_directional_light(view: Dictionary, energy: float = 1.0) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_energy = energy
	light.rotation_degrees = Vector3(-35.0, 30.0, 0.0)
	view.viewport.add_child(light)
	return light


func _read_effect(effect: CompositorEffect) -> Dictionary:
	effect.readback_requested = true
	var waited := 0
	while effect.readback_requested and waited < 180:
		await get_tree().process_frame
		waited += 1
	_check(not effect.readback_requested, "readback did not complete")
	await _wait_frames(1)
	_check(effect.compute_error.is_empty(), "compute shader error: " + effect.compute_error)
	return {
		"has_layer": effect.last_has_layer,
		"has_color": effect.last_has_color,
		"has_albedo": effect.last_has_albedo,
		"has_diffuse": effect.last_has_diffuse,
		"has_opaque_id": effect.last_has_opaque_id,
		"layer_color_rid_valid": effect.last_layer_color_rid_valid,
		"layer_id_rid_valid": effect.last_layer_id_rid_valid,
		"layer_rids_empty": effect.last_layer_rids_empty,
		"size": effect.last_size,
		"color": effect.color_data.duplicate(),
		"layer_color": effect.layer_color_data.duplicate(),
		"composite": effect.composite_data.duplicate(),
		"albedo": effect.albedo_data.duplicate(),
		"diffuse": effect.diffuse_data.duplicate(),
		"opaque_id": effect.opaque_id_data.duplicate(),
		"transparent_id": effect.transparent_id_data.duplicate(),
	}


func _decode_half_color(data: PackedByteArray, x: int, y: int, width: int) -> Color:
	var offset := (y * width + x) * 8
	if offset < 0 or offset + 8 > data.size():
		return Color(0, 0, 0, -1)
	return Color(
		data.decode_half(offset),
		data.decode_half(offset + 2),
		data.decode_half(offset + 4),
		data.decode_half(offset + 6)
	)


func _decode_float_color(data: PackedByteArray, x: int, y: int, width: int) -> Color:
	var offset := (y * width + x) * 16
	if offset < 0 or offset + 16 > data.size():
		return Color(0, 0, 0, -1)
	return Color(
		data.decode_float(offset),
		data.decode_float(offset + 4),
		data.decode_float(offset + 8),
		data.decode_float(offset + 12)
	)


func _pixel_id(data: PackedByteArray, x: int, y: int, width: int = SIZE) -> int:
	if data.is_empty():
		return -1
	var index := (y * width + x) * 4
	if index + 4 > data.size():
		return -1
	return data.decode_u32(index)


func _world_to_pixel(view: Dictionary, world: Vector3) -> Vector2i:
	var size: Vector2i = view.size
	var camera_size: float = view.camera.size
	var u := world.x / camera_size + 0.5
	var v := 0.5 - world.y / camera_size
	return Vector2i(clamp(int(floor(u * size.x)), 0, size.x - 1), clamp(int(floor(v * size.y)), 0, size.y - 1))


func _close(a: float, b: float, tol: float = 1e-2) -> bool:
	return abs(a - b) <= tol


func _close_color(a: Color, b: Color, tol: float = 2e-2, check_alpha: bool = true) -> bool:
	if abs(a.r - b.r) > tol or abs(a.g - b.g) > tol or abs(a.b - b.b) > tol:
		return false
	if check_alpha and abs(a.a - b.a) > tol:
		return false
	return true


func _max_rgb_diff_float_vs_half(float_data: PackedByteArray, half_data: PackedByteArray, size: Vector2i) -> float:
	if float_data.size() != size.x * size.y * 16 or half_data.size() != size.x * size.y * 8:
		return 999.0
	var max_diff := 0.0
	for y in size.y:
		for x in size.x:
			var a := _decode_float_color(float_data, x, y, size.x)
			var b := _decode_half_color(half_data, x, y, size.x)
			max_diff = max(max_diff, abs(a.r - b.r))
			max_diff = max(max_diff, abs(a.g - b.g))
			max_diff = max(max_diff, abs(a.b - b.b))
	return max_diff


func _test_opaque_data_unchanged() -> void:
	var view := _create_view()
	view.environment.background_color = Color(0.1, 0.2, 0.3)
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	_add_quad(view, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.8, 0.3, 0.2) }), 1.6, Vector3(-0.2, 0.0, 0.0))
	var transparent := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.1, 0.9, 0.1), "alpha": 0.5 }, 1.2, Vector3(0.1, 0.0, 0.5))
	_add_directional_light(view)
	await _wait_frames(5)

	var with_transparent := await _read_effect(effect)
	_check(with_transparent.has_layer, "visible transparent must create a transparent layer")
	_check(not with_transparent.opaque_id.is_empty(), "opaque ID texture must be readable")

	transparent.visible = false
	await _wait_frames(3)
	var without_transparent := await _read_effect(effect)
	_check(not without_transparent.has_layer, "hidden transparent must not report a layer")
	_check(without_transparent.color.size() == with_transparent.color.size(), "opaque color capture sizes must match")
	_check(with_transparent.color == without_transparent.color, "opaque color must be byte-identical with the transparent visible or hidden")
	_check(with_transparent.opaque_id == without_transparent.opaque_id, "opaque render object ID must be byte-identical with the transparent visible or hidden")
	_check(with_transparent.albedo == without_transparent.albedo, "opaque Albedo must be byte-identical with the transparent visible or hidden")
	_check(with_transparent.diffuse == without_transparent.diffuse, "opaque Diffuse Light must be byte-identical with the transparent visible or hidden")
	_check(not with_transparent.albedo.is_empty() and not with_transparent.diffuse.is_empty(), "opaque Albedo and Diffuse Light captures must not be empty")
	await _destroy_view(view)


func _composite_case(name: String, quads: Array, fog: bool = false) -> void:
	var view := _create_view()
	if fog:
		view.environment.fog_enabled = true
		view.environment.fog_light_color = Color(0.8, 0.4, 0.2)
		view.environment.fog_density = 0.4
	view.environment.background_color = Color(0.05, 0.1, 0.15)
	_add_quad(view, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.6, 0.4, 0.2) }), 1.6, Vector3(-0.2, 0.0, 0.0))
	_add_directional_light(view)
	for quad in quads:
		_add_transparent(view, quad.shader, quad.params, quad.get("size", 1.4), quad.get("pos", Vector3(0.0, 0.0, 0.5)), quad.get("priority", 0))
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": false })
	await _wait_frames(5)

	var off := await _read_effect(effect)
	_check(not off.has_layer, name + ": request off must not report a layer")
	_check(off.layer_rids_empty, name + ": request off must return empty layer RIDs")

	effect.needs_surface_buffers = true
	await _wait_frames(6)
	var on := await _read_effect(effect)
	_check(on.has_layer, name + ": request on must report a layer")
	_check(on.composite.size() == on.size.x * on.size.y * 16, name + ": composite capture must have the internal size")
	var diff := _max_rgb_diff_float_vs_half(on.composite, off.color, on.size)
	print("Composite ", name, ": max_diff=", diff)
	_check(diff <= COMPOSITE_TOLERANCE, name + ": composite must match request off (max diff " + str(diff) + ")")
	await _destroy_view(view)


func _test_composite_matches_request_off() -> void:
	var mix_params := { "albedo": Vector3(0.8, 0.4, 0.2), "alpha": 0.5 }
	var premul_params := { "albedo": Vector3(0.7, 0.5, 0.3), "alpha": 0.6 }
	var add_params := { "albedo": Vector3(0.2, 0.6, 1.0), "alpha": 0.35 }
	await _composite_case("mix", [{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params }])
	await _composite_case("premul", [{ "shader": SHADER_TRANSPARENT_PREMUL, "params": premul_params }])
	await _composite_case("add", [{ "shader": SHADER_TRANSPARENT_ADD, "params": add_params }])
	var sub_params := { "albedo": Vector3(0.3, 0.1, 0.2), "alpha": 0.5 }
	await _composite_case("sub", [{ "shader": SHADER_TRANSPARENT_SUB, "params": sub_params }])
	await _composite_case("mix_then_sub", [
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_SUB, "params": sub_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("sub_then_mix", [
		{ "shader": SHADER_TRANSPARENT_SUB, "params": sub_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("mix_over_add", [
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_ADD, "params": add_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("add_over_mix", [
		{ "shader": SHADER_TRANSPARENT_ADD, "params": add_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("premul_over_mix", [
		{ "shader": SHADER_TRANSPARENT_PREMUL, "params": premul_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("mix_over_premul", [
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_PREMUL, "params": premul_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("fog_mix_over_add", [
		{ "shader": SHADER_TRANSPARENT_MIX, "params": mix_params, "pos": Vector3(-0.2, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_ADD, "params": add_params, "pos": Vector3(0.2, 0.0, 0.5), "priority": 1 },
	], true)
	await _composite_case("alpha_to_coverage_partial_then_opaque_mix", [
		{ "shader": SHADER_TRANSPARENT_ATC, "params": { "albedo": Vector3(0.7, 0.5, 0.3), "alpha": 0.4 }, "pos": Vector3(0.0, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_MIX, "params": { "albedo": Vector3(0.8, 0.4, 0.2), "alpha": 1.0 }, "pos": Vector3(0.0, 0.0, 0.5), "priority": 1 },
	])
	await _composite_case("alpha_to_coverage_and_one_opaque_last", [
		{ "shader": SHADER_TRANSPARENT_ADD, "params": add_params, "pos": Vector3(0.0, 0.0, 0.5), "priority": 0 },
		{ "shader": SHADER_TRANSPARENT_ATC_AND_ONE, "params": { "albedo": Vector3(0.7, 0.5, 0.3), "alpha": 1.0 }, "pos": Vector3(0.0, 0.0, 0.5), "priority": 1 },
	])
func _test_known_layer_values_and_coverage() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var transparent := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.8, 0.4, 0.2), "alpha": 0.5 }, 1.0, Vector3.ZERO)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	_check(result.has_layer, "known mix value must have a layer")
	var center := _world_to_pixel(view, Vector3.ZERO)
	var corner := _world_to_pixel(view, Vector3(0.9, 0.9, 0.0))
	var mix := _decode_float_color(result.layer_color, center.x, center.y, result.size.x)
	var clear := _decode_float_color(result.layer_color, corner.x, corner.y, result.size.x)
	_check(_close_color(mix, Color(0.4, 0.2, 0.1, 0.5), 3e-3), "mix layer must hold premultiplied color and coverage, got " + str(mix))
	_check(_close_color(clear, Color(0.0, 0.0, 0.0, 0.0), 1e-4), "layer must be cleared to zero where no transparent was drawn, got " + str(clear))

	transparent.material_override = _make_material(SHADER_TRANSPARENT_ADD, { "albedo": Vector3(0.2, 0.6, 1.0), "alpha": 0.25 })
	await _wait_frames(3)
	result = await _read_effect(effect)
	var add := _decode_float_color(result.layer_color, center.x, center.y, result.size.x)
	_check(_close_color(add, Color(0.05, 0.15, 0.25, 0.0), 3e-3), "additive layer must hold added color and unchanged coverage, got " + str(add))

	# A later opaque-looking fragment must give coverage 1, never a stale or summed value.
	transparent.visible = false
	var first := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.8, 0.4, 0.2), "alpha": 0.25 }, 3.0, Vector3.ZERO, 0)
	_add_transparent(view, SHADER_TRANSPARENT_ATC_AND_ONE, { "albedo": Vector3(0.7, 0.5, 0.3), "alpha": 1.0 }, 3.0, Vector3.ZERO, 1)
	await _wait_frames(4)
	result = await _read_effect(effect)
	var opaque_last := _decode_float_color(result.layer_color, center.x, center.y, result.size.x)
	_check(_close(opaque_last.a, 1.0, 1e-3), "opaque-looking alpha-to-coverage last fragment must give coverage 1, got " + str(opaque_last))
	_check(_close_color(opaque_last, Color(0.7, 0.5, 0.3, 1.0), 3e-3), "opaque-looking last fragment must replace layer color, got " + str(opaque_last))

	# A later mix fragment with alpha 1 also gives coverage 1.
	first.visible = false
	for child in view.viewport.get_children():
		if child is MeshInstance3D and child != transparent:
			child.material_override = _make_material(SHADER_TRANSPARENT_MIX_OPAQUE, { "albedo": Vector3(0.7, 0.5, 0.3), "alpha": 1.0 })
			child.material_override.render_priority = 1
	await _wait_frames(4)
	result = await _read_effect(effect)
	var opaque_mix := _decode_float_color(result.layer_color, center.x, center.y, result.size.x)
	_check(_close(opaque_mix.a, 1.0, 1e-3), "opaque-looking mix last fragment must give coverage 1, got " + str(opaque_mix))
	await _destroy_view(view)


func _test_transparent_id() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var opaque := _add_quad(view, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.5, 0.5, 0.5) }), 1.5, Vector3.ZERO)
	var a := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.8, 0.2, 0.2), "alpha": 0.5 }, 1.0, Vector3(-0.4, 0.0, 0.5), 0)
	var b := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.2, 0.8, 0.2), "alpha": 0.5 }, 1.0, Vector3(0.4, 0.0, 0.5), 1)
	_add_directional_light(view)
	await _wait_frames(5)

	var opaque_id := RenderingServer.instance_get_render_object_id(opaque.get_instance())
	var a_id := RenderingServer.instance_get_render_object_id(a.get_instance())
	var b_id := RenderingServer.instance_get_render_object_id(b.get_instance())
	_check(opaque_id != 0 and a_id != 0 and b_id != 0 and opaque_id != a_id and opaque_id != b_id and a_id != b_id, "all meshes need distinct IDs")

	var a_pos := _world_to_pixel(view, Vector3(-0.6, 0.0, 0.0))
	var b_pos := _world_to_pixel(view, Vector3(0.6, 0.0, 0.0))
	var overlap_pos := _world_to_pixel(view, Vector3(0.0, 0.0, 0.0))
	var opaque_only_pos := _world_to_pixel(view, Vector3(0.6, -0.6, 0.0))
	var background_pos := _world_to_pixel(view, Vector3(0.0, 0.9, 0.0))

	var result := await _read_effect(effect)
	_check(_pixel_id(result.transparent_id, a_pos.x, a_pos.y) == a_id, "transparent A region must store A ID")
	_check(_pixel_id(result.transparent_id, b_pos.x, b_pos.y) == b_id, "transparent B region must store B ID")
	_check(_pixel_id(result.transparent_id, overlap_pos.x, overlap_pos.y) == b_id, "last drawn transparent must win the overlap ID")
	_check(_pixel_id(result.transparent_id, opaque_only_pos.x, opaque_only_pos.y) == 0, "opaque-only region must have transparent ID 0")
	_check(_pixel_id(result.transparent_id, background_pos.x, background_pos.y) == 0, "background region must have transparent ID 0")
	_check(_pixel_id(result.opaque_id, a_pos.x, a_pos.y) == opaque_id, "opaque ID under transparent A must survive")
	_check(_pixel_id(result.opaque_id, b_pos.x, b_pos.y) == opaque_id, "opaque ID under transparent B must survive")
	_check(_pixel_id(result.opaque_id, overlap_pos.x, overlap_pos.y) == opaque_id, "opaque ID under overlapping transparents must survive")
	_check(_pixel_id(result.opaque_id, background_pos.x, background_pos.y) == 0, "background opaque ID must stay 0")

	b.material_override.render_priority = -1
	a.material_override.render_priority = 0
	await _wait_frames(4)
	result = await _read_effect(effect)
	_check(_pixel_id(result.transparent_id, overlap_pos.x, overlap_pos.y) == a_id, "reordered transparents must store the new last drawn ID")
	await _destroy_view(view)


func _test_lifecycle_and_callbacks() -> void:
	var view := _create_view()
	var main_effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var pre_opaque := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, { "needs_surface_buffers": true })
	var post_opaque := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, { "needs_surface_buffers": true })
	var post_sky := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_surface_buffers": true })
	var pre_transparent := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT, { "needs_surface_buffers": true })
	_add_quad(view, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.5, 0.4, 0.3) }), 1.6, Vector3.ZERO)
	_add_directional_light(view)
	await _wait_frames(5)

	# No transparents: no layer in any callback.
	var result := await _read_effect(main_effect)
	_check(not result.has_layer and result.layer_rids_empty, "opaque-only frame must report no layer and empty RIDs")
	_check(not main_effect.observed_has_layer and not main_effect.observed_color_rid_valid and not main_effect.observed_id_rid_valid, "opaque-only POST_TRANSPARENT callback must see no layer")
	for observer in [pre_opaque, post_opaque, post_sky, pre_transparent]:
		_check(not observer.observed_has_layer, "callback before transparents must see no layer")
		_check(not observer.observed_color_rid_valid and not observer.observed_id_rid_valid, "callback before transparents must see empty layer RIDs")

	# Visible transparent: layer appears only in POST_TRANSPARENT.
	var transparent := _add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.2, 0.8, 0.4), "alpha": 0.5 }, 1.2, Vector3.ZERO)
	await _wait_frames(4)
	result = await _read_effect(main_effect)
	_check(result.has_layer and result.layer_color_rid_valid and result.layer_id_rid_valid, "visible transparent must expose both layer textures")
	for observer in [pre_opaque, post_opaque, post_sky, pre_transparent]:
		_check(not observer.observed_has_layer, "earlier callback in the same frame must see no layer")
		_check(not observer.observed_color_rid_valid and not observer.observed_id_rid_valid, "earlier callback in the same frame must get empty layer RIDs")
	_check(main_effect.observed_has_layer and main_effect.observed_color_rid_valid and main_effect.observed_id_rid_valid, "POST_TRANSPARENT callback must see the layer")

	# Hiding and showing toggles the reported layer without stale state.
	transparent.visible = false
	await _wait_frames(3)
	result = await _read_effect(main_effect)
	_check(not result.has_layer and result.layer_rids_empty, "hidden transparent must report no layer")
	transparent.visible = true
	await _wait_frames(3)
	result = await _read_effect(main_effect)
	_check(result.has_layer and result.layer_color_rid_valid and result.layer_id_rid_valid, "showing the transparent must restore the layer")

	# Resize reallocates the layer at the new internal size.
	view.viewport.size = Vector2i(80, 48)
	view.size = Vector2i(80, 48)
	await _wait_frames(4)
	result = await _read_effect(main_effect)
	_check(result.size == Vector2i(80, 48), "resized layer must use the new internal size")
	_check(result.has_layer and result.color.size() == 80 * 48 * 8 and result.layer_color.size() == 80 * 48 * 16 and result.transparent_id.size() == 80 * 48 * 4, "resized layer capture must have the new size")
	var center := _world_to_pixel(view, Vector3.ZERO)
	var layer_center := _decode_float_color(result.layer_color, center.x, center.y, result.size.x)
	_check(_close(layer_center.a, 0.5, 3e-3), "resized layer coverage must remain correct")
	view.viewport.size = Vector2i(SIZE, SIZE)
	view.size = Vector2i(SIZE, SIZE)
	await _wait_frames(3)

	# Disabling the request frees the layer and refreshes accessors.
	for effect in view.effects:
		effect.needs_surface_buffers = false
	await _wait_frames(4)
	result = await _read_effect(main_effect)
	_check(not result.has_layer and result.layer_rids_empty, "disabling the request must report no layer")
	_check(not main_effect.observed_has_layer and not main_effect.observed_color_rid_valid and not main_effect.observed_id_rid_valid, "disabled request must hide the layer in callbacks")
	for effect in view.effects:
		effect.needs_surface_buffers = true
	await _wait_frames(5)
	result = await _read_effect(main_effect)
	_check(result.has_layer and result.layer_color_rid_valid and result.layer_id_rid_valid, "re-enabling the request must restore the layer")
	await _destroy_view(view)


func _test_two_viewports() -> void:
	var view_a := _create_view()
	var view_b := _create_view()
	var effect_a := _add_effect(view_a, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var effect_b := _add_effect(view_b, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	_add_quad(view_a, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.5, 0.3, 0.2) }), 1.5, Vector3.ZERO)
	_add_transparent(view_a, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.8, 0.2, 0.2), "alpha": 0.5 }, 1.0, Vector3.ZERO)
	_add_quad(view_b, _make_material(SHADER_OPAQUE, { "albedo": Vector3(0.2, 0.3, 0.5) }), 1.5, Vector3.ZERO)
	_add_directional_light(view_a)
	_add_directional_light(view_b)
	await _wait_frames(6)
	var result_a := await _read_effect(effect_a)
	var result_b := await _read_effect(effect_b)
	_check(result_a.has_layer and result_a.layer_color_rid_valid and result_a.layer_id_rid_valid, "viewport with transparents must expose the layer")
	_check(not result_b.has_layer and result_b.layer_rids_empty, "viewport without transparents must report no layer")
	await _destroy_view(view_a)
	await _destroy_view(view_b)


func _test_request_off_color() -> void:
	var view := _create_view()
	_add_quad(view, _make_material(SHADER_OPAQUE_UNSHADED, { "albedo": Vector3(0.2, 0.4, 0.8) }), 3.0, Vector3.ZERO)
	_add_transparent(view, SHADER_TRANSPARENT_MIX, { "albedo": Vector3(0.8, 0.4, 0.2), "alpha": 0.5 }, 3.0, Vector3(0.0, 0.0, 0.5))
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": false })
	await _wait_frames(5)
	var off := await _read_effect(effect)
	_check(not off.has_layer and off.layer_rids_empty, "request off must report no layer")
	var center := _world_to_pixel(view, Vector3.ZERO)
	var color := _decode_half_color(off.color, center.x, center.y, off.size.x)
	_check(_close_color(color, Color(0.5, 0.4, 0.5, 1.0), 3e-3), "request off must keep upstream transparent blending in the main color, got " + str(color))

	effect.needs_surface_buffers = true
	await _wait_frames(5)
	var on := await _read_effect(effect)
	_check(on.has_layer, "request on must report a layer")
	var opaque := _decode_half_color(on.color, center.x, center.y, on.size.x)
	_check(_close_color(opaque, Color(0.2, 0.4, 0.8, 1.0), 3e-3), "request on main color must contain only the opaque result, got " + str(opaque))
	var diff := _max_rgb_diff_float_vs_half(on.composite, off.color, on.size)
	print("Composite request_off_reference: max_diff=", diff)
	_check(diff <= COMPOSITE_TOLERANCE, "request on composite must match request off color (max diff " + str(diff) + ")")
	await _destroy_view(view)


func _test_unsupported_blend_warning() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	_add_transparent(view, SHADER_TRANSPARENT_MUL, {}, 1.4, Vector3.ZERO)
	await _wait_frames(5)
	var result := await _read_effect(effect)
	_check(result.has_layer, "multiply transparent must still create a layer")
	await _destroy_view(view)

	var warnings: Array[String] = _error_logger.get_warnings()
	var warning_count := 0
	for warning in warnings:
		if warning.contains("do not support multiply blending"):
			warning_count += 1
	_check(warning_count == 1, "unsupported multiply blending must warn once, got " + str(warning_count))


func _run() -> void:
	await _test_opaque_data_unchanged()
	await _test_composite_matches_request_off()
	await _test_known_layer_values_and_coverage()
	await _test_transparent_id()
	await _test_lifecycle_and_callbacks()
	await _test_two_viewports()
	await _test_request_off_color()
	await _test_unsupported_blend_warning()
	for view in views.duplicate():
		await _destroy_view(view)
	await _wait_frames(2)

	var errors: Array[String] = _error_logger.get_errors()
	for error in errors:
		_check(false, "unexpected engine error: " + error)

	if failures != 0:
		printerr("Transparent layer test failed with ", failures, " failure(s).")
		get_tree().quit(1)
	else:
		print("Transparent layer test passed.")
		get_tree().quit(0)
