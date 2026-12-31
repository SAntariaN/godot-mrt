extends Node

const SIZE := 64
const EFFECT_SCRIPT := preload("res://effect.gd")
const ERROR_LOGGER := preload("res://error_logger.gd")

const SHADER_BASE := """
shader_type spatial;
uniform vec3 albedo = vec3(1.0);
uniform float metallic = 0.0;
uniform float roughness = 1.0;
uniform float specular = 0.5;
void fragment() {
	ALBEDO = albedo;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
}
"""

const SHADER_CLEARCOAT_RIM := """
shader_type spatial;
uniform vec3 albedo = vec3(1.0);
uniform float metallic = 0.0;
uniform float roughness = 0.5;
uniform float specular = 0.5;
uniform float clearcoat = 1.0;
uniform float rim = 1.0;
void fragment() {
	ALBEDO = albedo;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	CLEARCOAT = clearcoat;
	CLEARCOAT_ROUGHNESS = 0.2;
	RIM = rim;
	RIM_TINT = 0.5;
}
"""

const SHADER_TOON := """
shader_type spatial;
render_mode diffuse_toon, specular_toon;
uniform vec3 albedo = vec3(1.0);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 0.5;
	METALLIC = 0.0;
}
"""

const SHADER_VERTEX_LIGHTING := """
shader_type spatial;
render_mode vertex_lighting;
uniform vec3 albedo = vec3(1.0);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}
"""

const SHADER_SSS := """
shader_type spatial;
uniform vec3 albedo = vec3(1.0);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 0.7;
	METALLIC = 0.0;
	SPECULAR = 0.2;
	SSS_STRENGTH = 1.0;
	SSS_TRANSMITTANCE_COLOR = vec4(1.0, 0.5, 0.25, 1.0);
	SSS_TRANSMITTANCE_DEPTH = 0.1;
	SSS_TRANSMITTANCE_BOOST = 1.0;
}
"""

const SHADER_UNSHADED := """
shader_type spatial;
render_mode unshaded;
uniform vec3 albedo = vec3(0.2, 0.4, 0.6);
void fragment() {
	ALBEDO = albedo;
}
"""

const SHADER_EMISSIVE := """
shader_type spatial;
uniform vec3 albedo = vec3(0.2, 0.3, 0.4);
uniform vec3 emission = vec3(0.5, 0.25, 0.1);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	EMISSION = emission;
}
"""

const SHADER_CUSTOM_LIGHT := """
shader_type spatial;
uniform vec3 albedo = vec3(0.3, 0.5, 0.7);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}
void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * 0.5;
}
"""

const SHADER_NEGATIVE_LIGHT := """
shader_type spatial;
void fragment() {
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
void light() {
	DIFFUSE_LIGHT -= LIGHT_COLOR * ATTENUATION;
}
"""

const SHADER_PREMUL_LIT := """
shader_type spatial;
uniform vec3 albedo = vec3(0.2, 0.4, 0.6);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	PREMUL_ALPHA_FACTOR = 0.4;
}
"""

