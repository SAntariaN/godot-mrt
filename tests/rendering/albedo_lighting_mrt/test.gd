extends Node

const SIZE := 64
const EFFECT_SCRIPT := preload("res://effect.gd")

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

const SHADER_UNSHADED_PREMUL_FOG := """
shader_type spatial;
render_mode unshaded, fog_disabled;
uniform vec3 albedo = vec3(0.2, 0.4, 0.6);
void fragment() {
	ALBEDO = albedo;
	PREMUL_ALPHA_FACTOR = 0.4;
}
"""

const SHADER_UNSHADED_FOGGED := """
shader_type spatial;
render_mode unshaded;
uniform vec3 albedo = vec3(0.2, 0.4, 0.6);
void fragment() {
	ALBEDO = albedo;
	PREMUL_ALPHA_FACTOR = 0.4;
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

const SHADER_EMISSION_TEXTURE := """
shader_type spatial;
uniform sampler2D emission_tex : source_color, filter_nearest;
uniform vec3 albedo = vec3(0.2, 0.3, 0.4);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	EMISSION = texture(emission_tex, UV).rgb;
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

const SHADER_SPLIT_FALLBACK_EDGE := """
shader_type spatial;
uniform vec3 albedo = vec3(0.8, 0.4, 0.2);
uniform bool emissive = false;
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	if (emissive) {
		EMISSION = vec3(0.5);
	}
}
"""

var failures := 0
var skipped := 0
var views: Array[Dictionary] = []


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _skip(message: String) -> void:
	skipped += 1
	print("SKIP: ", message)


func _wait_frames(count: int = 3) -> void:
	for i in count:
		await get_tree().process_frame


func _create_view(size: Vector2i = Vector2i(64, 64), options: Dictionary = {}) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	viewport.msaa_3d = options.get("msaa", Viewport.MSAA_DISABLED)
	viewport.debug_draw = options.get("debug_draw", Viewport.DEBUG_DRAW_DISABLED)
	viewport.use_taa = false
	viewport.use_debanding = false
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	add_child(viewport)

	var environment := Environment.new()
	environment.background_mode = options.get("bg_mode", Environment.BG_COLOR)
	environment.background_color = Color.BLACK
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	environment.ambient_light_color = Color.BLACK
	environment.ambient_light_energy = 0.0
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.0
	if options.has("ambient_color"):
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = options["ambient_color"]
		environment.ambient_light_energy = options.get("ambient_energy", 1.0)
	if options.has("reflection_color"):
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_BG
		environment.background_color = options["reflection_color"]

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
	if options.get("perspective", false):
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		camera.fov = 60.0
	else:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = options.get("camera_size", 2.0)
	camera.attributes = attributes
	viewport.add_child(camera)
	camera.current = true

	var view := {
		"viewport": viewport,
		"size": size,
		"environment": environment,
		"world_environment": world_environment,
		"compositor": compositor,
		"camera": camera,
		"attributes": attributes,
		"effects": [],
	}
	views.append(view)
	return view


func _destroy_view(view: Dictionary) -> void:
	for effect in view.effects:
		effect.cleanup_requested = true
	for attempt in 30:
		var all_cleaned := true
		for effect in view.effects:
			if not effect.cleaned_up:
				all_cleaned = false
				break
		if all_cleaned:
			break
		await get_tree().process_frame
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


func _make_effect(callback_type: int = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, options: Dictionary = {}) -> CompositorEffect:
	var effect: CompositorEffect = EFFECT_SCRIPT.new()
	effect.effect_callback_type = callback_type
	effect.needs_albedo_lighting = options.get("needs_albedo_lighting", false)
	effect.needs_render_object_id = options.get("needs_render_object_id", false)
	effect.needs_motion_vectors = options.get("needs_motion_vectors", false)
	effect.needs_separate_specular = options.get("needs_separate_specular", false)
	effect.needs_normal_roughness = options.get("needs_normal_roughness", false)
	effect.auto_capture = options.get("auto_capture", false)
	return effect


func _add_effect(view: Dictionary, callback_type: int = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, options: Dictionary = {}) -> CompositorEffect:
	var effect := _make_effect(callback_type, options)
	view.effects.append(effect)
	view.compositor.compositor_effects = view.effects
	return effect


func _add_quad(view: Dictionary, material: Material, quad_size: float = 1.5, position: Vector3 = Vector3.ZERO, rotation_degrees: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = quad
	mesh_instance.material_override = material
	mesh_instance.position = position
	mesh_instance.rotation_degrees = rotation_degrees
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _add_mesh(view: Dictionary, mesh: Mesh, material: Material, position: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material
	mesh_instance.position = position
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _add_directional_light(view: Dictionary, energy: float = 1.0, color: Color = Color.WHITE, shadow: bool = false) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_energy = energy
	light.light_color = color
	light.shadow_enabled = shadow
	# Unrotated directional light points along -Z, so L = +Z and NdotL = 1 for camera-facing quads.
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
		"has_lighting": effect.last_has_lighting,
		"size": effect.last_size,
		"view_count": effect.last_view_count,
		"msaa": effect.last_msaa,
		"albedo_layers": effect.albedo_layers.duplicate(true),
		"lighting_layers": effect.lighting_layers.duplicate(true),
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


func _pixel_pair(result: Dictionary, x: int, y: int, layer: int = 0) -> Array:
	var size: Vector2i = result.size
	if layer < 0 or layer >= result.albedo_layers.size():
		return [Color(0, 0, 0, 0), Color(0, 0, 0, 0)]
	return [
		_decode_pixel(result.albedo_layers[layer], x, y, size.x),
		_decode_pixel(result.lighting_layers[layer], x, y, size.x),
	]


func _center(view: Dictionary) -> Vector2i:
	var size: Vector2i = view.size
	return Vector2i(size.x / 2, size.y / 2)


func _world_to_pixel(view: Dictionary, world: Vector3) -> Vector2i:
	var size: Vector2i = view.size
	var camera_size: float = view.camera.size
	var u := world.x / camera_size + 0.5
	var v := 0.5 - world.y / camera_size
	return Vector2i(clamp(int(floor(u * size.x)), 0, size.x - 1), clamp(int(floor(v * size.y)), 0, size.y - 1))


func _unpremultiply(albedo: Color, lighting: Color) -> Array:
	if albedo.a <= 1e-6:
		return [Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0.0]
	var out_a := Color(albedo.r / albedo.a, albedo.g / albedo.a, albedo.b / albedo.a, 1.0)
	var out_l := Color(lighting.r / albedo.a, lighting.g / albedo.a, lighting.b / albedo.a, lighting.a / albedo.a)
	return [out_a, out_l, lighting.a / albedo.a]


func _close(a: float, b: float, tol: float = 1e-2) -> bool:
	return abs(a - b) <= tol


func _close_color(a: Color, b: Color, tol: float = 2e-2, check_alpha: bool = true) -> bool:
	if abs(a.r - b.r) > tol or abs(a.g - b.g) > tol or abs(a.b - b.b) > tol:
		return false
	if check_alpha and abs(a.a - b.a) > tol:
		return false
	return true


func _srgb_linear(color: Color) -> Color:
	return color.srgb_to_linear()


func _find_luma_extremes(result: Dictionary, layer: int = 0, alpha_threshold: float = 0.99) -> Dictionary:
	var size: Vector2i = result.size
	var min_luma := 1e30
	var max_luma := -1e30
	var min_pos := Vector2i(-1, -1)
	var max_pos := Vector2i(-1, -1)
	var min_pair: Array = []
	var max_pair: Array = []
	for y in size.y:
		for x in size.x:
			var pair := _pixel_pair(result, x, y, layer)
			var albedo: Color = pair[0]
			if albedo.a < alpha_threshold:
				continue
			var lighting: Color = pair[1]
			var luma := lighting.r * 0.2126 + lighting.g * 0.7152 + lighting.b * 0.0722
			if luma < min_luma:
				min_luma = luma
				min_pos = Vector2i(x, y)
				min_pair = pair
			if luma > max_luma:
				max_luma = luma
				max_pos = Vector2i(x, y)
				max_pair = pair
	return {
		"min_luma": min_luma,
		"max_luma": max_luma,
		"min_pos": min_pos,
		"max_pos": max_pos,
		"min_pair": min_pair,
		"max_pair": max_pair,
	}


func _lighting_invariant_max_excess(a: Dictionary, b: Dictionary) -> Dictionary:
	var size_a: Vector2i = a.size
	var size_b: Vector2i = b.size
	if size_a != size_b:
		return { "size_match": false, "checked": 0, "max_excess": 0.0 }
	var max_excess := 0.0
	var checked := 0
	for y in size_a.y:
		for x in size_a.x:
			var pair_a := _pixel_pair(a, x, y)
			var pair_b := _pixel_pair(b, x, y)
			var albedo_a: Color = pair_a[0]
			var album_b: Color = pair_b[0]
			if albedo_a.a < 0.99 or album_b.a < 0.99:
				continue
			var lighting_a: Color = pair_a[1]
			var lighting_b: Color = pair_b[1]
			checked += 1
			var ca: Array = [lighting_a.r, lighting_a.g, lighting_a.b]
			var cb: Array = [lighting_b.r, lighting_b.g, lighting_b.b]
			for channel in 3:
				var va: float = ca[channel]
				var vb: float = cb[channel]
				var allowed: float = 2e-3 + 1e-2 * max(abs(va), abs(vb))
				var excess: float = abs(va - vb) - allowed
				if excess > max_excess:
					max_excess = excess
	return { "size_match": true, "checked": checked, "max_excess": max_excess }


func _assert_lighting_invariant(a: Dictionary, b: Dictionary, label: String) -> void:
	var result := _lighting_invariant_max_excess(a, b)
	_check(result.size_match, label + ": capture sizes differ")
	if not result.size_match:
		return
	_check(result.checked > 0, label + ": no covered pixels compared")
	_check(result.max_excess <= 0.0, label + ": white lighting changed with albedo (excess " + str(result.max_excess) + ")")


func _capture_color(view: Dictionary) -> Image:
	await _wait_frames(2)
	await RenderingServer.frame_post_draw
	var image: Image = view.viewport.get_texture().get_image()
	if image.is_compressed():
		image.decompress()
	return image


func _image_pixel(image: Image, pos: Vector2i) -> Color:
	var clamped := pos.clamp(Vector2i.ZERO, image.get_size() - Vector2i(1, 1))
	return image.get_pixelv(clamped)


func _images_close(a: Image, b: Image, tol: float = 3.0 / 255.0) -> Dictionary:
	var max_diff := 0.0
	var total_diff := 0.0
	var count := 0
	if a.get_size() != b.get_size() or a.get_format() != b.get_format():
		return { "max": 999.0, "mean": 999.0, "size_match": false }
	for y in a.get_height():
		for x in a.get_width():
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			var pa_comp: Array = [pa.r, pa.g, pa.b, pa.a]
			var pb_comp: Array = [pb.r, pb.g, pb.b, pb.a]
			for c in 4:
				var d: float = abs(float(pa_comp[c]) - float(pb_comp[c]))
				max_diff = max(max_diff, d)
				total_diff += d
				count += 1
	return { "max": max_diff, "mean": total_diff / max(float(count), 1.0), "size_match": true, "tol": tol }


func _test_request_off_and_lifecycle() -> void:
	var view := _create_view()
	var effect := _add_effect(view)
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.4, 0.2) }))
	_add_directional_light(view)
	await _wait_frames(5)
	var result := await _read_effect(effect)
	_check(not result.has_albedo and not result.has_lighting, "unrequested view must expose no albedo/lighting textures")
	_check(result.albedo_layers.is_empty() and result.lighting_layers.is_empty(), "unrequested readback must be empty")
	_check(not effect.albedo_texture.is_valid() and not effect.lighting_texture.is_valid(), "unrequested accessors must return empty RIDs")
	_check(effect.callback_count > 0, "effect callback should still run when not requesting outputs")

	effect.needs_albedo_lighting = true
	await _wait_frames(3)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "requesting effect must allocate both textures")
	_check(result.size == view.size, "output textures must use internal render resolution")
	_check(effect.albedo_texture.is_valid() and effect.lighting_texture.is_valid(), "accessors must return valid texture RIDs")
	_check(effect.layer_rid_valid.size() == 1 and effect.layer_rid_valid[0], "layer accessor must be valid for single view")
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	var albedo: Color = pair[0]
	var lighting: Color = pair[1]
	_check(_close(albedo.a, 1.0) and _close(lighting.a, 1.0), "split pixel alpha contract")
	_check(_close_color(albedo, Color(0.6, 0.4, 0.2, 1.0), 3e-2), "albedo should match material albedo")
	_check(lighting.r + lighting.g + lighting.b > 0.1, "split lighting should be nonzero")
	var clear_pair := _pixel_pair(result, 0, 0)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(clear_pair[1], Color(0, 0, 0, 0), 1e-4), "clear pixel must be zero")

	effect.needs_albedo_lighting = false
	await _wait_frames(3)
	result = await _read_effect(effect)
	_check(not result.has_albedo and not result.has_lighting, "disabling request must free textures on next render")
	_check(not effect.albedo_texture.is_valid() and not effect.lighting_texture.is_valid(), "disabled accessors must return empty")

	effect.needs_albedo_lighting = true
	await _wait_frames(3)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "re-enabling request must allocate textures again")
	await _destroy_view(view)


