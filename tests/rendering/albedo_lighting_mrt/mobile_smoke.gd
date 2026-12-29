extends Node

const EFFECT_SCRIPT := preload("res://mobile_effect.gd")

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(64, 64)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	add_child(viewport)

	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.2, 0.3, 0.4)
	environment.ambient_light_energy = 0.5

	var effect: CompositorEffect = EFFECT_SCRIPT.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [effect]

	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	world_environment.compositor = compositor
	viewport.add_child(world_environment)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 3)
	viewport.add_child(camera)
	camera.current = true

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-30, 30, 0)
	viewport.add_child(light)

	var standard_mesh := MeshInstance3D.new()
	standard_mesh.mesh = BoxMesh.new()
	standard_mesh.position = Vector3(-0.6, 0, 0)
	var standard_material := StandardMaterial3D.new()
	standard_material.albedo_color = Color(0.8, 0.3, 0.2)
	standard_material.roughness = 0.5
	standard_material.metallic = 0.2
	standard_mesh.material_override = standard_material
	viewport.add_child(standard_mesh)

	var custom_shader := Shader.new()
	custom_shader.code = """
shader_type spatial;
void fragment() {
	ALBEDO = vec3(0.2, 0.7, 0.3);
	ROUGHNESS = 0.6;
	METALLIC = 0.1;
}
void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * 0.5;
}
"""
	var custom_material := ShaderMaterial.new()
	custom_material.shader = custom_shader
	var custom_mesh := MeshInstance3D.new()
	custom_mesh.mesh = BoxMesh.new()
	custom_mesh.position = Vector3(0.6, 0, 0)
	custom_mesh.material_override = custom_material
	viewport.add_child(custom_mesh)

	for i in 8:
		await get_tree().process_frame

	if effect.saw_albedo_lighting:
		printerr("FAIL: Mobile renderer exposed albedo/lighting textures despite ignoring the request.")
		viewport.queue_free()
		await get_tree().process_frame
		get_tree().quit(1)
		return
	if effect.callbacks == 0:
		printerr("FAIL: Mobile compositor callback did not run.")
		viewport.queue_free()
		await get_tree().process_frame
		get_tree().quit(1)
		return
	viewport.queue_free()
	await get_tree().process_frame
	print("Mobile albedo/lighting shader smoke passed.")
	get_tree().quit(0)
