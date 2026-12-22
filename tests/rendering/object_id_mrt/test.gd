extends Node

const SIZE := 64
const EFFECT_SCRIPT := preload("res://effect.gd")

var failures := 0
var viewport: SubViewport
var environment: Environment
var compositor: Compositor
var effect: CompositorEffect
var mesh: MeshInstance3D


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _wait_frames(count: int = 3) -> void:
	for i in count:
		await get_tree().process_frame


func _readback(current_effect: CompositorEffect) -> PackedByteArray:
	current_effect.readback_requested = true
	var waited := 0
	while current_effect.readback_requested and waited < 30:
		await get_tree().process_frame
		waited += 1
	_check(not current_effect.readback_requested, "readback did not complete")
	await _wait_frames(1)
	return current_effect.last_data


func _pixel(data: PackedByteArray, x: int, y: int, size: Vector2i) -> int:
	if data.is_empty():
		return -1
	var index := (y * size.x + x) * 4
	if index + 4 > data.size():
		return -1
	return data.decode_u32(index)


func _make_effect(callback_type: int, needs_object_id: bool) -> CompositorEffect:
	var new_effect: CompositorEffect = EFFECT_SCRIPT.new()
	new_effect.effect_callback_type = callback_type
	new_effect.needs_render_object_id = needs_object_id
	return new_effect


func _run() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(SIZE, SIZE)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	add_child(viewport)

	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	compositor = Compositor.new()
	effect = _make_effect(CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, false)
	compositor.compositor_effects = [effect]
	world_environment.compositor = compositor
	viewport.add_child(world_environment)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 2)
	viewport.add_child(camera)
	camera.current = true

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-45, 30, 0)
	viewport.add_child(light)

	mesh = MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	viewport.add_child(mesh)

	await _wait_frames(5)

	# Request disabled: no texture exists.
	var data := await _readback(effect)
	_check(not effect.has_texture, "render object ID texture should not exist when not requested")
	_check(data.is_empty(), "render object ID readback should be empty when not requested")

	# Request enabled: texture exists and contains the instance's render object ID.
	effect.needs_render_object_id = true
	await _wait_frames(3)
	data = await _readback(effect)
	var size: Vector2i = effect.last_size
	_check(effect.has_texture, "render object ID texture should exist when requested")
	_check(size == Vector2i(SIZE, SIZE), "render object ID texture size should match viewport")
	_check(data.size() == SIZE * SIZE * 4, "render object ID texture should be R32_UINT")

	var render_id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	_check(render_id != 0, "render object ID should be nonzero")
	_check(RenderingServer.instance_get_object_instance_id_from_render_object_id(render_id) == mesh.get_instance_id(), "render object ID should map back to the ObjectID")
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == render_id, "center pixel should contain the mesh render object ID")
	_check(_pixel(data, 0, 0, size) == 0, "background pixel should be zero")

	# Disabling the request frees the texture and updates the accessors.
	effect.needs_render_object_id = false
	await _wait_frames(3)
	data = await _readback(effect)
	_check(not effect.has_texture, "render object ID texture should be freed when the request is disabled")
	_check(data.is_empty(), "render object ID readback should be empty after the request is disabled")
	effect.needs_render_object_id = true
	await _wait_frames(3)
	data = await _readback(effect)
	_check(effect.has_texture, "render object ID texture should exist again after re-enabling the request")
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == render_id, "re-enabled request should restore the render object ID")

	# Instances sharing an ObjectID share the same render object ID.
	var second_mesh := MeshInstance3D.new()
	second_mesh.mesh = BoxMesh.new()
	second_mesh.visible = false
	viewport.add_child(second_mesh)
	RenderingServer.instance_attach_object_instance_id(second_mesh.get_instance(), mesh.get_instance_id())
	_check(RenderingServer.instance_get_render_object_id(second_mesh.get_instance()) == render_id, "instances sharing an ObjectID should share a render object ID")

	# Preserved color backgrounds still clear the render object ID each frame.
	environment.background_mode = Environment.BG_KEEP
	await _wait_frames(2)
	data = await _readback(effect)
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == render_id, "mesh should write its render object ID with a preserved color background")
	mesh.visible = false
	await _wait_frames(2)
	data = await _readback(effect)
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == 0, "preserved color background should clear stale render object IDs")
	mesh.visible = true
	environment.background_mode = Environment.BG_COLOR
	await _wait_frames(2)

	# MSAA resolves the render object ID attachment.
	viewport.msaa_3d = Viewport.MSAA_2X
	await _wait_frames(3)
	data = await _readback(effect)
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == render_id, "MSAA should resolve the render object ID")

	# MSAA resolves before POST_OPAQUE as well.
	var post_opaque_effect := _make_effect(CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, true)
	compositor.compositor_effects = [post_opaque_effect]
	await _wait_frames(3)
	data = await _readback(post_opaque_effect)
	_check(_pixel(data, SIZE / 2, SIZE / 2, size) == render_id, "MSAA should resolve the render object ID before POST_OPAQUE")
	compositor.compositor_effects = [effect]
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	await _wait_frames(2)

	# PRE_OPAQUE sees a cleared buffer.
	var pre_opaque_effect := _make_effect(CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, true)
	compositor.compositor_effects = [pre_opaque_effect]
	await _wait_frames(3)
	data = await _readback(pre_opaque_effect)
	var all_zero := not data.is_empty()
	for i in range(0, data.size(), 4):
		if data.decode_u32(i) != 0:
			all_zero = false
			break
	_check(all_zero, "PRE_OPAQUE should observe a cleared render object ID buffer")

	if failures == 0:
		print("Object ID MRT test passed.")
		get_tree().quit(0)
	else:
		printerr("Object ID MRT test failed with ", failures, " failure(s).")
		get_tree().quit(1)