func _test_independent_and_shared_views_and_callback_toggle() -> void:
	var view_a := _create_view()
	var view_b := _create_view()
	var effect_a := _add_effect(view_a, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var effect_b := _add_effect(view_b, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view_a, _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.2, 0.2) }))
	_add_quad(view_b, _make_material(SHADER_BASE, { "albedo": Vector3(0.2, 0.8, 0.2) }))
	_add_directional_light(view_a)
	_add_directional_light(view_b)
	await _wait_frames(4)
	var result_a := await _read_effect(effect_a)
	var result_b := await _read_effect(effect_b)
	_check(result_a.has_albedo and result_b.has_albedo, "independent effects should allocate independently")
	effect_a.needs_albedo_lighting = false
	await _wait_frames(3)
	result_a = await _read_effect(effect_a)
	result_b = await _read_effect(effect_b)
	_check(not result_a.has_albedo, "disabling one effect must free its view only")
	_check(result_b.has_albedo, "other viewport must keep outputs")

	# A shared CompositorEffect requests for every viewport using the compositor resource.
	var view_c := _create_view()
	var view_d := _create_view()
	var shared_effect := _make_effect(CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var capture_c: CompositorEffect = EFFECT_SCRIPT.new()
	capture_c.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	var capture_d: CompositorEffect = EFFECT_SCRIPT.new()
	capture_d.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	view_c.effects = [shared_effect, capture_c]
	view_d.effects = [shared_effect, capture_d]
	view_c.compositor.compositor_effects = view_c.effects
	view_d.compositor.compositor_effects = view_d.effects
	_add_quad(view_c, _make_material(SHADER_BASE))
	_add_quad(view_d, _make_material(SHADER_BASE))
	_add_directional_light(view_c)
	_add_directional_light(view_d)
	await _wait_frames(4)
	var result_c := await _read_effect(capture_c)
	var result_d := await _read_effect(capture_d)
	_check(result_c.has_albedo and result_c.has_lighting, "shared request must enable outputs on first view")
	_check(result_d.has_albedo and result_d.has_lighting, "shared request must enable outputs on second view")
	shared_effect.needs_albedo_lighting = false
	await _wait_frames(3)
	result_c = await _read_effect(capture_c)
	result_d = await _read_effect(capture_d)
	_check(not result_c.has_albedo and not result_d.has_albedo, "disabling shared request must free both views")
	# Shared effect cleanup happens in callback; request again then cleanup.
	shared_effect.needs_albedo_lighting = true
	await _wait_frames(2)
	shared_effect.cleanup_requested = true
	await _wait_frames(2)

	# Callback property toggles apply on the next render and remain coherent within a frame.
	var view_e := _create_view()
	_add_quad(view_e, _make_material(SHADER_BASE))
	_add_directional_light(view_e)
	var toggle_effect := _add_effect(view_e, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, { "needs_albedo_lighting": true })
	var observer_effect := _add_effect(view_e, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": false })
	observer_effect.auto_capture = true
	await _wait_frames(3)
	toggle_effect.toggle_lighting_on_callback = true
	toggle_effect.toggle_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE
	toggle_effect.toggle_value = false
	await _wait_frames(1)
	_check(toggle_effect.toggle_count == 1, "callback toggle should run once")
	_check(observer_effect.last_has_albedo, "later callback in same frame must still see coherent enabled state")
	await _wait_frames(2)
	_check(not observer_effect.last_has_albedo, "callback toggle must take effect on the next frame")
	await _destroy_view(view_a)
	await _destroy_view(view_b)
	await _destroy_view(view_c)
	await _destroy_view(view_d)
	await _destroy_view(view_e)


func _test_pre_opaque_and_clear_independence() -> void:
	var view := _create_view()
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.7, 0.3, 0.2) }))
	_add_directional_light(view)
	var pre_effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, { "needs_albedo_lighting": true, "auto_capture": true })
	var post_effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true, "auto_capture": true })
	await _wait_frames(4)
	var center := _center(view)
	_check(pre_effect.compute_error.is_empty() and pre_effect.last_has_albedo and pre_effect.last_has_lighting, "PRE_OPAQUE must observe allocated outputs")
	var pre_result := {
		"size": pre_effect.last_size,
		"albedo_layers": pre_effect.albedo_layers,
		"lighting_layers": pre_effect.lighting_layers,
	}
	var pre_pair := _pixel_pair(pre_result, center.x, center.y)
	_check(_close_color(pre_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(pre_pair[1], Color(0, 0, 0, 0), 1e-4), "PRE_OPAQUE must observe cleared zeros")
	var post_result := {
		"size": post_effect.last_size,
		"albedo_layers": post_effect.albedo_layers,
		"lighting_layers": post_effect.lighting_layers,
	}
	var post_pair := _pixel_pair(post_result, center.x, center.y)
	_check(_close(post_pair[0].a, 1.0) and _close(post_pair[1].a, 1.0), "POST_TRANSPARENT must observe covered opaque outputs")
	await _destroy_view(view)

	# BG_KEEP retains color but must still clear Albedo/Lighting before PRE_OPAQUE.
	var keep_view := _create_view(Vector2i(SIZE, SIZE), { "bg_mode": Environment.BG_KEEP })
	var keep_effect := _add_effect(keep_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var keep_quad := _add_quad(keep_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.2, 0.7) }))
	_add_directional_light(keep_view)
	await _wait_frames(4)
	var keep_center := _center(keep_view)
	var keep_result := await _read_effect(keep_effect)
	var keep_pair := _pixel_pair(keep_result, keep_center.x, keep_center.y)
	_check(_close(keep_pair[0].a, 1.0) and _close(keep_pair[1].a, 1.0), "BG_KEEP opaque region written")
	keep_quad.visible = false
	await _wait_frames(3)
	var keep_cleared := await _read_effect(keep_effect)
	var keep_cleared_pair := _pixel_pair(keep_cleared, keep_center.x, keep_center.y)
	_check(_close_color(keep_cleared_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(keep_cleared_pair[1], Color(0, 0, 0, 0), 1e-4), "BG_KEEP must still clear outputs when geometry disappears")
	await _destroy_view(keep_view)

	var canvas_view := _create_view(Vector2i(SIZE, SIZE), { "bg_mode": Environment.BG_CANVAS })
	var canvas_effect := _add_effect(canvas_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(canvas_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.7, 0.4) }))
	_add_directional_light(canvas_view)
	await _wait_frames(4)
	var canvas_result := await _read_effect(canvas_effect)
	var canvas_center := _center(canvas_view)
	var canvas_pair := _pixel_pair(canvas_result, canvas_center.x, canvas_center.y)
	var canvas_clear := _pixel_pair(canvas_result, 0, 0)
	_check(_close(canvas_pair[0].a, 1.0) and _close(canvas_pair[1].a, 1.0), "BG_CANVAS opaque region written")
	_check(_close_color(canvas_clear[0], Color(0, 0, 0, 0), 1e-4) and _close_color(canvas_clear[1], Color(0, 0, 0, 0), 1e-4), "BG_CANVAS background pixels stay cleared")
	await _destroy_view(canvas_view)


