extends Node

const SIZE := 64
const EFFECT_SCRIPT := preload("res://effect.gd")

var failures := 0
var views: Array[Dictionary] = []


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)


func _wait_frames(count: int = 3) -> void:
	for i in count:
		await get_tree().process_frame


func _u32(value: int) -> int:
	return value & 0xFFFFFFFF


func _vec_u32(value: Vector4i) -> Array:
	return [_u32(value.x), _u32(value.y), _u32(value.z), _u32(value.w)]


func _record_u32(data: PackedByteArray, id: int) -> Array:
	var start := id * 16
	if start < 0 or start + 16 > data.size():
		return []
	return [
		data.decode_u32(start),
		data.decode_u32(start + 4),
		data.decode_u32(start + 8),
		data.decode_u32(start + 12),
	]


func _check_record(data: PackedByteArray, id: int, expected: Vector4i, message: String) -> void:
	var record := _record_u32(data, id)
	_check(not record.is_empty(), message + " (record missing)")
	if record.is_empty():
		return
	var want := _vec_u32(expected)
	_check(record[0] == want[0] and record[1] == want[1] and record[2] == want[2] and record[3] == want[3], message + " got " + str(record) + " expected " + str(want))


func _pixel_id(data: PackedByteArray, x: int, y: int, size: Vector2i) -> int:
	if data.is_empty():
		return -1
	var index := (y * size.x + x) * 4
	if index + 4 > data.size():
		return -1
	return data.decode_u32(index)


func _pixel_compute(data: PackedByteArray, x: int, y: int, size: Vector2i) -> Array:
	if data.is_empty():
		return []
	var index := (y * size.x + x) * 16
	if index + 16 > data.size():
		return []
	return [
		data.decode_u32(index),
		data.decode_u32(index + 4),
		data.decode_u32(index + 8),
		data.decode_u32(index + 12),
	]


func _read_all(effect: CompositorEffect) -> Dictionary:
	effect.readback_buffer_requested = true
	effect.readback_id_requested = true
	var waited := 0
	while (effect.readback_buffer_requested or effect.readback_id_requested) and waited < 120:
		await get_tree().process_frame
		waited += 1
	_check(not effect.readback_buffer_requested, "buffer readback did not complete")
	_check(not effect.readback_id_requested, "ID readback did not complete")
	await _wait_frames(1)
	return {
		"buffer": effect.last_buffer,
		"id": effect.last_id_data,
		"compute": effect.readback_compute,
	}


func _verify_compute(effect: CompositorEffect, state: Dictionary) -> void:
	_check(effect.compute_error.is_empty(), "compute shader error: " + effect.compute_error)
	_check(effect.compute_dispatches > 0, "compute shader never dispatched")
	var id_data: PackedByteArray = state.id
	var compute_data: PackedByteArray = state.compute
	var buffer: PackedByteArray = state.buffer
	if id_data.size() != SIZE * SIZE * 4:
		_check(false, "ID texture readback size mismatch")
		return
	if compute_data.size() != SIZE * SIZE * 16:
		_check(false, "compute output size mismatch")
		return
	if buffer.is_empty():
		_check(false, "buffer readback empty during compute verification")
		return
	var mismatches := 0
	var nonzero := 0
	for y in SIZE:
		for x in SIZE:
			var id := id_data.decode_u32((y * SIZE + x) * 4)
			if id != 0:
				nonzero += 1
			var record := _record_u32(buffer, id)
			var out := _pixel_compute(compute_data, x, y, Vector2i(SIZE, SIZE))
			if record.is_empty() or out.is_empty() or record != out:
				mismatches += 1
	_check(nonzero > 0, "expected at least one nonzero render object ID pixel")
	_check(mismatches == 0, "compute lookup mismatched buffer records at " + str(mismatches) + " pixels")


func _make_effect(needs_buffers: bool, compute: bool) -> CompositorEffect:
	var effect: CompositorEffect = EFFECT_SCRIPT.new()
	effect.effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	effect.needs_surface_buffers = needs_buffers
	effect.compute_enabled = compute
	return effect


func _create_view() -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(SIZE, SIZE)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	add_child(viewport)

	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK

	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	var compositor := Compositor.new()
	world_environment.compositor = compositor
	viewport.add_child(world_environment)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 3)
	viewport.add_child(camera)
	camera.current = true

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-45, 30, 0)
	viewport.add_child(light)

	var view := {
		"viewport": viewport,
		"environment": environment,
		"compositor": compositor,
		"effects": [],
	}
	views.append(view)
	return view


func _add_effect(view: Dictionary, needs_buffers: bool, compute: bool) -> CompositorEffect:
	var effect := _make_effect(needs_buffers, compute)
	view.effects.append(effect)
	view.compositor.compositor_effects = view.effects
	return effect


