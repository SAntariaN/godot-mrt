extends Node

const SIZE := 64
const SAMPLE_MIN := 16
const SAMPLE_MAX := 48
const SAMPLE_STEP := 4
const MAX_LSB := 1.0 / 255.0
const PERSPECTIVE_MIN_SPREAD := 10.0 / 255.0

const SHADER_VIEW := """
shader_type spatial;
render_mode unshaded;
void fragment() {
	ALBEDO = VIEW * 0.5 + 0.5;
}
"""

var failures := 0


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _wait_frames(count: int = 3) -> void:
	for i in count:
		await get_tree().process_frame


func _capture(viewport: SubViewport) -> Image:
	await _wait_frames(3)
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


func _color_distance(a: Color, b: Color) -> float:
	return max(abs(a.r - b.r), max(abs(a.g - b.g), abs(a.b - b.b)))


func _sample_grid(image: Image) -> Array[Color]:
	var colors: Array[Color] = []
	for y in range(SAMPLE_MIN, SAMPLE_MAX + 1, SAMPLE_STEP):
		for x in range(SAMPLE_MIN, SAMPLE_MAX + 1, SAMPLE_STEP):
			colors.append(image.get_pixel(x, y))
	return colors


func _max_spread(colors: Array[Color]) -> float:
	var spread := 0.0
	for i in colors.size():
		for j in range(i + 1, colors.size()):
			spread = max(spread, _color_distance(colors[i], colors[j]))
	return spread


func _set_projection(camera: Camera3D, orthographic: bool) -> void:
	if orthographic:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 2.0
	else:
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		camera.fov = 75.0


func _run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(SIZE, SIZE)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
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
	viewport.add_child(world_environment)

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 0.0, 3.0)
	viewport.add_child(camera)
	camera.current = true

	var quad := QuadMesh.new()
	quad.size = Vector2(1.5, 1.5)
	var shader := Shader.new()
	shader.code = SHADER_VIEW
	var material := ShaderMaterial.new()
	material.shader = shader
	var mesh := MeshInstance3D.new()
	mesh.mesh = quad
	mesh.material_override = material
	viewport.add_child(mesh)

	_set_projection(camera, true)
	var ortho_image := await _capture(viewport)
	var ortho_colors := _sample_grid(ortho_image)
	var ortho_center := ortho_image.get_pixel(SIZE / 2, SIZE / 2)
	_check(ortho_center.b > ortho_center.r and ortho_center.b > 0.5, "orthographic center pixel should show the VIEW shader: " + str(ortho_center))
	_check(abs(ortho_center.r - ortho_center.g) <= MAX_LSB, "orthographic center VIEW should point along +Z: " + str(ortho_center))
	var ortho_spread := _max_spread(ortho_colors)
	_check(ortho_spread <= MAX_LSB, "orthographic VIEW must be constant across the plane, max spread " + str(ortho_spread * 255.0) + " LSB")

	_set_projection(camera, false)
	var perspective_image := await _capture(viewport)
	var perspective_colors := _sample_grid(perspective_image)
	var perspective_spread := _max_spread(perspective_colors)
	_check(perspective_spread >= PERSPECTIVE_MIN_SPREAD, "perspective VIEW must vary across the plane, max spread " + str(perspective_spread * 255.0) + " LSB")

	if failures == 0:
		print("Ortho view vector test passed.")
		get_tree().quit(0)
	else:
		printerr("Ortho view vector test failed with ", failures, " failure(s).")
		get_tree().quit(1)