func _test_resize_reconfigure() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.5, 0.3, 0.1) }))
	_add_directional_light(view)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	_check(result.size == Vector2i(64, 64), "initial internal size")
	view.viewport.size = Vector2i(96, 80)
	view.size = Vector2i(96, 80)
	await _wait_frames(4)
	result = await _read_effect(effect)
	_check(result.size == Vector2i(96, 80), "resize must recreate textures at new internal size")
	_check(result.albedo_layers[0].size() == 96 * 80 * 8, "resized readback byte size")
	_check(effect.last_has_albedo and effect.last_has_lighting, "resized view must keep accessors valid")
	await _destroy_view(view)


func _test_unshaded_and_alpha_contract() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view, _make_material(SHADER_UNSHADED, { "albedo": Vector3(0.25, 0.5, 0.75) }))
	_add_directional_light(view)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	var albedo: Color = pair[0]
	var lighting: Color = pair[1]
	_check(_close_color(albedo, Color(0.25, 0.5, 0.75, 1.0), 2e-2), "unshaded fallback albedo should be unfogged display color")
	_check(_close_color(lighting, Color(1.0, 1.0, 1.0, 0.5), 2e-2), "unshaded fallback lighting should be literal 1 with alpha 0.5")
	var un = _unpremultiply(albedo, lighting)
	_check(_close(un[1].r, 1.0) and _close(un[1].g, 1.0) and _close(un[1].b, 1.0), "unpremultiply must recover Lighting RGB")
	_check(_close(un[2], 0.5), "mode ratio Lighting.a / Albedo.a should be 0.5 for fallback")
	var clear_pair := _pixel_pair(result, 0, 0)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(clear_pair[1], Color(0, 0, 0, 0), 1e-4), "clear values must be zero")
	await _destroy_view(view)

	# Unshaded with PREMUL_ALPHA_USED, fog_disabled, and player-facing premultiplied alpha stays opaque.
	var premul_view := _create_view()
	premul_view.environment.fog_enabled = true
	premul_view.environment.fog_light_color = Color(1, 0, 0)
	premul_view.environment.fog_density = 1.0
	var premul_effect := _add_effect(premul_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(premul_view, _make_material(SHADER_UNSHADED_PREMUL_FOG))
	await _wait_frames(4)
	var premul_result := await _read_effect(premul_effect)
	var premul_center := _center(premul_view)
	var premul_pair := _pixel_pair(premul_result, premul_center.x, premul_center.y)
	_check(_close_color(premul_pair[0], Color(0.2, 0.4, 0.6, 1.0), 2e-2), "unshaded premul+fog-disabled fallback must be pre-fog/unpremultiplied")
	_check(_close_color(premul_pair[1], Color(1.0, 1.0, 1.0, 0.5), 2e-2), "unshaded premul fallback lighting contract")
	await _destroy_view(premul_view)

	# Unshaded with PREMUL_ALPHA_USED while fog is enabled still captures pre-fog, unpremultiplied fallback color.
	var fogged_view := _create_view()
	fogged_view.environment.fog_enabled = true
	fogged_view.environment.fog_light_color = Color(1, 0, 0)
	fogged_view.environment.fog_density = 2.0
	var fogged_effect := _add_effect(fogged_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(fogged_view, _make_material(SHADER_UNSHADED_FOGGED))
	await _wait_frames(4)
	var fogged_result := await _read_effect(fogged_effect)
	var fogged_center := _center(fogged_view)
	var fogged_pair := _pixel_pair(fogged_result, fogged_center.x, fogged_center.y)
	_check(_close_color(fogged_pair[0], Color(0.2, 0.4, 0.6, 1.0), 2e-2), "unshaded fogged fallback must be pre-fog/unpremultiplied")
	_check(_close_color(fogged_pair[1], Color(1.0, 1.0, 1.0, 0.5), 2e-2), "unshaded fogged fallback lighting contract")
	await _destroy_view(fogged_view)

	# Unshaded with separate specular requested through a POST_SKY effect.
	var sep_view := _create_view()
	var sep_effect := _add_effect(sep_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var sep_request := _add_effect(sep_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_separate_specular": true })
	_add_quad(sep_view, _make_material(SHADER_UNSHADED, { "albedo": Vector3(0.25, 0.5, 0.75) }))
	_add_directional_light(sep_view)
	await _wait_frames(4)
	var sep_result := await _read_effect(sep_effect)
	var sep_center := _center(sep_view)
	var sep_pair := _pixel_pair(sep_result, sep_center.x, sep_center.y)
	_check(_close_color(sep_pair[0], Color(0.25, 0.5, 0.75, 1.0), 2e-2), "unshaded+separate specular fallback albedo")
	_check(_close_color(sep_pair[1], Color(1.0, 1.0, 1.0, 0.5), 2e-2), "unshaded+separate specular fallback lighting")
	_check(sep_request.callback_count > 0, "POST_SKY separate specular request should run")
	await _destroy_view(sep_view)

	# Split and fallback neighbors keep independent modes.
	var neighbors := _create_view()
	var neighbor_effect := _add_effect(neighbors, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(neighbors, _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.2, 0.2), "specular": 0.0 }), 0.8, Vector3(-0.45, 0, 0))
	_add_quad(neighbors, _make_material(SHADER_UNSHADED, { "albedo": Vector3(0.2, 0.8, 0.2) }), 0.8, Vector3(0.45, 0, 0))
	_add_directional_light(neighbors)
	await _wait_frames(4)
	var neighbor_result := await _read_effect(neighbor_effect)
	var left_pos := _world_to_pixel(neighbors, Vector3(-0.45, 0, 0))
	var right_pos := _world_to_pixel(neighbors, Vector3(0.45, 0, 0))
	var left_pair := _pixel_pair(neighbor_result, left_pos.x, left_pos.y)
	var right_pair := _pixel_pair(neighbor_result, right_pos.x, right_pos.y)
	_check(_close(left_pair[0].a, 1.0) and _close(left_pair[1].a, 1.0), "split neighbor alpha")
	_check(_close(right_pair[0].a, 1.0) and _close(right_pair[1].a, 0.5), "fallback neighbor alpha")
	_check(_close(right_pair[1].r, 1.0) and _close(right_pair[1].g, 1.0) and _close(right_pair[1].b, 1.0), "fallback neighbor lighting rgb")
	await _destroy_view(neighbors)


func _test_emissive_and_custom_light() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var material := _make_material(SHADER_EMISSIVE)
	_add_quad(view, material)
	_add_directional_light(view)
	view.environment.fog_enabled = true
	view.environment.fog_light_color = Color(1, 0, 0)
	view.environment.fog_density = 2.0
	await _wait_frames(4)
	var result := await _read_effect(effect)
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 0.5), "emissive fragment must use fallback alpha mode")
	_check(_close_color(pair[1], Color(1, 1, 1, 0.5), 2e-2), "emissive fallback lighting must be literal 1")
	_check(pair[0].r > 0.5 and pair[0].g > 0.2 and pair[0].b > 0.0, "emissive fallback albedo must include emission")
	# The fog is red but fallback albedo is pre-fog, so it must not collapse to fog color.
	_check(not (pair[0].r > 0.95 and pair[0].g < 0.05 and pair[0].b < 0.05), "emissive fallback albedo must be pre-fog")
	view.environment.fog_enabled = false

	# Emissive texture gradient: half black (split) and half white (fallback).
	var gradient := Image.create(2, 1, false, Image.FORMAT_RGB8)
	gradient.set_pixel(0, 0, Color(0, 0, 0))
	gradient.set_pixel(1, 0, Color(1, 1, 1))
	var gradient_tex := ImageTexture.create_from_image(gradient)
	material = _make_material(SHADER_EMISSION_TEXTURE, { "emission_tex": gradient_tex })
	# Replace the material on the existing quad.
	for child in view.viewport.get_children():
		if child is MeshInstance3D:
			child.material_override = material
	await _wait_frames(4)
	result = await _read_effect(effect)
	var left_pixel := Vector2i(int(view.size.x * 0.25), center.y)
	var right_pixel := Vector2i(int(view.size.x * 0.75), center.y)
	var left_pair := _pixel_pair(result, left_pixel.x, left_pixel.y)
	var right_pair := _pixel_pair(result, right_pixel.x, right_pixel.y)
	_check(_close(left_pair[1].a, 1.0), "zero emission region should stay split")
	_check(_close(right_pair[1].a, 0.5), "textured nonzero emission should fall back per fragment")
	_check(_close_color(right_pair[1], Color(1, 1, 1, 0.5), 2e-2), "textured emissive fallback lighting")
	_check(_close_color(left_pair[0], Color(0.2, 0.3, 0.4, 1.0), 3e-2), "split emission-zero albedo should match material albedo")

	# Custom light() falls back for the whole material shader.
	material = _make_material(SHADER_CUSTOM_LIGHT)
	for child in view.viewport.get_children():
		if child is MeshInstance3D:
			child.material_override = material
	await _wait_frames(4)
	result = await _read_effect(effect)
	pair = _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 0.5), "custom light() must use fallback mode")
	_check(_close_color(pair[1], Color(1, 1, 1, 0.5), 2e-2), "custom light() fallback lighting rgb")
	_check(pair[0].r > 0.2, "custom light fallback albedo should be display color, not empty")
	await _destroy_view(view)

	# Decal emission flips only fragments covered by the decal to fallback mode.
	var decal_view := _create_view()
	var decal_effect := _add_effect(decal_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(decal_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.5, 0.4, 0.3), "specular": 0.0 }))
	_add_directional_light(decal_view)
	var emission_image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	emission_image.fill(Color(1, 1, 1))
	var emission_tex := ImageTexture.create_from_image(emission_image)
	var decal := Decal.new()
	decal.size = Vector3(1.0, 2.0, 1.0)
	decal.texture_emission = emission_tex
	decal.emission_energy = 2.0
	decal.albedo_mix = 0.0
	decal.position = Vector3(0, 0, 0.5)
	decal.rotation_degrees = Vector3(90, 0, 0)
	decal_view.viewport.add_child(decal)
	await _wait_frames(5)
	var decal_result := await _read_effect(decal_effect)
	var decal_center := _center(decal_view)
	var inside := _pixel_pair(decal_result, decal_center.x, decal_center.y)
	_check(_close(inside[1].a, 0.5), "decal emission should make covered fragments fall back")
	var outside_pos := _world_to_pixel(decal_view, Vector3(0.68, 0.68, 0))
	var outside := _pixel_pair(decal_result, outside_pos.x, outside_pos.y)
	_check(_close(outside[1].a, 1.0), "uncovered neighbor must remain split")
	await _destroy_view(decal_view)