func _add_mesh(view: Dictionary, position: Vector3 = Vector3.ZERO, box_size: float = 1.0) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(box_size, box_size, box_size)
	mesh_instance.mesh = box
	mesh_instance.position = position
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _destroy_view(view: Dictionary) -> void:
	for effect in view.effects:
		effect.cleanup_requested = true
	await _wait_frames(2)
	view.viewport.queue_free()
	views.erase(view)
	await _wait_frames(1)


func _run() -> void:
	var view := _create_view()
	var effect := _add_effect(view, true, true)
	var mesh := _add_mesh(view)
	var never_set_mesh := _add_mesh(view, Vector3(1.5, 0, 0), 0.8)
	await _wait_frames(4)

	var state := await _read_all(effect)
	_check(effect.has_id_texture, "surface buffer request must expose the ID texture")
	_check(effect.has_data_buffer, "surface buffer request must expose the data buffer")
	_check(effect.record_count > 0, "record count must be nonzero when requested")
	_check((effect.record_count & (effect.record_count - 1)) == 0, "record count must be a power of two")
	_check(effect.data_buffer.is_valid(), "data buffer RID must be valid")
	var render_id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	var never_set_id := RenderingServer.instance_get_render_object_id(never_set_mesh.get_instance())
	_check(render_id != 0 and never_set_id != 0 and render_id != never_set_id, "active meshes must have distinct nonzero IDs")
	_check(effect.record_count >= maxi(render_id, never_set_id) + 1, "record count must cover max live ID + 1")
	_check(effect.last_buffer.size() == effect.record_count * 16, "buffer readback size must match record count")
	_check_record(effect.last_buffer, 0, Vector4i(), "record 0 must be zero")
	_check_record(effect.last_buffer, render_id, Vector4i(), "never-set active record must be zero")
	_check_record(effect.last_buffer, never_set_id, Vector4i(), "never-set visible active record must be zero")
	_check(_pixel_id(state.id, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == render_id, "center pixel must contain the mesh ID")
	_verify_compute(effect, state)

	# Property writes are uploaded and visible through buffer readback and compute lookups.
	mesh.render_object_data = Vector4i(7, 8, 9, 10)
	await _wait_frames(2)
	_check(mesh.get_render_object_data() == Vector4i(7, 8, 9, 10), "node property getter must return assigned value")
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(7, 8, 9, 10), "group record must match property assignment")
	state = await _read_all(effect)
	_check_record(state.buffer, render_id, Vector4i(7, 8, 9, 10), "property write must reach the GPU buffer")
	_verify_compute(effect, state)
	_check(_pixel_compute(state.compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == _vec_u32(Vector4i(7, 8, 9, 10)), "compute lookup must return the mesh record")

	# Direct RenderingServer writes update the shared record and are authoritative.
	RenderingServer.instance_set_render_object_data(mesh.get_instance(), Vector4i(11, 12, 13, 14))
	await _wait_frames(2)
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(11, 12, 13, 14), "direct setter must update the group record")
	state = await _read_all(effect)
	_check_record(state.buffer, render_id, Vector4i(11, 12, 13, 14), "direct setter must reach the GPU buffer")
	_verify_compute(effect, state)

	# Instances sharing an ObjectID share one ID and one data record.
	RenderingServer.instance_attach_object_instance_id(never_set_mesh.get_instance(), mesh.get_instance_id())
	_check(RenderingServer.instance_get_render_object_id(never_set_mesh.get_instance()) == render_id, "instances sharing an ObjectID must share an ID")
	_check(RenderingServer.instance_get_render_object_data(never_set_mesh.get_instance()) == Vector4i(11, 12, 13, 14), "instances sharing an ObjectID must share the data record")

	# Disabling frees the per-view buffers and marks the accessors unavailable.
	effect.needs_surface_buffers = false
	await _wait_frames(3)
	state = await _read_all(effect)
	_check(not effect.has_id_texture, "ID texture must be freed when disabled")
	_check(not effect.has_data_buffer, "data buffer must report unavailable when disabled")
	_check(effect.record_count == 0, "record count must be 0 when disabled")
	_check(not effect.data_buffer.is_valid(), "data buffer RID must be empty when disabled")
	_check(state.buffer.is_empty() and state.id.is_empty(), "readback must be empty when disabled")

	await _destroy_view(view)
	await _wait_frames(2)

	if failures == 0:
		print("Render Object Data test passed.")
		get_tree().quit(0)
	else:
		printerr("Render Object Data test failed with ", failures, " failure(s).")
		get_tree().quit(1)