const SHADER_TRANSPARENT := """
shader_type spatial;
render_mode blend_mix, depth_draw_never;
uniform vec3 albedo = vec3(0.1, 0.9, 0.1);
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
	viewport.size = Vector2i(SIZE, SIZE)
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
		"size": Vector2i(SIZE, SIZE),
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
	effect.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	effect.needs_surface_buffers = options.get("needs_surface_buffers", false)
	effect.needs_separate_specular = options.get("needs_separate_specular", false)
	effect.needs_motion_vectors = options.get("needs_motion_vectors", false)
	return effect


func _add_effect(view: Dictionary, callback_type: int = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, options: Dictionary = {}) -> CompositorEffect:
	var effect := _make_effect(options)
	effect.effect_callback_type = callback_type
	view.effects.append(effect)
	view.compositor.compositor_effects = view.effects
	return effect


func _add_quad(view: Dictionary, material: Material, quad_size: float = 1.5, position: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = quad
	mesh_instance.material_override = material
	mesh_instance.position = position
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _add_directional_light(view: Dictionary, energy: float = 1.0, shadows: bool = false) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_energy = energy
	light.shadow_enabled = shadows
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
		"has_albedo": effect.last_has_albedo,
		"has_diffuse_light": effect.last_has_diffuse_light,
		"has_id": effect.last_has_id,
		"layer_valid": effect.last_layer_valid,
		"size": effect.last_size,
		"msaa": effect.last_msaa,
		"albedo_layers": effect.albedo_layers.duplicate(true),
		"diffuse_light_layers": effect.diffuse_light_layers.duplicate(true),
		"color_layers": effect.color_layers.duplicate(true),
		"id": effect.last_id_data,
	}


func _decode_pixel(data: PackedByteArray, x: int, y: int, width: int) -> Color:
	var offset := (y * width + x) * 8
	if offset < 0 or offset + 8 > data.size():
		return Color(0, 0, 0, -1)
	return Color(
		data.decode_half(offset),
		data.decode_half(offset + 2),
		data.decode_half(offset + 4),
		data.decode_half(offset + 6)
	)


func _pixel_pair(result: Dictionary, x: int, y: int) -> Array:
	var size: Vector2i = result.size
	if result.albedo_layers.is_empty():
		return [Color(0, 0, 0, 0), Color(0, 0, 0, 0)]
	return [
		_decode_pixel(result.albedo_layers[0], x, y, size.x),
		_decode_pixel(result.diffuse_light_layers[0], x, y, size.x),
	]


func _pixel_color(result: Dictionary, x: int, y: int) -> Color:
	if result.color_layers.is_empty():
		return Color(0, 0, 0, 0)
	var size: Vector2i = result.size
	return _decode_pixel(result.color_layers[0], x, y, size.x)


func _rest_color(result: Dictionary, x: int, y: int) -> Color:
	var pair := _pixel_pair(result, x, y)
	var color := _pixel_color(result, x, y)
	var albedo: Color = pair[0]
	var diffuse_light: Color = pair[1]
	return Color(
		color.r - albedo.r * diffuse_light.r,
		color.g - albedo.g * diffuse_light.g,
		color.b - albedo.b * diffuse_light.b,
		color.a
	)


func _pixel_id(data: PackedByteArray, x: int, y: int) -> int:
	if data.is_empty():
		return -1
	var index := (y * SIZE + x) * 4
	if index + 4 > data.size():
		return -1
	return data.decode_u32(index)


func _center(view: Dictionary) -> Vector2i:
	var size: Vector2i = view.size
	return Vector2i(size.x / 2, size.y / 2)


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


func _close_rgb(a: Color, b: Color, tol: float = 1e-2) -> bool:
	return abs(a.r - b.r) <= tol and abs(a.g - b.g) <= tol and abs(a.b - b.b) <= tol


func _color_buffer_diff(a: PackedByteArray, b: PackedByteArray, width: int, height: int) -> Dictionary:
	if a.size() != b.size() or a.size() != width * height * 8:
		return { "size_match": false, "byte_equal": false, "max": 999.0, "pixels": 0 }
	var max_diff := 0.0
	for y in height:
		for x in width:
			var offset := (y * width + x) * 8
			for i in 4:
				var va := a.decode_half(offset + i * 2)
				var vb := b.decode_half(offset + i * 2)
				max_diff = max(max_diff, abs(va - vb))
	return { "size_match": true, "byte_equal": a == b, "max": max_diff, "pixels": width * height }


func _capture_color(view: Dictionary) -> Image:
	await _wait_frames(2)
	await RenderingServer.frame_post_draw
	var image: Image = view.viewport.get_texture().get_image()
	if image.is_compressed():
		image.decompress()
	return image


func _images_close(a: Image, b: Image, tol: float = 4.0 / 255.0) -> Dictionary:
	var max_diff := 0.0
	if a.get_size() != b.get_size() or a.get_format() != b.get_format():
		return { "size_match": false, "max": 999.0 }
	for y in a.get_height():
		for x in a.get_width():
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			max_diff = max(max_diff, max(abs(pa.r - pb.r), max(abs(pa.g - pb.g), max(abs(pa.b - pb.b), abs(pa.a - pb.a)))))
	return { "size_match": true, "max": max_diff }


func _read_center(view: Dictionary, effect: CompositorEffect) -> Dictionary:
	var result := await _read_effect(effect)
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	return {
		"result": result,
		"alb": pair[0],
		"dl": pair[1],
		"col": _pixel_color(result, center.x, center.y),
		"rest": _rest_color(result, center.x, center.y),
	}


func _test_clearing_and_lifecycle() -> void:
	var view := _create_view()
	view.environment.background_color = Color(0.2, 0.8, 0.3)
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT)
	_add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_separate_specular": true })
	var quad := _add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.7, 0.3, 0.2), "specular": 0.0 }))
	_add_directional_light(view)
	await _wait_frames(5)

	# Request off: accessors are unavailable and readbacks are empty.
	var result := await _read_effect(effect)
	_check(not result.has_albedo and not result.has_diffuse_light and not result.has_id, "unrequested view must expose no surface textures")
	_check(not result.layer_valid, "unrequested view must report invalid layer accessors")
	_check(result.albedo_layers.is_empty() and result.diffuse_light_layers.is_empty() and result.id.is_empty(), "unrequested readback must be empty")
	_check(result.color_layers.size() == 1, "color readback must still work with surface buffers off")
	_check(not effect.albedo_texture.is_valid() and not effect.diffuse_light_texture.is_valid() and not effect.render_object_id_texture.is_valid(), "unrequested accessors must return empty RIDs")

	effect.needs_surface_buffers = true
	await _wait_frames(3)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_diffuse_light and result.has_id, "requesting effect must allocate all surface textures")
	_check(result.size == view.size, "output textures must use internal render resolution")
	_check(result.layer_valid, "layer accessors must be valid for a single view")
	_check(effect.albedo_texture.is_valid() and effect.diffuse_light_texture.is_valid() and effect.render_object_id_texture.is_valid(), "accessors must return valid texture RIDs")
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0), "lit albedo alpha must be 1")
	_check(_close_color(pair[0], Color(0.7, 0.3, 0.2, 1.0), 4e-2), "albedo should match material albedo")
	_check(pair[1].r + pair[1].g + pair[1].b > 0.1, "diffuse light should be nonzero")
	var clear_pair := _pixel_pair(result, 0, 0)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4), "non-black background must not leak into cleared Albedo")
	_check(_close_color(clear_pair[1], Color(0, 0, 0, 1), 1e-4, false), "non-black background must not leak into cleared Diffuse Light")
	_check(_pixel_id(result.id, center.x, center.y) != 0, "opaque center must contain an ID")
	_check(_pixel_id(result.id, 0, 0) == 0, "non-black background must not leak into the cleared ID")

	# Resizing reallocates the surface outputs at the new internal size.
	view.viewport.size = Vector2i(80, 48)
	view.size = Vector2i(80, 48)
	await _wait_frames(4)
	result = await _read_effect(effect)
	_check(result.size == view.size, "resized surface textures must use the new internal resolution")
	_check(result.has_albedo and result.has_diffuse_light and result.has_id, "resize must keep surface textures allocated")
	_check(result.layer_valid and effect.albedo_texture.is_valid() and effect.diffuse_light_texture.is_valid(), "resize must refresh layer accessors")
	center = _center(view)
	pair = _pixel_pair(result, center.x, center.y)
	_check(_close_color(pair[0], Color(0.7, 0.3, 0.2, 1.0), 4e-2), "resized albedo should match material albedo")
	_check(pair[1].r + pair[1].g + pair[1].b > 0.1, "resized diffuse light should be nonzero")
	view.viewport.size = Vector2i(SIZE, SIZE)
	view.size = Vector2i(SIZE, SIZE)
	await _wait_frames(3)

	# The opaque pass clears surface outputs when geometry disappears.
	quad.visible = false
	await _wait_frames(3)
	result = await _read_effect(effect)
	center = _center(view)
	clear_pair = _pixel_pair(result, center.x, center.y)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4), "opaque pass must clear Albedo")
	_check(_close_color(clear_pair[1], Color(0, 0, 0, 1), 1e-4, false), "opaque pass must clear Diffuse Light")
	_check(_pixel_id(result.id, center.x, center.y) == 0, "opaque pass must clear the ID")
	quad.visible = true
	await _wait_frames(3)

	# BG_KEEP preserves color but must clear the three surface targets.
	view.environment.background_mode = Environment.BG_KEEP
	await _wait_frames(3)
	result = await _read_effect(effect)
	center = _center(view)
	pair = _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0), "BG_KEEP opaque albedo written")
	_check(pair[1].r + pair[1].g + pair[1].b > 0.1, "BG_KEEP opaque diffuse light written")
	quad.visible = false
	await _wait_frames(3)
	result = await _read_effect(effect)
	clear_pair = _pixel_pair(result, center.x, center.y)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4), "BG_KEEP must clear Albedo")
	_check(_close_color(clear_pair[1], Color(0, 0, 0, 1), 1e-4, false), "BG_KEEP must clear Diffuse Light")
	_check(_pixel_id(result.id, center.x, center.y) == 0, "BG_KEEP must clear the ID")
	quad.visible = true
	await _wait_frames(2)
	view.environment.background_mode = Environment.BG_COLOR
	await _wait_frames(2)

	# BG_CANVAS also preserves color and clears the surface targets.
	view.environment.background_mode = Environment.BG_CANVAS
	await _wait_frames(3)
	result = await _read_effect(effect)
	center = _center(view)
	pair = _pixel_pair(result, center.x, center.y)
	clear_pair = _pixel_pair(result, 0, 0)
	_check(_close(pair[0].a, 1.0), "BG_CANVAS opaque albedo written")
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4), "BG_CANVAS background Albedo stays cleared")
	_check(_close_color(clear_pair[1], Color(0, 0, 0, 1), 1e-4, false), "BG_CANVAS background Diffuse Light stays cleared")
	view.environment.background_mode = Environment.BG_COLOR
	await _wait_frames(2)

	# Disabling the request frees the textures and marks accessors unavailable.
	effect.needs_surface_buffers = false
	await _wait_frames(3)
	result = await _read_effect(effect)
	_check(not result.has_albedo and not result.has_diffuse_light and not result.has_id, "disabling request must free surface textures")
	_check(not result.layer_valid, "disabled request must report invalid layer accessors")
	_check(result.albedo_layers.is_empty() and result.diffuse_light_layers.is_empty() and result.id.is_empty(), "disabled readback must be empty")
	_check(not effect.albedo_texture.is_valid() and not effect.diffuse_light_texture.is_valid() and not effect.render_object_id_texture.is_valid(), "disabled accessors must return empty RIDs")
	await _destroy_view(view)


func _test_multiple_viewports() -> void:
	var view_a := _create_view()
	var view_b := _create_view()
	var effect_a := _add_effect(view_a, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var effect_b := _add_effect(view_b, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	_add_quad(view_a, _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.2, 0.1), "specular": 0.0 }))
	_add_quad(view_b, _make_material(SHADER_BASE, { "albedo": Vector3(0.1, 0.3, 0.9), "specular": 0.0 }))
	var light_a := _add_directional_light(view_a)
	light_a.light_color = Color(1.0, 0.2, 0.2)
	var light_b := _add_directional_light(view_b)
	light_b.light_color = Color(0.2, 0.2, 1.0)
	await _wait_frames(5)
	var center := Vector2i(SIZE / 2, SIZE / 2)
	var result_a := await _read_effect(effect_a)
	var result_b := await _read_effect(effect_b)
	_check(result_a.has_albedo and result_b.has_albedo, "both viewports must expose surface buffers")
	_check(effect_a.albedo_texture != effect_b.albedo_texture, "each viewport must have its own albedo texture")
	_check(effect_a.diffuse_light_texture != effect_b.diffuse_light_texture, "each viewport must have its own diffuse light texture")
	var pair_a := _pixel_pair(result_a, center.x, center.y)
	var pair_b := _pixel_pair(result_b, center.x, center.y)
	_check(_close_color(pair_a[0], Color(0.8, 0.2, 0.1, 1.0), 4e-2), "viewport A albedo must match its material")
	_check(_close_color(pair_b[0], Color(0.1, 0.3, 0.9, 1.0), 4e-2), "viewport B albedo must match its material")
	_check(pair_a[1].r > pair_a[1].g and pair_b[1].b > pair_b[1].r, "each viewport diffuse light must match its own scene")
	await _destroy_view(view_a)
	await _destroy_view(view_b)


func _test_material_paths() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var quad := _add_quad(view, _make_material(SHADER_BASE))
	_add_directional_light(view)
	await _wait_frames(4)
	var center := _center(view)

	var configs := [
		{ "name": "base", "shader": SHADER_BASE, "params": { "albedo": Vector3(0.6, 0.4, 0.2) }, "alpha": 1.0, "unshaded": false },
		{ "name": "vertex lighting", "shader": SHADER_VERTEX_LIGHTING, "params": { "albedo": Vector3(0.5, 0.3, 0.2) }, "alpha": 1.0, "unshaded": false },
		{ "name": "toon", "shader": SHADER_TOON, "params": { "albedo": Vector3(0.4, 0.6, 0.3) }, "alpha": 1.0, "unshaded": false },
		{ "name": "clearcoat and rim", "shader": SHADER_CLEARCOAT_RIM, "params": { "albedo": Vector3(0.2, 0.5, 0.7), "metallic": 0.3, "roughness": 0.4, "clearcoat": 1.0, "rim": 1.0 }, "alpha": 1.0, "unshaded": false },
		{ "name": "SSS", "shader": SHADER_SSS, "params": { "albedo": Vector3(0.7, 0.4, 0.4) }, "alpha": 1.0, "unshaded": false },
		{ "name": "unshaded", "shader": SHADER_UNSHADED, "params": { "albedo": Vector3(0.25, 0.5, 0.75) }, "alpha": 0.5, "unshaded": true },
		{ "name": "emissive", "shader": SHADER_EMISSIVE, "params": {}, "alpha": 1.0, "unshaded": false },
		{ "name": "custom light", "shader": SHADER_CUSTOM_LIGHT, "params": { "albedo": Vector3(0.3, 0.5, 0.7) }, "alpha": 1.0, "unshaded": false },
	]
	for config in configs:
		quad.material_override = _make_material(config.shader, config.params)
		await _wait_frames(3)
		var result := await _read_effect(effect)
		var pair := _pixel_pair(result, center.x, center.y)
		var albedo: Color = pair[0]
		var diffuse_light: Color = pair[1]
		_check(_close(albedo.a, config.alpha), config.name + ": albedo alpha")
		var expected: Vector3 = config.params.get("albedo", Vector3(0.2, 0.3, 0.4))
		_check(_close_color(albedo, Color(expected.x, expected.y, expected.z, config.alpha), 5e-2), config.name + ": albedo should match material")
		if config.unshaded:
			_check(_close_color(diffuse_light, Color(1.0, 1.0, 1.0, 1.0), 2e-2, false), config.name + ": diffuse light must be fog.a")
		else:
			_check(diffuse_light.r + diffuse_light.g + diffuse_light.b > 0.01, config.name + ": diffuse light must be nonzero")
		if config.name == "custom light":
			_check(not _close_color(diffuse_light, Color(1.0, 1.0, 1.0, 1.0), 0.1, false), "custom light must not use the white fallback")
		if config.name == "emissive":
			var rest := _rest_color(result, center.x, center.y)
			_check(rest.r > 0.25 and rest.g > 0.1, "emissive emission must be in rest")
	await _destroy_view(view)


func _test_outputs_independent() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var quad := _add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(1.0, 1.0, 1.0), "specular": 0.0, "roughness": 1.0 }))
	_add_directional_light(view, 1.0)

	# Known albedo; white non-specular surface has diffuse light equal to color.
	await _wait_frames(4)
	var base := await _read_center(view, effect)
	_check(_close_color(base.alb, Color(1.0, 1.0, 1.0, 1.0), 3e-2), "white albedo must match material")
	_check(_close_rgb(base.dl, base.col, 3e-2), "white surface without specular must have diffuse light == color")
	_check(base.dl.r + base.dl.g + base.dl.b > 0.1, "diffuse light must be nonzero")
	_check(base.alb.a == 1.0, "lit albedo alpha must be 1")

	# Changing only albedo leaves diffuse light unchanged for a non-metallic surface without specular.
	quad.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.6, 0.2), "specular": 0.0, "roughness": 1.0 })
	await _wait_frames(3)
	var changed := await _read_center(view, effect)
	_check(_close_color(changed.alb, Color(0.3, 0.6, 0.2, 1.0), 3e-2), "changed albedo must match the new material color")
	_check(_close_rgb(changed.dl, base.dl, 5e-3), "diffuse light must not change when only albedo changes")
	_check(not _close_rgb(changed.col, base.col, 5e-2), "color must follow the changed albedo")

	# Black glossy surface has a visible highlight in rest.
	quad.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.0, 0.0, 0.0), "specular": 1.0, "roughness": 0.1 })
	await _wait_frames(3)
	var glossy := await _read_center(view, effect)
	_check(_close_color(glossy.alb, Color(0.0, 0.0, 0.0, 1.0), 1e-2), "black glossy albedo must be black")
	_check(glossy.rest.r + glossy.rest.g + glossy.rest.b > 0.1, "black glossy highlight must appear in rest")
	_check(_close_rgb(glossy.rest, glossy.col, 2e-2), "black albedo leaves the full color in rest")

	# Metallic 1 has diffuse light 0.
	quad.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.6, 0.3), "metallic": 1.0, "roughness": 0.2, "specular": 0.5 })
	await _wait_frames(3)
	var metallic := await _read_center(view, effect)
	_check(_close_color(metallic.alb, Color(0.8, 0.6, 0.3, 1.0), 4e-2), "metallic albedo must match material")
	_check(metallic.dl.r <= 5e-3 and metallic.dl.g <= 5e-3 and metallic.dl.b <= 5e-3, "metallic 1 must have diffuse light 0, got " + str(metallic.dl))

	# Emission appears in rest and does not change albedo or diffuse light.
	quad.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.4, 0.4, 0.4), "specular": 0.0, "roughness": 1.0 })
	await _wait_frames(3)
	var no_emission := await _read_center(view, effect)
	quad.material_override = _make_material(SHADER_EMISSIVE, { "albedo": Vector3(0.4, 0.4, 0.4), "emission": Vector3(0.5, 0.25, 0.1) })
	await _wait_frames(3)
	var emitted := await _read_center(view, effect)
	_check(_close_color(emitted.alb, no_emission.alb, 2e-2), "emission must not change albedo")
	_check(_close_rgb(emitted.dl, no_emission.dl, 5e-3), "emission must not change diffuse light")
	_check(_close_rgb(Color(emitted.col.r - no_emission.col.r, emitted.col.g - no_emission.col.g, emitted.col.b - no_emission.col.b, 1.0), Color(0.5, 0.25, 0.1, 1.0), 3e-2), "emission must appear in color/rest")
	_check(_close_rgb(Color(emitted.rest.r - no_emission.rest.r, emitted.rest.g - no_emission.rest.g, emitted.rest.b - no_emission.rest.b, 1.0), Color(0.5, 0.25, 0.1, 1.0), 3e-2), "emission must appear in rest")

	# Unshaded: albedo is display color (clamped), diffuse light is fog.a.
	quad.material_override = _make_material(SHADER_UNSHADED, { "albedo": Vector3(2.0, 0.5, 0.25) })
	await _wait_frames(3)
	var unshaded := await _read_center(view, effect)
	_check(_close_color(unshaded.alb, Color(1.0, 0.5, 0.25, 0.5), 3e-2), "unshaded albedo must clamp to format with alpha 0.5")
	_check(_close_color(unshaded.dl, Color(1.0, 1.0, 1.0, 1.0), 2e-2, false), "unshaded diffuse light must be fog.a")
	_check(_close_rgb(unshaded.col, Color(2.0, 0.5, 0.25, 1.0), 3e-2), "unshaded color must keep display values above 1")
	_check(_close_rgb(unshaded.rest, Color(1.0, 0.0, 0.0, 1.0), 4e-2), "unshaded values above 1 must end up in rest")

	# Fog: diffuse light scales by transmittance, fog color goes to rest.
	quad.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(1.0, 1.0, 1.0), "specular": 0.0, "roughness": 1.0 })
	await _wait_frames(3)
	var clear := await _read_center(view, effect)
	view.environment.fog_enabled = true
	view.environment.fog_light_color = Color(1.0, 0.0, 0.0)
	view.environment.fog_density = 1.0
	await _wait_frames(3)
	var foggy := await _read_center(view, effect)
	var transmittance := exp(-3.0)
	var fog_amount := 1.0 - transmittance
	_check(_close_color(foggy.alb, clear.alb, 1e-2), "fog must not change albedo")
	_check(_close(foggy.dl.r, clear.dl.r * transmittance, 5e-3) and _close(foggy.dl.g, clear.dl.g * transmittance, 5e-3) and _close(foggy.dl.b, clear.dl.b * transmittance, 5e-3), "diffuse light must be multiplied by fog transmittance")
	_check(_close(foggy.rest.r, fog_amount, 5e-2) and _close(foggy.rest.g, 0.0, 2e-2) and _close(foggy.rest.b, 0.0, 2e-2), "fog color must be in rest, got " + str(foggy.rest))
	_check(_close_color(foggy.col, Color(clear.alb.r * foggy.dl.r + foggy.rest.r, clear.alb.g * foggy.dl.g + foggy.rest.g, clear.alb.b * foggy.dl.b + foggy.rest.b, 1.0), 1e-3, false), "fogged color must rebuild from albedo, diffuse light and rest")
	await _destroy_view(view)


func _test_diffuse_light_format() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var quad := _add_quad(view, _make_material(SHADER_BASE, { "specular": 0.0 }))
	var light := _add_directional_light(view)
	light.light_color = Color(0.83, 0.71, 0.57)
	await _wait_frames(4)

	# A white surface without specular writes the same light to the RGBA16F color buffer.
	var lit := await _read_center(view, effect)
	_check(lit.dl.r > 0.1 and lit.dl.g > 0.1 and lit.dl.b > 0.1, "precision check needs nonzero light in every channel")
	for channel in 3:
		_check(abs(lit.dl[channel] / lit.col[channel] - 1.0) < 0.002, "diffuse light must keep half-float precision, got " + str(lit.dl) + " for " + str(lit.col))
	_check(lit.dl.a == 1.0, "diffuse light alpha must be 1 on opaque geometry")
	_check(_pixel_pair(lit.result, 0, 0)[1] == Color(0, 0, 0, 0), "background diffuse light must be cleared, including alpha")

	quad.material_override = _make_material(SHADER_NEGATIVE_LIGHT)
	await _wait_frames(3)
	var negative := await _read_center(view, effect)
	_check(negative.dl == Color(0, 0, 0, 1), "negative diffuse light must clamp to 0, got " + str(negative.dl))
	await _destroy_view(view)


func _test_color_unchanged() -> void:
	var view := _create_view()
	view.environment.background_color = Color(0.12, 0.16, 0.22)
	view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	view.environment.ambient_light_color = Color(0.35, 0.4, 0.5)
	view.environment.ambient_light_energy = 0.8
	view.environment.fog_enabled = true
	view.environment.fog_light_color = Color(0.8, 0.4, 0.2)
	view.environment.fog_density = 0.25

	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.95, 0.85)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	view.viewport.add_child(sun)
	sun.look_at_from_position(Vector3(-2.0, 3.0, 5.0), Vector3.ZERO, Vector3.UP)

	var omni := OmniLight3D.new()
	omni.position = Vector3(1.6, 1.2, 1.6)
	omni.light_color = Color(1.0, 0.35, 0.2)
	omni.light_energy = 1.5
	omni.omni_range = 6.0
	view.viewport.add_child(omni)

	var spot := SpotLight3D.new()
	spot.light_color = Color(0.3, 0.65, 1.0)
	spot.light_energy = 2.0
	spot.spot_range = 8.0
	spot.spot_angle = 35.0
	spot.shadow_enabled = true
	view.viewport.add_child(spot)
	spot.look_at_from_position(Vector3(-1.8, 1.2, 2.0), Vector3(-0.6, 0.2, 0.0), Vector3.UP)

	var backdrop := MeshInstance3D.new()
	var plane := QuadMesh.new()
	plane.size = Vector2(4.0, 4.0)
	backdrop.mesh = plane
	backdrop.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.45, 0.5, 0.4), "specular": 0.0, "roughness": 1.0 })
	backdrop.position = Vector3(0.0, 0.0, -1.0)
	view.viewport.add_child(backdrop)

	var caster := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.35, 0.35, 0.35)
	caster.mesh = box
	caster.material_override = _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.3, 0.3), "specular": 0.0 })
	caster.position = Vector3(0.2, 0.4, 0.5)
	view.viewport.add_child(caster)

	var materials := [
		_make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.4, 0.2), "specular": 0.0 }),
		_make_material(SHADER_TOON, { "albedo": Vector3(0.4, 0.6, 0.3) }),
		_make_material(SHADER_BASE, { "albedo": Vector3(0.5, 0.3, 0.7), "specular": 0.8, "roughness": 0.25 }),
		_make_material(SHADER_BASE, { "albedo": Vector3(0.9, 0.7, 0.3), "metallic": 1.0, "roughness": 0.2 }),
		_make_material(SHADER_EMISSIVE, { "albedo": Vector3(0.2, 0.3, 0.4), "emission": Vector3(0.5, 0.25, 0.1) }),
		_make_material(SHADER_UNSHADED, { "albedo": Vector3(0.25, 0.5, 0.75) }),
		_make_material(SHADER_CUSTOM_LIGHT, {}),
		_make_material(SHADER_CLEARCOAT_RIM, { "albedo": Vector3(0.2, 0.5, 0.7), "metallic": 0.3, "roughness": 0.4, "rim": 0.0 }),
		_make_material(SHADER_CLEARCOAT_RIM, { "albedo": Vector3(0.7, 0.4, 0.2), "metallic": 0.0, "roughness": 0.4, "clearcoat": 0.0, "rim": 1.0 }),
		_make_material(SHADER_VERTEX_LIGHTING, { "albedo": Vector3(0.5, 0.3, 0.2) }),
	]
	var positions := [
		Vector3(-1.5, 1.25, 0.0), Vector3(-0.5, 1.25, 0.0), Vector3(0.5, 1.25, 0.0), Vector3(1.5, 1.25, 0.0),
		Vector3(-1.5, 0.0, 0.0), Vector3(-0.5, 0.0, 0.0), Vector3(0.5, 0.0, 0.0), Vector3(1.5, 0.0, 0.0),
		Vector3(-1.5, -1.25, 0.0), Vector3(-0.5, -1.25, 0.0),
	]
	for i in materials.size():
		_add_quad(view, materials[i], 0.85, positions[i])

	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": false })
	await _wait_frames(6)
	var off := await _read_effect(effect)
	_check(off.color_layers.size() == 1, "color buffer capture must work with request off")
	effect.needs_surface_buffers = true
	await _wait_frames(8)
	var on := await _read_effect(effect)
	_check(on.has_albedo and on.has_diffuse_light, "color comparison must have surface buffers enabled")
	_check(on.color_layers.size() == 1, "color buffer capture must work with request on")
	if off.color_layers.size() == 1 and on.color_layers.size() == 1:
		var width: int = off.size.x
		var height: int = off.size.y
		var diff := _color_buffer_diff(off.color_layers[0], on.color_layers[0], width, height)
		_check(diff.size_match, "color buffers have the same size")
		if diff.size_match:
			print("Color buffer off/on: byte_equal=", diff.byte_equal, " max_diff=", diff.max)
			_check(diff.byte_equal and diff.max == 0.0, "color buffer must be byte-identical with surface buffers off and on (byte_equal=" + str(diff.byte_equal) + ", max diff=" + str(diff.max) + ")")
	await _destroy_view(view)


func _test_transparent_writes_id_not_albedo() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	var opaque := _add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.3, 0.2), "specular": 0.0 }), 1.3, Vector3(-0.2, 0, 0))
	var transparent := _add_quad(view, _make_material(SHADER_TRANSPARENT), 1.0, Vector3(0.5, 0, 0.5))
	_add_directional_light(view, 0.8)
	await _wait_frames(5)
	var result := await _read_effect(effect)
	var opaque_id := RenderingServer.instance_get_render_object_id(opaque.get_instance())
	var transparent_id := RenderingServer.instance_get_render_object_id(transparent.get_instance())
	_check(opaque_id != 0 and transparent_id != 0 and opaque_id != transparent_id, "opaque and transparent meshes need distinct IDs")

	var opaque_pos := _world_to_pixel(view, Vector3(-0.5, 0.0, 0.0))
	var overlap_pos := _world_to_pixel(view, Vector3(0.25, 0.0, 0.0))
	var transparent_only_pos := _world_to_pixel(view, Vector3(0.85, 0.0, 0.0))
	var opaque_pair := _pixel_pair(result, opaque_pos.x, opaque_pos.y)
	var overlap_pair := _pixel_pair(result, overlap_pos.x, overlap_pos.y)
	var transparent_pair := _pixel_pair(result, transparent_only_pos.x, transparent_only_pos.y)
	_check(_close(opaque_pair[0].a, 1.0), "opaque region albedo written")
	_check(_close_color(overlap_pair[0], opaque_pair[0], 4e-2), "transparent must not overwrite opaque Albedo")
	_check(_close_rgb(overlap_pair[1], opaque_pair[1], 4e-2), "transparent must not overwrite opaque Diffuse Light")
	_check(_close_color(transparent_pair[0], Color(0, 0, 0, 0), 1e-4), "transparent-only pixels must leave Albedo cleared")
	_check(_close_color(transparent_pair[1], Color(0, 0, 0, 1), 1e-4, false), "transparent-only pixels must leave Diffuse Light cleared")
	_check(_pixel_id(result.id, opaque_pos.x, opaque_pos.y) == opaque_id, "opaque region should store opaque ID")
	_check(_pixel_id(result.id, overlap_pos.x, overlap_pos.y) == opaque_id, "transparent must not overwrite opaque ID")
	_check(_pixel_id(result.id, transparent_only_pos.x, transparent_only_pos.y) == 0, "transparent-only region must leave opaque ID cleared")
	await _destroy_view(view)


func _test_fog_and_premul_separation() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": true })
	_add_quad(view, _make_material(SHADER_PREMUL_LIT))
	_add_directional_light(view, 1.0)
	await _wait_frames(4)
	var base_result := await _read_effect(effect)
	var center := _center(view)
	var base_pair := _pixel_pair(base_result, center.x, center.y)
	_check(_close_color(base_pair[0], Color(0.2, 0.4, 0.6, 1.0), 3e-2), "premultiplied lit albedo must be unpremultiplied")
	_check(base_pair[0].a == 1.0, "premultiplied lit albedo alpha must be 1")

	view.environment.fog_enabled = true
	view.environment.fog_light_color = Color(1, 0, 0)
	view.environment.fog_density = 1.0
	await _wait_frames(4)
	var fog_result := await _read_effect(effect)
	var fog_pair := _pixel_pair(fog_result, center.x, center.y)
	_check(_close_color(fog_pair[0], base_pair[0], 3e-2), "Albedo must be pre-fog")
	var transmittance := exp(-3.0)
	_check(_close_rgb(fog_pair[1], Color(base_pair[1].r * transmittance, base_pair[1].g * transmittance, base_pair[1].b * transmittance, 1.0), 5e-3), "Diffuse Light must be multiplied by fog transmittance")
	var base_rest := _rest_color(base_result, center.x, center.y)
	var fog_rest := _rest_color(fog_result, center.x, center.y)
	_check(fog_rest.r > base_rest.r + 0.05 and fog_rest.r > fog_rest.g, "fog color must end up in rest")
	await _destroy_view(view)


func _test_msaa_refused_without_breaking_color() -> void:
	var view := _create_view({ "msaa": Viewport.MSAA_4X })
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_surface_buffers": false })
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.6, 0.9) }))
	_add_directional_light(view)
	await _wait_frames(5)
	var color_off := await _capture_color(view)

	effect.needs_surface_buffers = true
	await _wait_frames(4)
	var result := await _read_effect(effect)
	_check(not result.has_albedo and not result.has_diffuse_light and not result.has_id, "MSAA view must refuse surface buffers")
	_check(not result.layer_valid, "MSAA view must report invalid layer accessors")
	_check(result.albedo_layers.is_empty() and result.diffuse_light_layers.is_empty() and result.id.is_empty(), "MSAA view must expose empty readbacks")
	_check(not effect.albedo_texture.is_valid() and not effect.diffuse_light_texture.is_valid() and not effect.render_object_id_texture.is_valid(), "MSAA view accessors must return empty RIDs")
	var color_on := await _capture_color(view)
	var diff := _images_close(color_off, color_on)
	_check(diff.size_match, "MSAA refusal color comparison image sizes match")
	_check(diff.max <= 4.0 / 255.0, "MSAA-refused view color output must match unrequested view (max diff " + str(diff.max) + ")")
	await _destroy_view(view)


func _surface_order_from_args() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--surface-order="):
			return arg.trim_prefix("--surface-order=")
	return ""


func _test_surface_advanced_order(order: String) -> void:
	_check(order == "advanced-first" or order == "surface-first", "unknown surface order: " + order)
	var configs := [
		{ "name": "separate specular", "separate": true, "motion": false },
		{ "name": "motion vectors", "separate": false, "motion": true },
		{ "name": "separate specular and motion vectors", "separate": true, "motion": true },
	]
	var entries: Array[Dictionary] = []
	for config in configs:
		var view := _create_view()
		var options := {}
		if order == "advanced-first":
			options["needs_surface_buffers"] = false
			options["needs_separate_specular"] = config.separate
			options["needs_motion_vectors"] = config.motion
		else:
			options["needs_surface_buffers"] = true
			options["needs_separate_specular"] = false
			options["needs_motion_vectors"] = false
		var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, options)
		_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.45, 0.55, 0.65), "specular": 0.0 }))
		_add_directional_light(view)
		entries.append({ "view": view, "effect": effect, "config": config })
	await _wait_frames(5)

	if order == "advanced-first":
		for entry in entries:
			entry.effect.needs_surface_buffers = true
		await _wait_frames(5)
	elif order == "surface-first":
		for entry in entries:
			entry.effect.needs_separate_specular = entry.config.separate
			entry.effect.needs_motion_vectors = entry.config.motion
		await _wait_frames(5)

	for entry in entries:
		var result := await _read_effect(entry.effect)
		var center := _center(entry.view)
		var label: String = entry.config.name + " (" + order + ")"
		_check(result.has_albedo and result.has_diffuse_light and result.has_id, label + ": surface buffers must be available")
		if not result.has_albedo or not result.has_diffuse_light or not result.has_id:
			continue
		var pair := _pixel_pair(result, center.x, center.y)
		_check(result.layer_valid, label + ": layer accessors must be valid")
		_check(_pixel_id(result.id, center.x, center.y) != 0, label + ": center ID must be valid")
		_check(_close(pair[0].a, 1.0), label + ": lit albedo alpha at center")
		_check(_close_color(pair[0], Color(0.45, 0.55, 0.65, 1.0), 4e-2), label + ": center albedo must match material")
		_check(pair[1].r + pair[1].g + pair[1].b > 0.05, label + ": center diffuse light must be nonzero")

	for entry in entries:
		await _destroy_view(entry.view)


func _run() -> void:
	var surface_order := _surface_order_from_args()
	if not surface_order.is_empty():
		await _test_surface_advanced_order(surface_order)
	else:
		await _test_clearing_and_lifecycle()
		await _test_multiple_viewports()
		await _test_material_paths()
		await _test_outputs_independent()
		await _test_diffuse_light_format()
		await _test_color_unchanged()
		await _test_transparent_writes_id_not_albedo()
		await _test_fog_and_premul_separation()
		await _test_msaa_refused_without_breaking_color()
	for view in views.duplicate():
		await _destroy_view(view)
	await _wait_frames(2)

	var errors: Array[String] = _error_logger.get_errors()
	if surface_order.is_empty():
		var expected_errors := 0
		for error in errors:
			if error.contains("surface buffers are not supported with MSAA"):
				expected_errors += 1
			else:
				_check(false, "unexpected engine error: " + error)
		_check(expected_errors == 1, "MSAA refusal must emit exactly one ERR_PRINT_ONCE message, got " + str(expected_errors))
	else:
		for error in errors:
			_check(false, "unexpected engine error: " + error)

	if failures != 0:
		printerr("Albedo/Diffuse Light MRT test failed with ", failures, " failure(s).")
		get_tree().quit(1)
	elif surface_order.is_empty():
		print("Albedo/Diffuse Light MRT test passed.")
		get_tree().quit(0)
	else:
		print("Surface advanced order test (" + surface_order + ") passed.")
		get_tree().quit(0)