func _test_albedo_swap_invariance() -> void:
	var view := _create_view()
	view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	view.environment.ambient_light_color = Color(0.25, 0.35, 0.5)
	view.environment.ambient_light_energy = 0.6
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var material := _make_material(SHADER_BASE)
	var quad := _add_quad(view, material)
	_add_directional_light(view, 1.1)
	await _wait_frames(4)

	var configs := [
		{ "name": "base metal0 rough1", "shader": SHADER_BASE, "params": { "metallic": 0.0, "roughness": 1.0, "specular": 0.5 } },
		{ "name": "base metal0.3 rough0.5", "shader": SHADER_BASE, "params": { "metallic": 0.3, "roughness": 0.5, "specular": 0.5 } },
		{ "name": "base metal0.8 rough0.05", "shader": SHADER_BASE, "params": { "metallic": 0.8, "roughness": 0.05, "specular": 0.5 } },
		{ "name": "base rough0", "shader": SHADER_BASE, "params": { "metallic": 0.2, "roughness": 0.0, "specular": 0.5 } },
		{ "name": "clearcoat rim", "shader": SHADER_CLEARCOAT_RIM, "params": { "metallic": 0.4, "roughness": 0.3, "specular": 0.5, "clearcoat": 1.0, "rim": 0.8 } },
	]
	for config in configs:
		var params: Dictionary = config.params.duplicate()
		params["albedo"] = Vector3(0.9, 0.15, 0.1)
		material = _make_material(config.shader, params)
		quad.material_override = material
		await _wait_frames(3)
		var result_a := await _read_effect(effect)
		var center := _center(view)
		var pair_a := _pixel_pair(result_a, center.x, center.y)
		_check(_close(pair_a[1].a, 1.0), config.name + ": split mode expected")
		params["albedo"] = Vector3(0.1, 0.35, 0.9)
		material.set_shader_parameter("albedo", Vector3(0.1, 0.35, 0.9))
		await _wait_frames(3)
		var result_b := await _read_effect(effect)
		var pair_b := _pixel_pair(result_b, center.x, center.y)
		_check(not _close_color(pair_a[0], pair_b[0], 0.05, false), config.name + ": Albedo must change with albedo")
		_assert_lighting_invariant(result_a, result_b, config.name)
		var negative := {
			"size": result_a.size,
			"albedo_layers": result_a.albedo_layers.duplicate(true),
			"lighting_layers": result_a.lighting_layers.duplicate(true),
		}
		var neg_lighting: PackedByteArray = negative.lighting_layers[0].duplicate()
		var neg_offset: int = (center.y * result_a.size.x + center.x) * 8
		neg_lighting.encode_half(neg_offset, 2.0)
		neg_lighting.encode_half(neg_offset + 2, 2.0)
		neg_lighting.encode_half(neg_offset + 4, 2.0)
		negative.lighting_layers[0] = neg_lighting
		var neg_check := _lighting_invariant_max_excess(result_a, negative)
		_check(neg_check.size_match and neg_check.checked > 0 and neg_check.max_excess > 0.0, config.name + ": invariant must reject changed white lighting")

	# Shadowed regions must also keep white lighting invariant.
	var shadow_view := _create_view(Vector2i(SIZE, SIZE), { "perspective": true })
	shadow_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	shadow_view.environment.ambient_light_color = Color(0.3, 0.3, 0.3)
	shadow_view.environment.ambient_light_energy = 0.5
	var shadow_effect := _add_effect(shadow_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var shadow_material := _make_material(SHADER_BASE, { "albedo": Vector3(0.9, 0.2, 0.1), "metallic": 0.3, "roughness": 0.5, "specular": 0.5 })
	var shadow_quad := _add_quad(shadow_view, shadow_material, 1.8)
	_add_directional_light(shadow_view, 1.3, Color.WHITE, true)
	var occluder_mesh := BoxMesh.new()
	occluder_mesh.size = Vector3(0.35, 0.35, 0.1)
	_add_mesh(shadow_view, occluder_mesh, _make_material(SHADER_BASE, { "albedo": Vector3(0.4, 0.4, 0.4), "specular": 0.0 }), Vector3(0.15, 0.1, 0.8))
	await _wait_frames(5)
	var shadow_a := await _read_effect(shadow_effect)
	var extremes := _find_luma_extremes(shadow_a)
	_check(extremes.max_luma - extremes.min_luma > 0.2, "shadow test must contain both lit and shadowed pixels")
	shadow_material.set_shader_parameter("albedo", Vector3(0.1, 0.2, 0.95))
	await _wait_frames(4)
	var shadow_b := await _read_effect(shadow_effect)
	_assert_lighting_invariant(shadow_a, shadow_b, "shadowed albedo swap")
	await _destroy_view(view)
	await _destroy_view(shadow_view)


func _test_analytic_lighting() -> void:
	# Pure ambient with AO and no specular/reflection/GI.
	var ambient_view := _create_view()
	ambient_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	ambient_view.environment.ambient_light_color = Color(0.25, 0.5, 0.75)
	ambient_view.environment.ambient_light_energy = 0.8
	var ambient_effect := _add_effect(ambient_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var ambient_material := _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.4, 0.2), "metallic": 0.0, "roughness": 1.0, "specular": 0.0 })
	_add_quad(ambient_view, ambient_material)
	await _wait_frames(4)
	var ambient_result := await _read_effect(ambient_effect)
	var center := _center(ambient_view)
	var pair := _pixel_pair(ambient_result, center.x, center.y)
	var ambient_srgb := _srgb_linear(Color(0.25, 0.5, 0.75))
	var ambient_linear := Color(ambient_srgb.r * 0.8, ambient_srgb.g * 0.8, ambient_srgb.b * 0.8, 1.0)
	_check(_close_color(pair[1], ambient_linear, 4e-2), "analytic ambient white lighting")
	_check(_close_color(pair[0], Color(0.8, 0.4, 0.2, 1.0), 3e-2), "analytic ambient albedo")
	await _destroy_view(ambient_view)

	# AO scales both actual and white ambient while Albedo corresponds to the unmultiplied base color.
	var ao_view := _create_view()
	ao_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	ao_view.environment.ambient_light_color = Color(1, 1, 1)
	ao_view.environment.ambient_light_energy = 0.4
	var ao_shader := """
shader_type spatial;
uniform vec3 albedo = vec3(0.5, 0.25, 0.75);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	AO = 0.5;
	AO_LIGHT_AFFECT = 0.0;
}
"""
	var ao_effect := _add_effect(ao_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(ao_view, _make_material(ao_shader))
	await _wait_frames(4)
	var ao_result := await _read_effect(ao_effect)
	var ao_center := _center(ao_view)
	pair = _pixel_pair(ao_result, ao_center.x, ao_center.y)
	_check(_close_color(pair[1], Color(0.2, 0.2, 0.2, 1.0), 3e-2), "AO should scale white ambient by 0.5")
	_check(_close_color(pair[0], Color(0.5, 0.25, 0.75, 1.0), 3e-2), "AO must not change Albedo")
	await _destroy_view(ao_view)

	# Pure Lambert directional with a shadow: lit = ambient + energy, shadowed = ambient.
	var shadow_view := _create_view(Vector2i(SIZE, SIZE), { "perspective": true })
	shadow_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	shadow_view.environment.ambient_light_color = Color(1, 1, 1)
	shadow_view.environment.ambient_light_energy = 0.2
	var shadow_effect := _add_effect(shadow_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(shadow_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.6, 0.4), "metallic": 0.0, "roughness": 1.0, "specular": 0.0 }), 1.8)
	var shadow_light := _add_directional_light(shadow_view, 0.7, Color.WHITE, true)
	shadow_light.rotation_degrees = Vector3(-30.0, 0.0, 0.0)
	var occluder := BoxMesh.new()
	occluder.size = Vector3(0.45, 0.45, 0.1)
	_add_mesh(shadow_view, occluder, _make_material(SHADER_BASE, { "albedo": Vector3(0.5, 0.5, 0.5), "specular": 0.0 }), Vector3(0.15, 0.1, 0.8))
	await _wait_frames(5)
	var shadow_result := await _read_effect(shadow_effect)
	var extremes := _find_luma_extremes(shadow_result)
	_check(extremes.min_luma < 0.3, "shadow region expected ambient-only lighting (min " + str(extremes.min_luma) + ")")
	_check(extremes.max_luma > 0.7, "lit region expected ambient+Lambert lighting (max " + str(extremes.max_luma) + ")")
	var shadow_pair: Array = extremes.min_pair
	_check(_close_color(shadow_pair[1], Color(0.2, 0.2, 0.2, 1.0), 8e-2), "shadowed white lighting should equal ambient")
	var lit_pair: Array = extremes.max_pair
	var lit_n_dot_l: float = clampf(Vector3(0.0, 0.0, 1.0).dot(shadow_light.global_transform.basis.z), 0.0, 1.0)
	var lit_expected: float = 0.2 + 0.7 * lit_n_dot_l
	_check(_close_color(lit_pair[1], Color(lit_expected, lit_expected, lit_expected, 1.0), 8e-2), "lit Lambert white lighting should equal ambient + energy * NdotL")
	await _destroy_view(shadow_view)


func _test_lighting_paths_smoke() -> void:
	# Area light (LTC).
	var area_view := _create_view()
	var area_effect := _add_effect(area_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var area_material := _make_material(SHADER_BASE, { "albedo": Vector3(0.7, 0.5, 0.3), "metallic": 0.2, "roughness": 0.5, "specular": 0.5 })
	_add_quad(area_view, area_material)
	var area_light := AreaLight3D.new()
	area_light.area_size = Vector2(1.0, 1.0)
	area_light.light_energy = 2.0
	area_light.position = Vector3(0.0, 0.0, 1.2)
	area_view.viewport.add_child(area_light)
	await _wait_frames(5)
	var area_result := await _read_effect(area_effect)
	var area_center := _center(area_view)
	var area_pair := _pixel_pair(area_result, area_center.x, area_center.y)
	_check(_close(area_pair[0].a, 1.0) and _close(area_pair[1].a, 1.0), "area light path must write split outputs")
	_check(_close_color(area_pair[0], Color(0.7, 0.5, 0.3, 1.0), 4e-2), "area light albedo")
	_check(area_pair[1].r + area_pair[1].g + area_pair[1].b > 0.05, "area light white lighting should be nonzero")
	area_material.set_shader_parameter("albedo", Vector3(0.2, 0.35, 0.8))
	await _wait_frames(4)
	var area_swap := await _read_effect(area_effect)
	var area_pair_b := _pixel_pair(area_swap, area_center.x, area_center.y)
	_check(not _close_color(area_pair[0], area_pair_b[0], 0.05, false), "area light Albedo must change with albedo")
	_assert_lighting_invariant(area_result, area_swap, "area LTC")
	await _destroy_view(area_view)

	var cases := [
		{ "name": "vertex lighting", "shader": SHADER_VERTEX_LIGHTING, "params": { "albedo": Vector3(0.5, 0.3, 0.2) } },
		{ "name": "toon", "shader": SHADER_TOON, "params": { "albedo": Vector3(0.4, 0.6, 0.3) } },
		{ "name": "clearcoat and rim", "shader": SHADER_CLEARCOAT_RIM, "params": { "albedo": Vector3(0.2, 0.5, 0.7), "metallic": 0.3, "roughness": 0.4, "clearcoat": 1.0, "rim": 1.0 } },
		{ "name": "SSS and transmittance", "shader": SHADER_SSS, "params": { "albedo": Vector3(0.7, 0.4, 0.4) } },
	]
	for test_case in cases:
		var view := _create_view()
		var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
		var material := _make_material(test_case.shader, test_case.params)
		_add_quad(view, material)
		_add_directional_light(view, 1.0)
		await _wait_frames(4)
		var result := await _read_effect(effect)
		var center := _center(view)
		var pair := _pixel_pair(result, center.x, center.y)
		_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), test_case.name + ": split outputs expected")
		_check(pair[1].r + pair[1].g + pair[1].b > 0.01, test_case.name + ": white lighting must be nonzero")
		var expected_albedo: Vector3 = test_case.params["albedo"]
		_check(_close_color(pair[0], Color(expected_albedo.x, expected_albedo.y, expected_albedo.z, 1.0), 5e-2), test_case.name + ": albedo should match material")
		material.set_shader_parameter("albedo", Vector3(expected_albedo.z, expected_albedo.x, expected_albedo.y))
		await _wait_frames(4)
		var swap_result := await _read_effect(effect)
		var swap_pair := _pixel_pair(swap_result, center.x, center.y)
		_check(not _close_color(pair[0], swap_pair[0], 0.05, false), test_case.name + ": Albedo must change with albedo")
		_assert_lighting_invariant(result, swap_result, test_case.name)
		await _destroy_view(view)

	# SSIL and SSR paths.
	var ss_view := _create_view()
	ss_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	ss_view.environment.ambient_light_color = Color(0.7, 0.7, 0.7)
	ss_view.environment.ambient_light_energy = 0.5
	ss_view.environment.ssil_enabled = true
	ss_view.environment.ssr_enabled = true
	var ss_effect := _add_effect(ss_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(ss_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.4, 0.3), "metallic": 0.6, "roughness": 0.3, "specular": 0.5 }))
	_add_directional_light(ss_view, 0.8)
	await _wait_frames(8)
	var ss_result := await _read_effect(ss_effect)
	var ss_center := _center(ss_view)
	var ss_pair := _pixel_pair(ss_result, ss_center.x, ss_center.y)
	_check(_close(ss_pair[0].a, 1.0) and _close(ss_pair[1].a, 1.0), "SSIL/SSR view must keep split outputs")
	_check(is_finite(ss_pair[1].r) and is_finite(ss_pair[1].g) and is_finite(ss_pair[1].b), "SSIL/SSR white lighting must be finite")
	_check(ss_pair[1].r + ss_pair[1].g + ss_pair[1].b > 0.0, "SSIL/SSR white lighting must be nonzero")
	ss_view.environment.ssil_enabled = false
	ss_view.environment.ssr_enabled = false
	await _wait_frames(6)
	var ss_plain := await _read_effect(ss_effect)
	var ss_plain_pair := _pixel_pair(ss_plain, ss_center.x, ss_center.y)
	_check(_close(ss_plain_pair[0].a, 1.0) and _close(ss_plain_pair[1].a, 1.0), "SSIL/SSR disabled view keeps split outputs")
	_check(is_finite(ss_plain_pair[1].r) and is_finite(ss_plain_pair[1].g) and is_finite(ss_plain_pair[1].b), "SSIL/SSR disabled white lighting must be finite")
	_check(_close_color(ss_plain_pair[0], Color(0.6, 0.4, 0.3, 1.0), 4e-2), "SSIL/SSR toggle must not change Albedo")
	await _destroy_view(ss_view)

	# Reflection probe does not run compositor callbacks for probe faces and keeps main view valid.
	var probe_view := _create_view()
	var probe_effect := _add_effect(probe_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true, "needs_render_object_id": true })
	_add_quad(probe_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.5, 0.4) }))
	_add_directional_light(probe_view)
	await _wait_frames(4)
	var callbacks_before: int = probe_effect.callback_count
	var probe := ReflectionProbe.new()
	probe.size = Vector3(4, 4, 4)
	probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
	probe_view.viewport.add_child(probe)
	await _wait_frames(6)
	var callbacks_during: int = probe_effect.callback_count - callbacks_before
	var probe_result := await _read_effect(probe_effect)
	_check(probe_effect.last_has_albedo and probe_effect.last_has_lighting, "main view must keep albedo/lighting with reflection probe present")
	_check(probe_effect.has_render_object_id and probe_effect.render_object_id_texture.is_valid(), "main view must keep render object ID with reflection probe present")
	_check(callbacks_during >= 5 and callbacks_during <= 8, "probe faces must not invoke compositor callbacks (observed " + str(callbacks_during) + ")")
	_check(probe_result.albedo_layers.size() == 1, "main view single layer")
	await _destroy_view(probe_view)


func _make_uv2_quad_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var positions := [
		Vector3(-0.75, 0.75, 0.0),
		Vector3(0.75, 0.75, 0.0),
		Vector3(0.75, -0.75, 0.0),
		Vector3(-0.75, -0.75, 0.0),
	]
	for p in positions:
		var uv := Vector2((p.x + 0.75) / 1.5, (0.75 - p.y) / 1.5)
		st.set_normal(Vector3(0, 0, 1))
		st.set_uv(uv)
		st.set_uv2(uv)
		st.add_vertex(p)
	st.add_index(0)
	st.add_index(1)
	st.add_index(2)
	st.add_index(0)
	st.add_index(2)
	st.add_index(3)
	return st.commit()


func _test_lightmap_fake_specular() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var material := _make_material(SHADER_CLEARCOAT_RIM, {
		"albedo": Vector3(0.8, 0.4, 0.2),
		"metallic": 0.3,
		"roughness": 0.4,
		"specular": 0.5,
		"clearcoat": 1.0,
		"rim": 1.0,
	})
	var quad := MeshInstance3D.new()
	quad.name = "Quad"
	quad.mesh = _make_uv2_quad_mesh()
	quad.material_override = material
	view.viewport.add_child(quad)

	var sh_images: Array[Image] = []
	var layer_colors := [
		Color(0.25, 0.25, 0.25, 1.0),
		Color(0.5, 0.5, 0.5, 1.0),
		Color(0.75, 0.75, 0.75, 1.0),
		Color(0.5, 0.5, 0.5, 1.0),
	]
	for c in layer_colors:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBAF)
		img.fill(c)
		sh_images.append(img)
	var atlas := Texture2DArray.new()
	var atlas_err := atlas.create_from_images(sh_images)
	_check(atlas_err == OK, "fake SH lightmap atlas creation")
	var data := LightmapGIData.new()
	data.set_lightmap_textures([atlas])
	data.set_uses_spherical_harmonics(true)
	data.set("_uses_packed_directional", true)
	data.add_user(NodePath("../Quad"), Rect2(0, 0, 1, 1), 0, -1)
	var gi := LightmapGI.new()
	gi.name = "LightmapGI"
	gi.directional = true
	gi.specular_intensity = 2.0
	gi.light_data = data
	view.viewport.add_child(gi)
	await _wait_frames(6)
	var result := await _read_effect(effect)
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "lightmap fake specular split alpha")
	_check(_close_color(pair[0], Color(0.8, 0.4, 0.2, 1.0), 5e-2), "lightmap fake specular albedo")
	var lit_lighting: Color = pair[1]
	_check(lit_lighting.r + lit_lighting.g + lit_lighting.b > 0.05, "lightmap fake specular white lighting nonzero")

	gi.specular_intensity = 0.0
	await _wait_frames(5)
	result = await _read_effect(effect)
	pair = _pixel_pair(result, center.x, center.y)
	var non_spec_lighting: Color = pair[1]
	_check(not _close_color(lit_lighting, non_spec_lighting, 1e-3, false), "lightmap specular intensity should affect split white lighting")
	_check(_close_color(pair[0], Color(0.8, 0.4, 0.2, 1.0), 5e-2), "lightmap specular toggle must not change albedo")
	await _destroy_view(view)


func _test_fog_and_premul_separation() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view, _make_material(SHADER_PREMUL_LIT))
	_add_directional_light(view, 1.0)
	await _wait_frames(4)
	var base_result := await _read_effect(effect)
	var center := _center(view)
	var base_pair := _pixel_pair(base_result, center.x, center.y)
	_check(_close_color(base_pair[0], Color(0.2, 0.4, 0.6, 1.0), 3e-2), "premultiplied lit albedo must be unpremultiplied")
	_check(_close(base_pair[1].a, 1.0), "premultiplied lit remains split")

	view.environment.fog_enabled = true
	view.environment.fog_light_color = Color(1, 0, 0)
	view.environment.fog_density = 1.0
	await _wait_frames(4)
	var fog_result := await _read_effect(effect)
	var fog_pair := _pixel_pair(fog_result, center.x, center.y)
	_check(_close_color(fog_pair[0], base_pair[0], 3e-2), "Albedo must be pre-fog")
	_check(_close_color(fog_pair[1], base_pair[1], 5e-2), "Lighting must be pre-fog")
	await _destroy_view(view)


func _test_color_preserved_and_depth_prepass() -> void:
	# Compare final color with AL off and on, including a depth-prepass case (SSAO+SSR).
	var color_images: Array[Image] = []
	for request_on in [false, true]:
		var view := _create_view()
		var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": request_on })
		var material := _make_material(SHADER_BASE, { "albedo": Vector3(0.65, 0.35, 0.2), "metallic": 0.2, "roughness": 0.5, "specular": 0.5 })
		_add_quad(view, material, 1.5)
		_add_directional_light(view, 1.1, Color(1.0, 0.95, 0.9), true)
		view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		view.environment.ambient_light_color = Color(0.3, 0.35, 0.4)
		view.environment.ambient_light_energy = 0.5
		view.environment.ssao_enabled = true
		view.environment.ssr_enabled = true
		await _wait_frames(6)
		if request_on:
			var result := await _read_effect(effect)
			_check(result.has_albedo and result.has_lighting, "AL active during color comparison")
			var pair := _pixel_pair(result, _center(view).x, _center(view).y)
			_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "AL outputs active during depth prepass comparison")
		color_images.append(await _capture_color(view))
		await _destroy_view(view)
	var diff := _images_close(color_images[0], color_images[1], 4.0 / 255.0)
	_check(diff.size_match, "color comparison image sizes match")
	_check(diff.max <= 4.0 / 255.0, "existing color output must stay unchanged (max diff " + str(diff.max) + ")")


func _test_transparent_and_debug_overdraw() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var opaque_material := _make_material(SHADER_BASE, { "albedo": Vector3(0.8, 0.3, 0.2), "specular": 0.0 })
	_add_quad(view, opaque_material, 1.3, Vector3(-0.2, 0, 0))
	var transparent_material := _make_material(SHADER_TRANSPARENT, { "albedo": Vector3(0.1, 0.9, 0.1) })
	_add_quad(view, transparent_material, 1.0, Vector3(0.5, 0, 0.5))
	_add_directional_light(view, 0.8)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	var opaque_only := _world_to_pixel(view, Vector3(-0.5, 0.0, 0.0))
	var overlap := _world_to_pixel(view, Vector3(0.25, 0.0, 0.0))
	var transparent_only := _world_to_pixel(view, Vector3(0.85, 0.0, 0.0))
	var opaque_pair := _pixel_pair(result, opaque_only.x, opaque_only.y)
	var overlap_pair := _pixel_pair(result, overlap.x, overlap.y)
	var transparent_pair := _pixel_pair(result, transparent_only.x, transparent_only.y)
	_check(_close(opaque_pair[0].a, 1.0) and _close(opaque_pair[1].a, 1.0), "opaque region written")
	_check(_close_color(overlap_pair[0], opaque_pair[0], 4e-2), "transparent must not overwrite opaque Albedo")
	_check(_close_color(overlap_pair[1], opaque_pair[1], 4e-2), "transparent must not overwrite opaque Lighting")
	_check(_close_color(transparent_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(transparent_pair[1], Color(0, 0, 0, 0), 1e-4), "transparent-only pixels must remain cleared")
	var color_image := await _capture_color(view)
	var overlap_color := _image_pixel(color_image, overlap)
	var opaque_color := _image_pixel(color_image, opaque_only)
	_check(not _close_color(overlap_color, opaque_color, 0.02, false), "color output should include transparent layer")

	# Overdraw debug mode forces all surfaces into the transparent list; attachments remain cleared.
	view.viewport.debug_draw = Viewport.DEBUG_DRAW_OVERDRAW
	await _wait_frames(4)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "overdraw debug keeps textures allocated/accessors true")
	var debug_center := _center(view)
	var debug_pair := _pixel_pair(result, debug_center.x, debug_center.y)
	_check(_close_color(debug_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(debug_pair[1], Color(0, 0, 0, 0), 1e-4), "overdraw debug leaves attachments cleared without errors")
	view.viewport.debug_draw = Viewport.DEBUG_DRAW_DISABLED
	await _wait_frames(3)
	await _destroy_view(view)


func _test_msaa_and_stages() -> void:
	var msaa_modes := [
		{ "name": "2x", "mode": Viewport.MSAA_2X, "expected": 2 },
		{ "name": "4x", "mode": Viewport.MSAA_4X, "expected": 4 },
	]
	for msaa_case in msaa_modes:
		var view := _create_view(Vector2i(SIZE, SIZE), { "msaa": msaa_case.mode })
		var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
		_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.4, 0.6, 0.8), "specular": 0.0 }))
		_add_directional_light(view, 1.0)
		await _wait_frames(4)
		var result := await _read_effect(effect)
		_check(result.has_albedo and result.has_lighting, msaa_case.name + ": outputs present")
		if result.msaa != msaa_case.mode and _is_software_renderer():
			_skip(msaa_case.name + " MSAA not supported by software renderer (applied mode " + str(result.msaa) + ")")
			await _destroy_view(view)
			continue
		_check(result.msaa == msaa_case.mode, msaa_case.name + ": requested MSAA mode applied (" + str(result.msaa) + ")")
		var center := _center(view)
		var pair := _pixel_pair(result, center.x, center.y)
		_check(_close_color(pair[0], Color(0.4, 0.6, 0.8, 1.0), 3e-2), msaa_case.name + ": resolved center albedo")
		_check(_close(pair[1].a, 1.0) and _close(pair[0].a, 1.0), msaa_case.name + ": split alpha")
		await _destroy_view(view)

		# Fallback MSAA edge coverage: Lighting.a = 0.5 * Albedo.a.
		var edge_view := _create_view(Vector2i(SIZE, SIZE), { "msaa": msaa_case.mode })
		var edge_effect := _add_effect(edge_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
		_add_quad(edge_view, _make_material(SHADER_UNSHADED, { "albedo": Vector3(0.2, 0.4, 0.6) }), 1.111, Vector3(0.0, 0.0, 0.0), Vector3(0, 0, 17.0))
		await _wait_frames(4)
		var edge_result := await _read_effect(edge_effect)
		var partial_found := false
		var fallback_alpha_ok := true
		var fallback_rgb_ok := true
		for y in SIZE:
			for x in SIZE:
				var edge_pair := _pixel_pair(edge_result, x, y)
				var ea: Color = edge_pair[0]
				var el: Color = edge_pair[1]
				if ea.a > 0.05 and ea.a < 0.95:
					partial_found = true
					if not _close(el.a, 0.5 * ea.a, 0.08):
						fallback_alpha_ok = false
					if ea.a > 0.25:
						var unpre_albedo := Color(ea.r / ea.a, ea.g / ea.a, ea.b / ea.a, 1.0)
						var unpre_light := Color(el.r / ea.a, el.g / ea.a, el.b / ea.a, 1.0)
						if not _close_color(unpre_albedo, Color(0.2, 0.4, 0.6), 0.1, false):
							fallback_rgb_ok = false
						if not _close_color(unpre_light, Color(1.0, 1.0, 1.0), 0.1, false):
							fallback_rgb_ok = false
		_check(partial_found, msaa_case.name + ": rotated fallback quad must produce MSAA edge coverage")
		_check(fallback_alpha_ok, msaa_case.name + ": fallback MSAA edge Lighting.a must equal 0.5 * Albedo.a")
		_check(fallback_rgb_ok, msaa_case.name + ": fallback MSAA edge RGB must scale with Albedo.a coverage")
		await _destroy_view(edge_view)

		# Split MSAA edge coverage: both alphas equal coverage.
		var split_edge_view := _create_view(Vector2i(SIZE, SIZE), { "msaa": msaa_case.mode })
		var split_edge_effect := _add_effect(split_edge_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
		_add_quad(split_edge_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.5, 0.7), "specular": 0.0 }), 1.111, Vector3(0.0, 0.0, 0.0), Vector3(0, 0, 17.0))
		_add_directional_light(split_edge_view, 1.0)
		await _wait_frames(4)
		var split_edge_result := await _read_effect(split_edge_effect)
		var split_edge_center := _center(split_edge_view)
		var split_center_pair := _pixel_pair(split_edge_result, split_edge_center.x, split_edge_center.y)
		partial_found = false
		var split_alpha_ok := true
		var split_rgb_ok := true
		for y in SIZE:
			for x in SIZE:
				var edge_pair := _pixel_pair(split_edge_result, x, y)
				var ea: Color = edge_pair[0]
				var el: Color = edge_pair[1]
				if ea.a > 0.05 and ea.a < 0.95:
					partial_found = true
					if not _close(el.a, ea.a, 0.08):
						split_alpha_ok = false
					if ea.a > 0.25:
						var unpre_albedo := Color(ea.r / ea.a, ea.g / ea.a, ea.b / ea.a, 1.0)
						var unpre_light := Color(el.r / ea.a, el.g / ea.a, el.b / ea.a, 1.0)
						if not _close_color(unpre_albedo, Color(0.3, 0.5, 0.7), 0.1, false):
							split_rgb_ok = false
						if not _close_color(unpre_light, split_center_pair[1], 0.12, false):
							split_rgb_ok = false
		_check(partial_found, msaa_case.name + ": rotated split quad must produce MSAA edge coverage")
		_check(split_alpha_ok, msaa_case.name + ": split MSAA edge Lighting.a must equal Albedo.a")
		_check(split_rgb_ok, msaa_case.name + ": split MSAA edge RGB must scale with Albedo.a coverage")
		await _destroy_view(split_edge_view)

	# Mixed split/fallback MSAA edge: mode ratio is weighted average between 0.5 and 1.
	var mixed_view := _create_view(Vector2i(SIZE, SIZE), { "msaa": Viewport.MSAA_4X })
	var mixed_effect := _add_effect(mixed_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	var split_mat := _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.2, 0.1), "specular": 0.0 })
	var fallback_mat := _make_material(SHADER_SPLIT_FALLBACK_EDGE, { "albedo": Vector3(0.1, 0.2, 0.6), "emissive": true })
	_add_quad(mixed_view, split_mat, 1.1, Vector3(-0.251, 0.0, 0.0))
	_add_quad(mixed_view, fallback_mat, 1.1, Vector3(0.251, 0.0, 0.0))
	_add_directional_light(mixed_view, 1.0)
	await _wait_frames(4)
	var mixed_result := await _read_effect(mixed_effect)
	if mixed_result.msaa != Viewport.MSAA_4X and _is_software_renderer():
		_skip("4x MSAA not supported; skipping mixed split/fallback MSAA edge")
	else:
		_check(mixed_result.msaa == Viewport.MSAA_4X, "mixed split/fallback view must apply 4x MSAA")
		var covered := 0
		var mixed_found := false
		var mixed_ratio_ok := true
		for y in SIZE:
			for x in SIZE:
				var mp := _pixel_pair(mixed_result, x, y)
				var ma: Color = mp[0]
				var ml: Color = mp[1]
				if ma.a <= 0.05:
					continue
				covered += 1
				var ratio := ml.a / ma.a
				if ratio < 0.45 or ratio > 1.05:
					mixed_ratio_ok = false
				if ratio > 0.55 and ratio < 0.95:
					mixed_found = true
		_check(covered > 0, "mixed split/fallback MSAA must produce covered pixels")
		_check(mixed_found, "mixed split/fallback MSAA boundary should produce intermediate mode alpha")
		_check(mixed_ratio_ok, "all covered MSAA pixels must have mode ratio between fallback 0.5 and split 1.0")
	await _destroy_view(mixed_view)

	await _run_stage_stability(Viewport.MSAA_DISABLED, "non-MSAA")
	await _run_stage_stability(Viewport.MSAA_4X, "4x MSAA")


func _run_stage_stability(msaa_mode: Viewport.MSAA, label: String) -> void:
	var stage_view := _create_view(Vector2i(SIZE, SIZE), { "msaa": msaa_mode })
	_add_quad(stage_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.55, 0.45, 0.35), "specular": 0.0 }))
	_add_directional_light(stage_view, 1.0)
	var stage_effects: Array[CompositorEffect] = []
	for callback_type in [
		CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE,
		CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY,
		CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT,
		CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT,
	]:
		stage_effects.append(_add_effect(stage_view, callback_type, { "needs_albedo_lighting": true, "auto_capture": true }))
	await _wait_frames(5)
	if msaa_mode != Viewport.MSAA_DISABLED and stage_effects[0].last_msaa != msaa_mode:
		if _is_software_renderer():
			_skip(label + " not supported; skipping stage stability")
			await _destroy_view(stage_view)
			return
		_check(false, label + ": requested MSAA mode applied")
	var stage_center := _center(stage_view)
	var reference: Array = []
	for i in stage_effects.size():
		var eff: CompositorEffect = stage_effects[i]
		_check(eff.compute_error.is_empty(), label + " stage effect compute error")
		_check(eff.last_has_albedo and eff.last_has_lighting, label + " stage effect capture valid")
		var result := {
			"has_albedo": eff.last_has_albedo,
			"has_lighting": eff.last_has_lighting,
			"size": eff.last_size,
			"view_count": eff.last_view_count,
			"msaa": eff.last_msaa,
			"albedo_layers": eff.albedo_layers,
			"lighting_layers": eff.lighting_layers,
		}
		var stage_pair := _pixel_pair(result, stage_center.x, stage_center.y)
		if i == 0:
			reference = stage_pair
		else:
			_check(_close_color(stage_pair[0], reference[0], 4e-2), label + " stage " + str(i) + " Albedo stable")
			_check(_close_color(stage_pair[1], reference[1], 4e-2), label + " stage " + str(i) + " Lighting stable")
	await _destroy_view(stage_view)


func _enable_multiview(view: Dictionary) -> void:
	var vp_rid: RID = view.viewport.get_viewport_rid()
	var camera_rid: RID = view.camera.get_camera_rid()
	var projection: Projection = view.camera.get_camera_projection()
	RenderingServer.viewport_set_size(vp_rid, view.size.x, view.size.y, 2)
	RenderingServer.camera_set_xr_projections(camera_rid, [projection, projection], [Transform3D(), Transform3D()])


func _test_multiview_and_combined_outputs() -> void:
	if _supports_multiview():
		var view := _create_view(Vector2i(SIZE, SIZE), { "perspective": true })
		var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true, "needs_render_object_id": true })
		_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.3, 0.2), "specular": 0.0 }))
		_add_directional_light(view, 1.0)
		await _wait_frames(4)
		_enable_multiview(view)
		await _wait_frames(6)
		var result := await _read_effect(effect)
		_check(result.view_count == 2, "multiview viewport must report two views")
		_check(result.has_albedo and result.has_lighting, "multiview must expose albedo/lighting")
		_check(effect.has_render_object_id and effect.render_object_id_texture.is_valid(), "combined ROID+AL multiview must expose both textures")
		_check(result.albedo_layers.size() == 2 and result.lighting_layers.size() == 2, "multiview must read both layers")
		_check(effect.layer_rid_valid.size() == 2 and effect.layer_rid_valid[0] and effect.layer_rid_valid[1], "multiview layer accessors valid")
		var center := _center(view)
		for layer in 2:
			var pair := _pixel_pair(result, center.x, center.y, layer)
			_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "multiview layer " + str(layer) + " split alpha")
			_check(_close_color(pair[0], Color(0.6, 0.3, 0.2, 1.0), 4e-2), "multiview layer " + str(layer) + " albedo")
			var layer0_pair := _pixel_pair(result, center.x, center.y, 0)
			_check(_close_color(pair[0], layer0_pair[0], 4e-2) and _close_color(pair[1], layer0_pair[1], 4e-2), "multiview layers should match with identical projections")
		await _destroy_view(view)

		# Multiview with MSAA requires per-layer 2D slice resolve.
		var msaa_mv := _create_view(Vector2i(SIZE, SIZE), { "msaa": Viewport.MSAA_4X, "perspective": true })
		var msaa_mv_effect := _add_effect(msaa_mv, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
		_add_quad(msaa_mv, _make_material(SHADER_BASE, { "albedo": Vector3(0.4, 0.5, 0.6), "specular": 0.0 }))
		_add_directional_light(msaa_mv, 1.0)
		await _wait_frames(4)
		_enable_multiview(msaa_mv)
		await _wait_frames(6)
		var msaa_mv_result := await _read_effect(msaa_mv_effect)
		if msaa_mv_result.msaa != Viewport.MSAA_4X and _is_software_renderer():
			_skip("4x MSAA multiview not supported; skipping MSAA multiview checks")
		else:
			_check(msaa_mv_result.view_count == 2 and msaa_mv_result.albedo_layers.size() == 2, "MSAA multiview layers")
			_check(msaa_mv_result.msaa == Viewport.MSAA_4X, "MSAA multiview requested mode applied")
			var msaa_center := _center(msaa_mv)
			for layer in 2:
				var pair := _pixel_pair(msaa_mv_result, msaa_center.x, msaa_center.y, layer)
				_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "MSAA multiview layer " + str(layer) + " alpha")
				_check(_close_color(pair[0], Color(0.4, 0.5, 0.6, 1.0), 4e-2), "MSAA multiview layer " + str(layer) + " albedo")
		await _destroy_view(msaa_mv)
	else:
		_skip("multiview unsupported; skipping multiview output checks")

	# AL and ROID enabled in both orders stay valid.
	var al_first := _create_view()
	var al_first_effect := _add_effect(al_first, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(al_first, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.6, 0.5) }))
	_add_directional_light(al_first)
	await _wait_frames(3)
	al_first_effect.needs_render_object_id = true
	await _wait_frames(3)
	var al_first_result := await _read_effect(al_first_effect)
	_check(al_first_result.has_albedo and al_first_effect.has_render_object_id, "AL then ROID must expose both")
	await _destroy_view(al_first)

	var roid_first := _create_view()
	var roid_first_effect := _add_effect(roid_first, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_render_object_id": true })
	_add_quad(roid_first, _make_material(SHADER_BASE, { "albedo": Vector3(0.5, 0.4, 0.3) }))
	_add_directional_light(roid_first)
	await _wait_frames(3)
	roid_first_effect.needs_albedo_lighting = true
	await _wait_frames(3)
	var roid_first_result := await _read_effect(roid_first_effect)
	_check(roid_first_result.has_albedo and roid_first_effect.has_render_object_id, "ROID then AL must expose both")
	roid_first_effect.needs_albedo_lighting = false
	await _wait_frames(3)
	var roid_only_result := await _read_effect(roid_first_effect)
	_check(not roid_only_result.has_albedo and roid_first_effect.has_render_object_id, "disabling AL must keep ROID active")
	await _destroy_view(roid_first)


func _test_lazy_shader_group_transitions_and_debug_modes() -> void:
	var view := _create_view(Vector2i(SIZE, SIZE), { "perspective": true })
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.7, 0.3, 0.2), "metallic": 0.2, "roughness": 0.5 }))
	_add_directional_light(view, 1.0)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "plain AL request base groups")

	# Enable TAA/motion (advanced + motion variants).
	view.viewport.use_taa = true
	await _wait_frames(5)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "AL after TAA advanced transition")
	view.viewport.use_taa = false

	# Motion vector request + separate specular + lightmap/advanced depth paths.
	effect.needs_motion_vectors = true
	var separate_effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_separate_specular": true })
	await _wait_frames(5)
	result = await _read_effect(effect)
	_check(result.has_albedo and result.has_lighting, "AL after motion/separate specular transitions")
	_check(separate_effect.callback_count > 0, "separate specular effect ran")

	# Advanced multiview transition after AL already enabled.
	if _supports_multiview():
		_enable_multiview(view)
		await _wait_frames(6)
		result = await _read_effect(effect)
		_check(result.view_count == 2 and result.albedo_layers.size() == 2, "AL after multiview transition")
	else:
		_skip("multiview unsupported; skipping AL after multiview transition")
	await _destroy_view(view)

	# SDFGI triggers external enable_advanced_shader_group() cascade.
	var sdfgi_view := _create_view()
	sdfgi_view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sdfgi_view.environment.ambient_light_color = Color(0.5, 0.5, 0.5)
	sdfgi_view.environment.ambient_light_energy = 0.5
	sdfgi_view.environment.sdfgi_enabled = true
	sdfgi_view.environment.sdfgi_min_cell_size = 0.25
	sdfgi_view.environment.sdfgi_cascades = 1
	sdfgi_view.environment.sdfgi_use_occlusion = true
	var sdfgi_effect := _add_effect(sdfgi_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(sdfgi_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.4, 0.6, 0.3) }))
	_add_directional_light(sdfgi_view)
	await _wait_frames(6)
	var sdfgi_result := await _read_effect(sdfgi_effect)
	_check(sdfgi_result.has_albedo and sdfgi_result.has_lighting, "AL survives external SDFGI advanced group cascade")
	await _destroy_view(sdfgi_view)

	# Other debug draw modes must not error or corrupt outputs.
	var debug_view := _create_view()
	var debug_effect := _add_effect(debug_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(debug_view, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.5, 0.7) }))
	_add_directional_light(debug_view)
	await _wait_frames(4)
	for debug_mode in [Viewport.DEBUG_DRAW_UNSHADED, Viewport.DEBUG_DRAW_NORMAL_BUFFER, Viewport.DEBUG_DRAW_WIREFRAME]:
		debug_view.viewport.debug_draw = debug_mode
		await _wait_frames(3)
		var debug_result := await _read_effect(debug_effect)
		_check(debug_result.has_albedo and debug_result.has_lighting, "debug draw " + str(debug_mode) + " keeps accessors")
		_check(debug_effect.compute_error.is_empty(), "debug draw " + str(debug_mode) + " readback")
	debug_view.viewport.debug_draw = Viewport.DEBUG_DRAW_DISABLED
	await _wait_frames(2)
	await _destroy_view(debug_view)




func _test_separate_specular_and_motion_layouts() -> void:
	var view := _create_view()
	view.environment.background_color = Color(0.2, 0.8, 0.3)
	view.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	view.environment.ambient_light_color = Color(0.4, 0.4, 0.4)
	view.environment.ambient_light_energy = 0.4
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_separate_specular": true })
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.6, 0.4, 0.2), "metallic": 0.4, "roughness": 0.4, "specular": 0.5 }))
	_add_directional_light(view, 1.0)
	await _wait_frames(5)
	var result := await _read_effect(effect)
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "lit separate specular must use split outputs")
	_check(_close_color(pair[0], Color(0.6, 0.4, 0.2, 1.0), 4e-2), "lit separate specular albedo")
	_check(pair[1].r + pair[1].g + pair[1].b > 0.1, "lit separate specular lighting")
	var clear_pair := _pixel_pair(result, 0, 0)
	_check(_close_color(clear_pair[0], Color(0, 0, 0, 0), 1e-4) and _close_color(clear_pair[1], Color(0, 0, 0, 0), 1e-4), "non-black background clear must not leak into AL outputs with unused slots")
	await _destroy_view(view)

	if _is_software_renderer():
		_skip("FSR2 motion-pass layout test skipped on software renderer")
		return
	# AL + separate specular + motion pass with an animated surface and FSR2 upscaling.
	var motion_view := _create_view(Vector2i(SIZE * 4, SIZE * 4))
	motion_view.environment.background_color = Color(0.7, 0.2, 0.5)
	motion_view.viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	motion_view.viewport.scaling_3d_scale = 0.5
	var motion_effect := _add_effect(motion_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_effect(motion_view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, { "needs_separate_specular": true })
	var motion_shader := """
shader_type spatial;
uniform vec3 albedo = vec3(0.5, 0.3, 0.7);
void fragment() {
	ALBEDO = albedo;
	ROUGHNESS = 0.6;
	METALLIC = 0.1;
	SPECULAR = 0.5;
}
void vertex() {
	VERTEX.x += sin(TIME * 2.0) * 0.15;
}
"""
	_add_quad(motion_view, _make_material(motion_shader))
	_add_directional_light(motion_view, 1.0)
	await _wait_frames(6)
	var motion_result := await _read_effect(motion_effect)
	_check(motion_result.has_albedo and motion_result.has_lighting, "FSR2 motion pass with AL+separate specular outputs")
	if motion_result.has_albedo and motion_result.size.x > 0:
		var motion_pair := _pixel_pair(motion_result, motion_result.size.x / 2, motion_result.size.y / 2)
		_check(motion_pair[0].a > 0.5 and motion_pair[1].a > 0.5, "FSR2 motion pass pixel coverage")
		var motion_clear := _pixel_pair(motion_result, 0, 0)
		_check(_close_color(motion_clear[0], Color(0, 0, 0, 0), 1e-4) and _close_color(motion_clear[1], Color(0, 0, 0, 0), 1e-4), "FSR2 motion pass clear must not leak background color into AL outputs")
	await _destroy_view(motion_view)


func _is_software_renderer() -> bool:
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	return adapter.contains("llvmpipe") or adapter.contains("swiftshader") or adapter.contains("software")


func _supports_multiview() -> bool:
	var rd := RenderingServer.get_rendering_device()
	# RenderingDevice::SUPPORTS_MULTIVIEW is the first Features enum value; it is not exposed as a script constant.
	return rd != null and rd.has_feature(0)


func _test_msaa_8x_if_supported() -> void:
	var view := _create_view(Vector2i(SIZE, SIZE), { "msaa": Viewport.MSAA_8X })
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, { "needs_albedo_lighting": true })
	_add_quad(view, _make_material(SHADER_BASE, { "albedo": Vector3(0.3, 0.6, 0.9), "specular": 0.0 }))
	_add_directional_light(view, 1.0)
	await _wait_frames(4)
	var result := await _read_effect(effect)
	if result.msaa != Viewport.MSAA_8X:
		_skip("8x MSAA not supported by this device (applied mode " + str(result.msaa) + ")")
		await _destroy_view(view)
		return
	var center := _center(view)
	var pair := _pixel_pair(result, center.x, center.y)
	_check(_close(pair[0].a, 1.0) and _close(pair[1].a, 1.0), "8x MSAA split alpha")
	_check(_close_color(pair[0], Color(0.3, 0.6, 0.9, 1.0), 4e-2), "8x MSAA resolved albedo")
	await _destroy_view(view)


func _run() -> void:
	await _test_request_off_and_lifecycle()
	await _test_independent_and_shared_views_and_callback_toggle()
	await _test_pre_opaque_and_clear_independence()
	await _test_resize_reconfigure()
	await _test_unshaded_and_alpha_contract()
	await _test_emissive_and_custom_light()
	await _test_albedo_swap_invariance()
	await _test_analytic_lighting()
	await _test_lighting_paths_smoke()
	await _test_lightmap_fake_specular()
	await _test_fog_and_premul_separation()
	await _test_color_preserved_and_depth_prepass()
	await _test_transparent_and_debug_overdraw()
	await _test_msaa_and_stages()
	await _test_msaa_8x_if_supported()
	await _test_separate_specular_and_motion_layouts()
	await _test_multiview_and_combined_outputs()
	await _test_lazy_shader_group_transitions_and_debug_modes()
	for view in views.duplicate():
		await _destroy_view(view)
	await _wait_frames(2)
	if failures != 0:
		printerr("Albedo/Lighting MRT test failed with ", failures, " failure(s) and ", skipped, " skip(s).")
		get_tree().quit(1)
	else:
		print("Albedo/Lighting MRT test passed with ", skipped, " skip(s).")
		get_tree().quit(0)
