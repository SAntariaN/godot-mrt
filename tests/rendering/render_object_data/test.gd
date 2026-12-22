extends Node

const SIZE := 64
const EFFECT_SCRIPT := preload("res://effect.gd")
const ERROR_LOGGER := preload("res://error_logger.gd")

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


func _wait_flag(effect: CompositorEffect, property: String) -> bool:
	var waited := 0
	while effect.get(property) and waited < 120:
		await get_tree().process_frame
		waited += 1
	return not effect.get(property)


func _read_buffer(effect: CompositorEffect) -> PackedByteArray:
	effect.readback_buffer_requested = true
	_check(await _wait_flag(effect, "readback_buffer_requested"), "buffer readback did not complete")
	await _wait_frames(1)
	return effect.last_buffer


func _read_id(effect: CompositorEffect) -> PackedByteArray:
	effect.readback_id_requested = true
	_check(await _wait_flag(effect, "readback_id_requested"), "ID readback did not complete")
	await _wait_frames(1)
	return effect.last_id_data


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


func _verify_compute_data(id_data: PackedByteArray, compute_data: PackedByteArray, buffer: PackedByteArray, size: Vector2i = Vector2i(SIZE, SIZE), require_nonzero: bool = true, label: String = "") -> Dictionary:
	var stats := { "zero": 0, "nonzero": 0, "max_id": 0, "checked": 0 }
	if id_data.size() != size.x * size.y * 4:
		_check(false, label + " ID texture readback size mismatch")
		return stats
	if compute_data.size() != size.x * size.y * 16:
		_check(false, label + " compute output size mismatch")
		return stats
	if buffer.is_empty():
		_check(false, label + " buffer readback empty during compute verification")
		return stats
	var mismatches := 0
	for y in size.y:
		for x in size.x:
			var off := (y * size.x + x) * 4
			var id := id_data.decode_u32(off)
			if id == 0:
				stats.zero += 1
			else:
				stats.nonzero += 1
			stats.max_id = maxi(stats.max_id, id)
			var record := _record_u32(buffer, id)
			var out := _pixel_compute(compute_data, x, y, size)
			if record.is_empty() or out.is_empty():
				mismatches += 1
				continue
			stats.checked += 1
			if record[0] != out[0] or record[1] != out[1] or record[2] != out[2] or record[3] != out[3]:
				mismatches += 1
			if id == 0 and (out[0] != 0 or out[1] != 0 or out[2] != 0 or out[3] != 0):
				mismatches += 1
	_check(mismatches == 0, label + " compute lookup mismatched buffer records at " + str(mismatches) + " pixels")
	if require_nonzero:
		_check(stats.nonzero > 0, label + " expected at least one nonzero render object ID pixel")
	return stats


func _verify_compute(effect: CompositorEffect, size: Vector2i = Vector2i(SIZE, SIZE), require_nonzero: bool = true) -> Dictionary:
	_check(effect.compute_error.is_empty(), "compute shader error: " + effect.compute_error)
	_check(effect.compute_dispatches > 0, "compute shader never dispatched")
	return _verify_compute_data(effect.last_id_data, effect.readback_compute, effect.last_buffer, size, require_nonzero)


func _verify_compute_layers(effect: CompositorEffect, size: Vector2i = Vector2i(SIZE, SIZE), require_nonzero: bool = true) -> void:
	_check(effect.compute_error.is_empty(), "compute shader error: " + effect.compute_error)
	_check(effect.compute_dispatches >= 2, "multiview compute shader must dispatch per layer")
	_verify_compute_data(effect.last_layer0, effect.readback_compute_layer0, effect.last_buffer, size, require_nonzero, "multiview layer 0")
	_verify_compute_data(effect.last_layer1, effect.readback_compute_layer1, effect.last_buffer, size, require_nonzero, "multiview layer 1")


func _make_effect(callback_type: int, needs_data: bool = false, needs_id: bool = false, compute: bool = false, manual: bool = false) -> CompositorEffect:
	var effect: CompositorEffect = EFFECT_SCRIPT.new()
	effect.effect_callback_type = callback_type
	effect.needs_render_object_data = needs_data
	effect.needs_render_object_id = needs_id
	effect.compute_enabled = compute
	effect.use_manual_uniform_set = manual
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
		"world_environment": world_environment,
		"compositor": compositor,
		"camera": camera,
		"effects": [],
	}
	views.append(view)
	return view


func _add_effect(view: Dictionary, callback_type: int, needs_data: bool = false, needs_id: bool = false, compute: bool = false, manual: bool = false) -> CompositorEffect:
	var effect := _make_effect(callback_type, needs_data, needs_id, compute, manual)
	view.effects.append(effect)
	view.compositor.compositor_effects = view.effects
	return effect


func _add_mesh(view: Dictionary, position: Vector3 = Vector3.ZERO, transparent: bool = false, box_size: float = 1.0) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(box_size, box_size, box_size)
	mesh_instance.mesh = box
	mesh_instance.position = position
	if transparent:
		mesh_instance.transparency = 0.5
	view.viewport.add_child(mesh_instance)
	return mesh_instance


func _destroy_view(view: Dictionary) -> void:
	for effect in view.effects:
		effect.cleanup_requested = true
	await _wait_frames(2)
	view.viewport.queue_free()
	views.erase(view)
	await _wait_frames(1)


func _first_pixel_with_id(id_data: PackedByteArray, id: int, size: Vector2i = Vector2i(SIZE, SIZE)) -> Vector2i:
	if id_data.is_empty():
		return Vector2i(-1, -1)
	for y in size.y:
		for x in size.x:
			if _pixel_id(id_data, x, y, size) == id:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _any_pixel_with_id(id_data: PackedByteArray, id: int, size: Vector2i = Vector2i(SIZE, SIZE)) -> bool:
	return _first_pixel_with_id(id_data, id, size).x >= 0


func _run() -> void:
	await _test_disabled_requests()
	await _test_data_request_layout_and_setters()
	await _test_growth_and_uniform_sets()
	await _test_callback_stages_msaa_preserved_color()
	await _test_id_only_stages()
	await _test_groups_pending_and_gpu_state()
	await _test_particle_compute_lookup()
	await _test_multi_viewport_and_lifecycle()
	await _test_update_latency()
	await _test_update_latency_multi_viewport()
	await _test_multiview()
	await _test_reflection_probe()
	for view in views.duplicate():
		await _destroy_view(view)
	await _wait_frames(2)

	# Keep the logger registered through shutdown; removing it while the render
	# thread may still emit errors would race with LoggerBind's logger list.
	var engine_errors: Array[String] = _error_logger.get_errors()
	for engine_error in engine_errors:
		printerr("ENGINE ERROR: ", engine_error)
	if failures != 0 or not engine_errors.is_empty():
		printerr("Render Object Data test failed with ", failures, " failure(s) and ", engine_errors.size(), " engine error(s).")
		get_tree().quit(1)
	else:
		print("Render Object Data test passed.")
		get_tree().quit(0)


func _test_disabled_requests() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT)
	var mesh := _add_mesh(view)
	await _wait_frames(5)

	await _read_all(effect)
	_check(not effect.has_data_buffer, "data buffer must not exist when unrequested")
	_check(not effect.has_id_texture, "ID texture must not exist when unrequested")
	_check(effect.record_count == 0, "record count must be 0 when unrequested")
	_check(not effect.data_buffer.is_valid(), "data buffer RID must be empty when unrequested")
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(), "unset render object data must be zero")

	effect.needs_render_object_id = true
	await _wait_frames(3)
	await _read_all(effect)
	_check(effect.has_id_texture, "ID texture must exist with needs_render_object_id")
	_check(not effect.has_data_buffer, "data buffer must stay unavailable with ID-only request")
	_check(effect.record_count == 0, "record count must stay 0 with ID-only request")
	_check(not effect.data_buffer.is_valid(), "data buffer RID must stay empty with ID-only request")

	effect.needs_render_object_data = true
	await _wait_frames(3)
	await _read_all(effect)
	_check(effect.has_id_texture and effect.has_data_buffer, "combined ID and data request must expose both buffers")

	effect.needs_render_object_data = false
	await _wait_frames(3)
	await _read_all(effect)
	_check(effect.has_id_texture, "clearing data request while ID request stays enabled must keep ID texture")
	_check(not effect.has_data_buffer, "clearing data request while ID request stays enabled must hide data buffer")
	_check(effect.record_count == 0, "clearing data request with ID request remaining must report 0 records")
	_check(not effect.data_buffer.is_valid(), "clearing data request with ID request remaining must return empty RID")

	effect.needs_render_object_id = false
	await _wait_frames(3)
	await _read_all(effect)
	_check(not effect.has_id_texture, "ID texture must be freed after disabling ID request")
	_check(not effect.has_data_buffer, "data buffer must remain unavailable after disabling ID request")
	await _destroy_view(view)


func _test_data_request_layout_and_setters() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	var mesh := _add_mesh(view)
	var never_set_mesh := _add_mesh(view, Vector3(1.5, 0, 0), false, 0.8)
	await _wait_frames(4)

	var state := await _read_all(effect)
	_check(effect.has_id_texture, "needs_render_object_data must imply the ID texture")
	_check(effect.has_data_buffer, "data buffer must exist when requested")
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

	# Property forwarding, cached getter divergence, and direct RenderingServer writes.
	mesh.render_object_data = Vector4i(7, 8, 9, 10)
	await _wait_frames(2)
	_check(mesh.get_render_object_data() == Vector4i(7, 8, 9, 10), "node property getter must return assigned value")
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(7, 8, 9, 10), "group record must match property assignment")
	RenderingServer.instance_set_render_object_data(mesh.get_instance(), Vector4i(11, 12, 13, 14))
	await _wait_frames(2)
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(11, 12, 13, 14), "direct setter must update shared record")
	_check(mesh.get_render_object_data() == Vector4i(7, 8, 9, 10), "node property getter must stay node-local after direct setter")
	mesh.render_object_data = Vector4i(15, 16, 17, 18)
	await _wait_frames(2)
	_check(mesh.get_render_object_data() == Vector4i(15, 16, 17, 18), "node property getter must update after assignment")
	_check(RenderingServer.instance_get_render_object_data(mesh.get_instance()) == Vector4i(15, 16, 17, 18), "group record must update after property assignment")

	var buffer := await _read_buffer(effect)
	_check_record(buffer, render_id, Vector4i(15, 16, 17, 18), "buffer must contain assigned record")

	# Bit-pattern layout and compute lookup.
	var bit_pattern := Vector4i(-1, 0x12345678, 0x7FFFFFFF, -2147483648)
	mesh.render_object_data = bit_pattern
	await _wait_frames(2)
	state = await _read_all(effect)
	_check_record(state.buffer, render_id, bit_pattern, "buffer must preserve unsigned 32-bit bit patterns")
	var stats := _verify_compute(effect)
	_check(stats.max_id >= render_id, "compute lookup must observe the active mesh ID")
	var never_set_pixel := _first_pixel_with_id(effect.last_id_data, never_set_id)
	_check(never_set_pixel.x >= 0, "never-set active mesh must appear in the ID texture")
	if never_set_pixel.x >= 0:
		_check(_pixel_compute(effect.last_compute, never_set_pixel.x, never_set_pixel.y, Vector2i(SIZE, SIZE)) == [0, 0, 0, 0], "compute lookup for never-set active group must read zero")
	var center := _pixel_compute(effect.last_compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE))
	_check(not center.is_empty(), "compute center pixel missing")
	if not center.is_empty():
		var want := _vec_u32(bit_pattern)
		_check(center[0] == want[0] and center[1] == want[1] and center[2] == want[2] and center[3] == want[3], "compute shader must read record uvec4 for center pixel")
	var bg := _pixel_compute(effect.last_compute, 0, 0, Vector2i(SIZE, SIZE))
	_check(bg == [0, 0, 0, 0], "background pixel compute must read zero record")

	# Active record zeroing marks dirty and writes zero without releasing the ID.
	RenderingServer.instance_set_render_object_data(mesh.get_instance(), Vector4i())
	await _wait_frames(2)
	buffer = await _read_buffer(effect)
	_check(RenderingServer.instance_get_render_object_id(mesh.get_instance()) == render_id, "zeroing active data must not release the ID")
	_check_record(buffer, render_id, Vector4i(), "zeroing active record must write zero to GPU")

	await _destroy_view(view)


func _test_growth_and_uniform_sets() -> void:
	var view := _create_view()
	var effect_cache := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true, false)
	var effect_manual := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true, true)
	var mesh := _add_mesh(view)
	await _wait_frames(4)
	var mesh_id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	mesh.render_object_data = Vector4i(41, 42, 43, 44)
	await _wait_frames(2)
	await _read_all(effect_cache)
	await _read_all(effect_manual)
	_verify_compute(effect_cache)
	_verify_compute(effect_manual)
	var before_capacity: int = effect_cache.record_count
	var old_rid: RID = effect_cache.data_buffer
	var old_cache_set: RID = effect_cache.cache_set
	var old_manual_set: RID = effect_manual.manual_set
	_check(effect_cache.cache_buffer_changed_count == 0, "cache uniform set should not have changed before growth")
	_check(effect_manual.manual_rebuild_count == 1, "manual uniform set should be built once before growth")

	var raw_mesh := BoxMesh.new()
	var raw_instances: Array[RID] = []
	var expected := { mesh_id: Vector4i(41, 42, 43, 44) }
	var never_set_ids: Array[int] = []
	# Keep C + 1 new live groups so the total live group count exceeds the old
	# capacity and high water must grow regardless of the allocator free list.
	var grow_count := before_capacity + 1
	for i in grow_count:
		var raw := RenderingServer.instance_create()
		RenderingServer.instance_set_base(raw, raw_mesh.get_rid())
		raw_instances.append(raw)
		var id := RenderingServer.instance_get_render_object_id(raw)
		if i == 0:
			var value := Vector4i(51, 52, 53, 54)
			RenderingServer.instance_set_render_object_data(raw, value)
			expected[id] = value
		elif i == grow_count - 1:
			var value := Vector4i(61, 62, 63, 64)
			RenderingServer.instance_set_render_object_data(raw, value)
			expected[id] = value
		else:
			never_set_ids.append(id)
	await _wait_frames(4)
	await _read_all(effect_cache)
	await _read_all(effect_manual)

	var new_rid: RID = effect_cache.data_buffer
	var after_capacity: int = effect_cache.record_count
	_check(after_capacity > before_capacity, "buffer capacity must grow after exceeding the record limit")
	_check(after_capacity >= before_capacity * 2, "grown capacity must at least double")
	_check((after_capacity & (after_capacity - 1)) == 0, "grown capacity must remain a power of two")
	_check(new_rid != old_rid, "capacity growth must expose a new buffer RID")
	_check(effect_manual.data_buffer == new_rid, "all requesting views must observe the same new global buffer RID")
	_check(effect_cache.previous_data_buffer == old_rid, "growth must replace the previous buffer RID")
	_check(effect_cache.buffer_rid_changes >= 1, "growth must be observed as a RID change")
	_check(effect_cache.cache_buffer_changed_count >= 1, "cache consumer must detect the buffer RID change")
	_check(not effect_cache.cache_old_set_valid, "old cache uniform set must be invalid after growth")
	_check(effect_cache.cache_new_set_valid, "new cache uniform set must be valid after growth")
	_check(effect_manual.manual_rebuild_count >= 2, "manual consumer must rebuild its uniform set after growth")
	_check(not effect_manual.manual_old_set_valid, "old manual uniform set must be invalid after growth")
	_check(effect_manual.manual_new_set_valid, "new manual uniform set must be valid after growth")
	_check(effect_cache.compute_error.is_empty(), "cache compute error after growth: " + effect_cache.compute_error)
	_check(effect_manual.compute_error.is_empty(), "manual compute error after growth: " + effect_manual.compute_error)
	_check(effect_cache.computed_buffer_rid == new_rid, "cache compute must dispatch with the new buffer")
	_check(effect_manual.computed_buffer_rid == new_rid, "manual compute must dispatch with the new buffer")
	_check(effect_manual.last_buffer.size() == after_capacity * 16, "grown buffer readback size must match new record count")

	var buffer: PackedByteArray = effect_cache.last_buffer
	for id in expected:
		_check_record(buffer, id, expected[id], "existing/new record must survive growth for ID " + str(id))
	for id in never_set_ids:
		_check_record(buffer, id, Vector4i(), "new unused group slot must be zero for ID " + str(id))
	# Slots beyond the highest active ID up to capacity must also be zero.
	var max_active := 0
	for id in expected:
		max_active = maxi(max_active, id)
	for id in never_set_ids:
		max_active = maxi(max_active, id)
	for id in range(max_active + 1, after_capacity):
		_check_record(buffer, id, Vector4i(), "unused buffer slot must be zero at ID " + str(id))
	_verify_compute(effect_cache)
	_verify_compute(effect_manual)
	# Old cache/manual sets stay dropped/invalidated; no free_rid is issued on them.
	_check(old_cache_set != effect_cache.cache_set, "cache consumer must create a fresh uniform set after growth")
	_check(old_manual_set != effect_manual.manual_set, "manual consumer must create a fresh uniform set after growth")

	# Stable frames after growth keep the same RID and valid sets.
	await _wait_frames(2)
	await _read_all(effect_cache)
	_check(effect_cache.data_buffer == new_rid, "steady-state frames must keep the same buffer RID")
	_check(effect_cache.cache_new_set_valid, "cache uniform set must stay valid on later frames")
	_check(effect_manual.manual_new_set_valid, "manual uniform set must stay valid on later frames")

	for raw in raw_instances:
		RenderingServer.free_rid(raw)
	await _wait_frames(3)
	buffer = await _read_buffer(effect_cache)
	for id in expected:
		if id != mesh_id:
			_check_record(buffer, id, Vector4i(), "released group record must clear to zero for ID " + str(id))
	await _destroy_view(view)


func _test_callback_stages_msaa_preserved_color() -> void:
	var view := _create_view()
	var pre_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, true, false, true)
	var post_opaque_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, true, false, true)
	var post_sky_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, true, false, true)
	var pre_trans_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT, true, false, true)
	var post_trans_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	# Mixed effects in one viewport: ID-only effects coexist with data-only effects.
	var id_only_post_opaque := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, false, true, false)
	var id_only_post_transparent := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, false, true, false)
	var opaque := _add_mesh(view, Vector3.ZERO, false)
	var transparent := _add_mesh(view, Vector3.ZERO, true)
	await _wait_frames(4)
	var opaque_id := RenderingServer.instance_get_render_object_id(opaque.get_instance())
	var transparent_id := RenderingServer.instance_get_render_object_id(transparent.get_instance())
	_check(opaque_id != 0 and transparent_id != 0 and opaque_id != transparent_id, "opaque and transparent groups must have distinct IDs")
	var opaque_value := Vector4i(101, 102, 103, 104)
	var transparent_value := Vector4i(201, 202, 203, 204)
	opaque.render_object_data = opaque_value
	transparent.render_object_data = transparent_value
	await _wait_frames(3)

	# Read every callback stage in one frame.
	var effects := [pre_eff, post_opaque_eff, post_sky_eff, pre_trans_eff, post_trans_eff, id_only_post_opaque, id_only_post_transparent]
	for effect in effects:
		effect.readback_buffer_requested = true
		effect.readback_id_requested = true
	var waited := 0
	while waited < 120:
		var pending := false
		for effect in effects:
			if effect.readback_buffer_requested or effect.readback_id_requested:
				pending = true
		if not pending:
			break
		await get_tree().process_frame
		waited += 1
	await _wait_frames(1)

	_check(_pixel_id(pre_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == 0, "PRE_OPAQUE must see cleared ID texture")
	_check(_pixel_compute(pre_eff.last_compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == [0, 0, 0, 0], "PRE_OPAQUE compute must read zero record")
	_check_record(pre_eff.last_buffer, opaque_id, opaque_value, "PRE_OPAQUE active opaque record must persist")
	_check_record(pre_eff.last_buffer, transparent_id, transparent_value, "PRE_OPAQUE active transparent record must persist")

	for effect in [post_opaque_eff, post_sky_eff, pre_trans_eff]:
		_check(_pixel_id(effect.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == opaque_id, "stage must see opaque ID at center")
		var center := _pixel_compute(effect.last_compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE))
		_check(center == _vec_u32(opaque_value), "stage compute must read opaque data")
		_verify_compute(effect)
	_check(_pixel_id(post_trans_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == transparent_id, "POST_TRANSPARENT must see transparent ID")
	_check(_pixel_compute(post_trans_eff.last_compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == _vec_u32(transparent_value), "POST_TRANSPARENT compute must read transparent data")
	_verify_compute(post_trans_eff)
	_check(not post_trans_eff.needs_render_object_id and post_trans_eff.needs_render_object_data, "POST_TRANSPARENT effect must be data-only")
	_check(id_only_post_opaque.needs_render_object_id and not id_only_post_opaque.needs_render_object_data, "mixed effect must be ID-only")
	_check(id_only_post_opaque.has_id_texture and id_only_post_opaque.has_data_buffer, "mixed ID-only effect must share the viewport data request")
	_check(_pixel_id(id_only_post_opaque.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == opaque_id, "mixed ID-only POST_OPAQUE effect must see opaque ID")
	_check(id_only_post_transparent.needs_render_object_id and not id_only_post_transparent.needs_render_object_data, "mixed POST_TRANSPARENT effect must be ID-only")
	_check(_pixel_id(id_only_post_transparent.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == transparent_id, "mixed ID-only POST_TRANSPARENT effect must see transparent ID")

	# Preserved color clears IDs while active records persist.
	view.environment.background_mode = Environment.BG_KEEP
	opaque.visible = false
	transparent.visible = false
	await _wait_frames(3)
	var state := await _read_all(post_trans_eff)
	_check(_pixel_id(state.id, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == 0, "preserved color must clear IDs")
	_check(_pixel_compute(state.compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == [0, 0, 0, 0], "preserved color background must read zero record")
	_check_record(state.buffer, opaque_id, opaque_value, "preserved color must keep active opaque record")
	_check_record(state.buffer, transparent_id, transparent_value, "preserved color must keep active transparent record")
	view.environment.background_mode = Environment.BG_COLOR
	opaque.visible = true
	transparent.visible = true
	await _wait_frames(3)

	# MSAA resolve with data-only effects at POST_OPAQUE and POST_TRANSPARENT.
	opaque.rotation_degrees = Vector3(0, 20, 25)
	transparent.rotation_degrees = Vector3(0, 20, 25)
	view.viewport.msaa_3d = Viewport.MSAA_2X
	await _wait_frames(4)
	state = await _read_all(post_opaque_eff)
	_verify_compute(post_opaque_eff)
	state = await _read_all(post_trans_eff)
	var stats := _verify_compute(post_trans_eff)
	_check(stats.zero > 0, "MSAA edge/background pixels may resolve to ID 0")
	_check(_pixel_id(post_trans_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == transparent_id, "MSAA POST_TRANSPARENT must resolve transparent ID")
	_check(_pixel_compute(post_trans_eff.last_compute, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == _vec_u32(transparent_value), "MSAA data lookup must use resolved transparent ID")
	view.viewport.msaa_3d = Viewport.MSAA_DISABLED
	await _destroy_view(view)


func _test_id_only_stages() -> void:
	var view := _create_view()
	var pre_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, false, true, false)
	var post_opaque_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, false, true, false)
	var post_sky_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_SKY, false, true, false)
	var pre_trans_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT, false, true, false)
	var post_trans_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, false, true, false)
	var opaque := _add_mesh(view, Vector3.ZERO, false)
	var transparent := _add_mesh(view, Vector3.ZERO, true)
	await _wait_frames(4)
	var opaque_id := RenderingServer.instance_get_render_object_id(opaque.get_instance())
	var transparent_id := RenderingServer.instance_get_render_object_id(transparent.get_instance())
	await _read_all(pre_eff)
	_verify_compute_disabled_idonly(pre_eff)
	_check(opaque_id != 0 and transparent_id != 0 and opaque_id != transparent_id, "ID-only opaque and transparent groups must have distinct IDs")

	var effects := [pre_eff, post_opaque_eff, post_sky_eff, pre_trans_eff, post_trans_eff]
	for effect in effects:
		effect.readback_buffer_requested = true
		effect.readback_id_requested = true
	var waited := 0
	while waited < 120:
		var pending := false
		for effect in effects:
			if effect.readback_buffer_requested or effect.readback_id_requested:
				pending = true
		if not pending:
			break
		await get_tree().process_frame
		waited += 1
	await _wait_frames(1)

	for effect in effects:
		_check(effect.has_id_texture, "ID-only stage effect must have an ID texture")
		_check(not effect.has_data_buffer, "ID-only stage effect must not expose a data buffer")
		_check(effect.record_count == 0, "ID-only stage effect must report 0 records")
		_check(not effect.data_buffer.is_valid(), "ID-only stage effect must return an empty data buffer RID")
	_check(_pixel_id(pre_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == 0, "ID-only PRE_OPAQUE must see cleared IDs")
	for effect in [post_opaque_eff, post_sky_eff, pre_trans_eff]:
		_check(_pixel_id(effect.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == opaque_id, "ID-only stage must see opaque ID")
	_check(_pixel_id(post_trans_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == transparent_id, "ID-only POST_TRANSPARENT must see transparent ID")

	# MSAA sample-0 resolve still works for ID-only effects across stages.
	opaque.rotation_degrees = Vector3(0, 20, 25)
	transparent.rotation_degrees = Vector3(0, 20, 25)
	view.viewport.msaa_3d = Viewport.MSAA_2X
	await _wait_frames(4)
	for effect in [post_opaque_eff, post_trans_eff]:
		effect.readback_id_requested = true
		_check(await _wait_flag(effect, "readback_id_requested"), "ID-only MSAA readback did not complete")
		_check(not effect.has_data_buffer and effect.record_count == 0 and not effect.data_buffer.is_valid(), "ID-only MSAA view must keep data accessors unavailable")
	_check(_pixel_id(post_opaque_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == opaque_id, "ID-only MSAA POST_OPAQUE must resolve opaque ID")
	_check(_pixel_id(post_trans_eff.last_id_data, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == transparent_id, "ID-only MSAA POST_TRANSPARENT must resolve transparent ID")
	view.viewport.msaa_3d = Viewport.MSAA_DISABLED
	await _destroy_view(view)


func _verify_compute_disabled_idonly(effect: CompositorEffect) -> void:
	_check(effect.has_id_texture, "ID-only effect must expose ID texture")
	_check(not effect.has_data_buffer, "ID-only effect must not expose data buffer")
	_check(effect.record_count == 0, "ID-only effect must report 0 records")
	_check(not effect.data_buffer.is_valid(), "ID-only effect must return empty data buffer RID")


func _test_groups_pending_and_gpu_state() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	var mesh_a := _add_mesh(view, Vector3(-1, 0, 0))
	var mesh_b := _add_mesh(view, Vector3(1, 0, 0))
	await _wait_frames(4)
	RenderingServer.instance_attach_object_instance_id(mesh_b.get_instance(), mesh_a.get_instance_id())
	var id_a := RenderingServer.instance_get_render_object_id(mesh_a.get_instance())
	var id_b := RenderingServer.instance_get_render_object_id(mesh_b.get_instance())
	_check(id_a != 0 and id_a == id_b, "instances attached to one ObjectID must share one render object ID")

	var value_a := Vector4i(301, 302, 303, 304)
	var value_b := Vector4i(311, 312, 313, 314)
	mesh_b.render_object_data = value_b
	mesh_a.render_object_data = value_a
	await _wait_frames(2)
	var buffer := await _read_buffer(effect)
	_check_record(buffer, id_a, value_a, "last group write must win in shared record")
	_check(RenderingServer.instance_get_render_object_data(mesh_a.get_instance()) == value_a, "shared group record must match last write")
	_check(RenderingServer.instance_get_render_object_data(mesh_b.get_instance()) == value_a, "other group member must observe last write")
	_check(mesh_a.get_render_object_data() == value_a, "writing member cached value must match its write")
	_check(mesh_b.get_render_object_data() == value_b, "non-writing member cached property must keep its own value")

	# Base removal/re-add seeds from each instance's own pending cache.
	RenderingServer.instance_set_base(mesh_a.get_instance(), RID())
	RenderingServer.instance_set_base(mesh_b.get_instance(), RID())
	await _wait_frames(2)
	_check(RenderingServer.instance_get_render_object_id(mesh_a.get_instance()) == 0, "base removal must release render object ID")
	_check(RenderingServer.instance_get_render_object_data(mesh_a.get_instance()) == value_a, "removed instance must retain its pending value")
	_check(RenderingServer.instance_get_render_object_data(mesh_b.get_instance()) == value_b, "other member pending cache must not be synchronized")
	buffer = await _read_buffer(effect)
	_check_record(buffer, id_a, Vector4i(), "last group release must clear GPU record")

	var raw_mesh := BoxMesh.new()
	RenderingServer.instance_set_base(mesh_a.get_instance(), raw_mesh.get_rid())
	await _wait_frames(2)
	var recreated_a := RenderingServer.instance_get_render_object_id(mesh_a.get_instance())
	_check(recreated_a == id_a, "re-adding last released group should reuse released ID")
	buffer = await _read_buffer(effect)
	_check_record(buffer, recreated_a, value_a, "re-added group must seed from acquiring instance pending cache")
	RenderingServer.instance_set_base(mesh_a.get_instance(), RID())
	RenderingServer.instance_set_base(mesh_b.get_instance(), raw_mesh.get_rid())
	await _wait_frames(2)
	var recreated_b := RenderingServer.instance_get_render_object_id(mesh_b.get_instance())
	buffer = await _read_buffer(effect)
	_check_record(buffer, recreated_b, value_b, "other member re-add must seed from its unsynchronized pending value")

	# Non-geometry instance shares attached ObjectID but cannot update or seed the group.
	var group_c := _add_mesh(view, Vector3(0, 0.8, 0))
	var id_c := RenderingServer.instance_get_render_object_id(group_c.get_instance())
	var value_c := Vector4i(321, 322, 323, 324)
	group_c.render_object_data = value_c
	var raw_non_geom := RenderingServer.instance_create()
	RenderingServer.instance_attach_object_instance_id(raw_non_geom, group_c.get_instance_id())
	_check(RenderingServer.instance_get_render_object_id(raw_non_geom) == 0, "non-geometry instance must have zero render object ID")
	var non_geom_value := Vector4i(331, 332, 333, 334)
	RenderingServer.instance_set_render_object_data(raw_non_geom, non_geom_value)
	_check(RenderingServer.instance_get_render_object_data(raw_non_geom) == non_geom_value, "non-geometry instance must return its pending value")
	_check(RenderingServer.instance_get_render_object_data(group_c.get_instance()) == value_c, "non-geometry owner write must not update active group")
	RenderingServer.instance_set_base(raw_non_geom, raw_mesh.get_rid())
	await _wait_frames(2)
	_check(RenderingServer.instance_get_render_object_id(raw_non_geom) == id_c, "base assignment makes instance join existing attached ObjectID group")
	_check(RenderingServer.instance_get_render_object_data(raw_non_geom) == value_c, "joining existing group must inherit group record, not pending")
	buffer = await _read_buffer(effect)
	_check_record(buffer, id_c, value_c, "group record must remain unchanged after non-geometry join")
	RenderingServer.free_rid(raw_non_geom)
	await _wait_frames(1)

	# Pending data on an instance before base assignment seeds its own new group.
	var raw_pending := RenderingServer.instance_create()
	var pending_value := Vector4i(341, 342, 343, 344)
	RenderingServer.instance_set_render_object_data(raw_pending, pending_value)
	RenderingServer.instance_set_base(raw_pending, raw_mesh.get_rid())
	await _wait_frames(2)
	var pending_id := RenderingServer.instance_get_render_object_id(raw_pending)
	_check(pending_id != 0, "pending-only instance must get an ID after base assignment")
	buffer = await _read_buffer(effect)
	_check_record(buffer, pending_id, pending_value, "new group must seed from pending cache")
	RenderingServer.free_rid(raw_pending)
	await _wait_frames(1)

	# Pending data set before entering the scene tree and before mesh assignment.
	var node_pending := MeshInstance3D.new()
	var node_pending_value := Vector4i(351, 352, 353, 354)
	node_pending.render_object_data = node_pending_value
	var node_box := BoxMesh.new()
	node_pending.mesh = node_box
	node_pending.position = Vector3(0, -0.8, 0)
	view.viewport.add_child(node_pending)
	await _wait_frames(3)
	var node_pending_id := RenderingServer.instance_get_render_object_id(node_pending.get_instance())
	_check(node_pending_id != 0, "node pending instance must acquire ID")
	_check(RenderingServer.instance_get_render_object_data(node_pending.get_instance()) == node_pending_value, "node pending data must seed group")
	buffer = await _read_buffer(effect)
	_check_record(buffer, node_pending_id, node_pending_value, "node pending group record must be uploaded")

	# Active ObjectID reassignment merge and split.
	var merge_a := _add_mesh(view, Vector3(-0.4, 0.0, 0))
	var merge_b := _add_mesh(view, Vector3(0.4, 0.0, 0))
	await _wait_frames(2)
	var merge_a_id := RenderingServer.instance_get_render_object_id(merge_a.get_instance())
	var merge_b_id := RenderingServer.instance_get_render_object_id(merge_b.get_instance())
	merge_a.render_object_data = Vector4i(361, 362, 363, 364)
	merge_b.render_object_data = Vector4i(371, 372, 373, 374)
	RenderingServer.instance_attach_object_instance_id(merge_b.get_instance(), merge_a.get_instance_id())
	await _wait_frames(2)
	_check(RenderingServer.instance_get_render_object_id(merge_b.get_instance()) == merge_a_id, "reassignment must join target group")
	_check(RenderingServer.instance_get_render_object_data(merge_b.get_instance()) == Vector4i(361, 362, 363, 364), "joining existing group must inherit target record")
	buffer = await _read_buffer(effect)
	_check_record(buffer, merge_a_id, Vector4i(361, 362, 363, 364), "merge must keep target record")
	_check_record(buffer, merge_b_id, Vector4i(), "old group must clear after last reference moves")
	RenderingServer.instance_attach_object_instance_id(merge_b.get_instance(), merge_b.get_instance_id())
	await _wait_frames(2)
	var split_id := RenderingServer.instance_get_render_object_id(merge_b.get_instance())
	_check(split_id != merge_a_id, "splitting to a new ObjectID must create a new group")
	_check(RenderingServer.instance_get_render_object_data(merge_b.get_instance()) == Vector4i(371, 372, 373, 374), "new split group must seed from moving instance pending value")
	buffer = await _read_buffer(effect)
	_check_record(buffer, split_id, Vector4i(371, 372, 373, 374), "split group record must be uploaded")

	# Standalone null-ObjectID groups.
	var standalone_a := RenderingServer.instance_create()
	var standalone_b := RenderingServer.instance_create()
	RenderingServer.instance_set_base(standalone_a, raw_mesh.get_rid())
	RenderingServer.instance_set_base(standalone_b, raw_mesh.get_rid())
	var standalone_a_id := RenderingServer.instance_get_render_object_id(standalone_a)
	var standalone_b_id := RenderingServer.instance_get_render_object_id(standalone_b)
	_check(standalone_a_id != 0 and standalone_b_id != 0 and standalone_a_id != standalone_b_id, "null ObjectID instances must get independent groups")
	RenderingServer.instance_set_render_object_data(standalone_a, Vector4i(381, 382, 383, 384))
	RenderingServer.instance_set_render_object_data(standalone_b, Vector4i(391, 392, 393, 394))
	await _wait_frames(2)
	buffer = await _read_buffer(effect)
	_check_record(buffer, standalone_a_id, Vector4i(381, 382, 383, 384), "standalone group A record")
	_check_record(buffer, standalone_b_id, Vector4i(391, 392, 393, 394), "standalone group B record")
	RenderingServer.free_rid(standalone_a)
	await _wait_frames(2)
	buffer = await _read_buffer(effect)
	_check_record(buffer, standalone_a_id, Vector4i(), "freed standalone group must clear")
	_check_record(buffer, standalone_b_id, Vector4i(391, 392, 393, 394), "other standalone group must persist")
	RenderingServer.free_rid(standalone_b)
	await _wait_frames(1)

	# ID reuse by a new group must not show stale data.
	var reuse_mesh := _add_mesh(view, Vector3(0, 0, -1))
	await _wait_frames(2)
	var reuse_id_a := RenderingServer.instance_get_render_object_id(reuse_mesh.get_instance())
	reuse_mesh.render_object_data = Vector4i(401, 402, 403, 404)
	reuse_mesh.mesh = null
	reuse_mesh.free()
	await _wait_frames(2)
	buffer = await _read_buffer(effect)
	_check_record(buffer, reuse_id_a, Vector4i(), "freeing last instance must clear its record")
	for i in 3:
		var replacement := _add_mesh(view, Vector3(0, 0, -1))
		await _wait_frames(2)
		var replacement_id := RenderingServer.instance_get_render_object_id(replacement.get_instance())
		buffer = await _read_buffer(effect)
		_check_record(buffer, replacement_id, Vector4i(), "reused ID without pending data must start from zero")
		if i == 1:
			var replacement_pending := Vector4i(411, 412, 413, 414)
			RenderingServer.instance_set_render_object_data(replacement.get_instance(), replacement_pending)
			var released_reuse_id := replacement_id
			replacement.mesh = null
			await _wait_frames(2)
			var seeded := RenderingServer.instance_create()
			RenderingServer.instance_set_render_object_data(seeded, replacement_pending)
			RenderingServer.instance_set_base(seeded, raw_mesh.get_rid())
			await _wait_frames(2)
			var seeded_id := RenderingServer.instance_get_render_object_id(seeded)
			_check(seeded_id == released_reuse_id, "reused ID should be assigned to the new pending-seeded group")
			buffer = await _read_buffer(effect)
			_check_record(buffer, seeded_id, replacement_pending, "reused ID with pending data must start from pending value")
			RenderingServer.free_rid(seeded)
			replacement.free()
			await _wait_frames(1)
		else:
			replacement.mesh = null
			replacement.free()
			await _wait_frames(1)

	# MultiMesh parent record lookup.
	var multimesh_instance := MultiMeshInstance3D.new()
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.instance_count = 2
	multimesh.mesh = BoxMesh.new()
	multimesh.set_instance_transform(0, Transform3D(Basis(), Vector3(-0.5, 1.2, 0)))
	multimesh.set_instance_transform(1, Transform3D(Basis(), Vector3(0.5, 1.2, 0)))
	multimesh_instance.multimesh = multimesh
	view.viewport.add_child(multimesh_instance)
	await _wait_frames(3)
	var multimesh_id := RenderingServer.instance_get_render_object_id(multimesh_instance.get_instance())
	var multimesh_value := Vector4i(421, 422, 423, 424)
	multimesh_instance.render_object_data = multimesh_value
	await _wait_frames(3)
	var state := await _read_all(effect)
	var saw_multimesh := _any_pixel_with_id(state.id, multimesh_id)
	_check(saw_multimesh, "MultiMesh sub-instances must write the parent render object ID")
	buffer = await _read_buffer(effect)
	_check_record(buffer, multimesh_id, multimesh_value, "MultiMesh parent record must be uploaded")
	_verify_compute(effect)

	# Particle parent instance record lookup.
	var particles := GPUParticles3D.new()
	particles.amount = 4
	particles.lifetime = 2.0
	particles.emitting = true
	var particle_mesh := BoxMesh.new()
	particles.draw_pass_1 = particle_mesh
	var particle_process := ParticleProcessMaterial.new()
	particles.process_material = particle_process
	particles.position = Vector3(0, 0, 1.5)
	view.viewport.add_child(particles)
	await _wait_frames(3)
	var particle_id := RenderingServer.instance_get_render_object_id(particles.get_instance())
	var particle_value := Vector4i(431, 432, 433, 434)
	particles.render_object_data = particle_value
	await _wait_frames(3)
	_check(particle_id != 0, "particle instance must have a render object ID")
	_check(RenderingServer.instance_get_render_object_data(particles.get_instance()) == particle_value, "particle instance shared record must be set")
	buffer = await _read_buffer(effect)
	_check_record(buffer, particle_id, particle_value, "particle parent record must be uploaded")

	await _destroy_view(view)


func _test_particle_compute_lookup() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	await _wait_frames(3)
	var particles := GPUParticles3D.new()
	particles.amount = 16
	particles.lifetime = 4.0
	particles.preprocess = 1.0
	particles.randomness = 0.0
	particles.explosiveness = 0.0
	particles.emitting = true
	var particle_mesh := BoxMesh.new()
	particle_mesh.size = Vector3(0.6, 0.6, 0.6)
	particles.draw_pass_1 = particle_mesh
	var particle_process := ParticleProcessMaterial.new()
	particle_process.gravity = Vector3.ZERO
	particle_process.initial_velocity_min = 0.0
	particle_process.initial_velocity_max = 0.0
	particle_process.scale_min = 1.0
	particle_process.scale_max = 1.0
	particles.process_material = particle_process
	view.viewport.add_child(particles)
	await _wait_frames(4)
	var particle_id := RenderingServer.instance_get_render_object_id(particles.get_instance())
	var particle_value := Vector4i(431, 432, 433, 434)
	particles.render_object_data = particle_value
	await _wait_frames(4)
	_check(particle_id != 0, "particle instance must have a render object ID")
	_check(RenderingServer.instance_get_render_object_data(particles.get_instance()) == particle_value, "particle instance shared record must be set")
	var state := await _read_all(effect)
	var particle_pixel := _first_pixel_with_id(state.id, particle_id)
	_check(particle_pixel.x >= 0, "particle pixels must resolve to their parent render object ID")
	if particle_pixel.x >= 0:
		_check(_pixel_compute(effect.readback_compute, particle_pixel.x, particle_pixel.y, Vector2i(SIZE, SIZE)) == _vec_u32(particle_value), "particle pixel compute lookup must read the parent record")
	_check_record(state.buffer, particle_id, particle_value, "particle parent record must be uploaded")
	_verify_compute(effect)
	await _destroy_view(view)


func _test_multi_viewport_and_lifecycle() -> void:
	var view_a := _create_view()
	var view_b := _create_view()
	var eff_a := _add_effect(view_a, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, false)
	var eff_b := _add_effect(view_b, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, false)
	var mesh_a := _add_mesh(view_a)
	var mesh_b := _add_mesh(view_b)
	await _wait_frames(5)
	var id_a := RenderingServer.instance_get_render_object_id(mesh_a.get_instance())
	var id_b := RenderingServer.instance_get_render_object_id(mesh_b.get_instance())
	var value_a := Vector4i(501, 502, 503, 504)
	var value_b := Vector4i(511, 512, 513, 514)
	mesh_a.render_object_data = value_a
	mesh_b.render_object_data = value_b
	await _wait_frames(3)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(eff_a.has_data_buffer and eff_b.has_data_buffer, "both requesting viewports must expose a data buffer")
	_check(eff_a.data_buffer == eff_b.data_buffer, "viewports must share one renderer-global data buffer")
	_check(eff_b.record_count == eff_a.record_count, "shared buffer record counts must match")
	_check_record(eff_a.last_buffer, id_b, value_b, "global buffer must include records from other viewports")
	_check_record(eff_b.last_buffer, id_a, value_a, "global buffer must include records from other viewports")

	# Data update is visible through another viewport's global buffer.
	var value_b2 := Vector4i(521, 522, 523, 524)
	mesh_b.render_object_data = value_b2
	await _wait_frames(2)
	var buffer_a := await _read_buffer(eff_a)
	_check_record(buffer_a, id_b, value_b2, "viewport A readback must see viewport B data update")

	# Disable data request for view A only while view B keeps requesting.
	var shared_rid: RID = eff_b.data_buffer
	eff_a.needs_render_object_data = false
	await _wait_frames(3)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(not eff_a.has_data_buffer, "view A data request disabled must hide its data accessors")
	_check(not eff_a.data_buffer.is_valid(), "view A data buffer RID must be empty when disabled")
	_check(eff_a.record_count == 0, "view A record count must be 0 when disabled")
	_check(eff_b.has_data_buffer, "view B must keep data access while A is disabled")
	_check(eff_b.data_buffer == shared_rid, "view B must keep exposing the saved shared buffer RID")
	var value_b3 := Vector4i(531, 532, 533, 534)
	mesh_b.render_object_data = value_b3
	await _wait_frames(2)
	buffer_a = await _read_buffer(eff_b)
	_check_record(buffer_a, id_b, value_b3, "view B must keep uploading shared dirty data while A is disabled")
	eff_a.needs_render_object_data = true
	await _wait_frames(2)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(eff_a.has_data_buffer, "re-enabled view A must expose data buffer")
	_check(eff_a.data_buffer == shared_rid and eff_b.data_buffer == shared_rid, "re-enabling A must expose current shared buffer")
	_check_record(eff_a.last_buffer, id_b, value_b3, "re-enabled view A must read current shared data")

	# Global upload pause when all views disable data, then accumulated dirty data on re-enable.
	eff_a.needs_render_object_data = false
	eff_b.needs_render_object_data = false
	await _wait_frames(3)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(not eff_a.has_data_buffer and not eff_b.has_data_buffer, "all views must expose no data buffer when all requests disabled")
	var value_a2 := Vector4i(541, 542, 543, 544)
	mesh_a.render_object_data = value_a2
	await _wait_frames(3)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(not eff_a.has_data_buffer and not eff_b.has_data_buffer, "no view may expose data while all requests are disabled")
	# Re-enable B and request readback in the same frame: first callback must already see accumulated changes.
	eff_b.needs_render_object_data = true
	eff_b.readback_buffer_requested = true
	RenderingServer.force_sync()
	var waited := 0
	while eff_b.readback_buffer_requested and waited < 120:
		await get_tree().process_frame
		waited += 1
	_check(not eff_b.readback_buffer_requested, "first callback after re-enable did not complete")
	_check(eff_b.last_buffer_callback_type == CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, "expected POST_TRANSPARENT readback after re-enable")
	_check(eff_b.has_data_buffer, "re-enabled B must expose data buffer on first frame")
	_check_record(eff_b.last_buffer, id_a, value_a2, "re-enabled B first callback must see all accumulated dirty changes")
	await _wait_frames(2)
	await _read_all(eff_b)
	_check_record(eff_b.last_buffer, id_a, value_a2, "re-enabled B steady frame must see accumulated data")
	eff_a.needs_render_object_data = true
	await _wait_frames(2)
	await _read_all(eff_a)
	_check(eff_a.has_data_buffer and eff_a.data_buffer == eff_b.data_buffer, "re-enabled A must re-expose shared buffer")

	# Viewport resize resets view state and reacquires valid state without freeing global buffer.
	var rid_before_resize: RID = eff_b.data_buffer
	var size_before: int = eff_a.record_count
	view_a.viewport.size = Vector2i(SIZE + 16, SIZE + 16)
	await _wait_frames(4)
	await _read_all(eff_a)
	await _read_all(eff_b)
	_check(eff_a.has_data_buffer, "resized viewport must reacquire data buffer state")
	_check(eff_a.data_buffer == rid_before_resize, "resize must not replace or free global buffer")
	_check(eff_b.has_data_buffer and eff_b.data_buffer == rid_before_resize, "resize must not affect other viewport buffer")
	_check(eff_a.record_count == size_before, "resize must not change record count")

	# Recreating a viewport must reacquire the retained renderer-global buffer.
	await _destroy_view(view_a)
	await _wait_frames(2)
	await _read_all(eff_b)
	_check(eff_b.has_data_buffer and eff_b.data_buffer == rid_before_resize, "destroying another viewport must not free global buffer")
	var view_a2 := _create_view()
	var eff_a2 := _add_effect(view_a2, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, false)
	var mesh_a2 := _add_mesh(view_a2)
	await _wait_frames(4)
	await _read_all(eff_a2)
	var id_a2 := RenderingServer.instance_get_render_object_id(mesh_a2.get_instance())
	mesh_a2.render_object_data = value_a2
	await _wait_frames(2)
	await _read_all(eff_a2)
	_check(eff_a2.has_data_buffer, "recreated viewport must acquire data buffer")
	_check(eff_a2.data_buffer == rid_before_resize, "recreated viewport must reuse retained global buffer RID")
	_check_record(eff_a2.last_buffer, id_a2, value_a2, "recreated viewport must read current records")

	# Growth while two viewports render in the same frame.
	var old_global_rid: RID = eff_b.data_buffer
	var old_capacity: int = eff_a2.record_count
	var raw_mesh := BoxMesh.new()
	var raw_instances: Array[RID] = []
	for i in old_capacity + 1:
		var raw := RenderingServer.instance_create()
		RenderingServer.instance_set_base(raw, raw_mesh.get_rid())
		raw_instances.append(raw)
	await _wait_frames(4)
	await _read_all(eff_a2)
	await _read_all(eff_b)
	_check(eff_a2.data_buffer == eff_b.data_buffer, "both viewports must observe same new buffer after growth")
	_check(eff_b.data_buffer != old_global_rid, "growth with multiple viewports must replace global buffer RID")
	_check(eff_a2.previous_data_buffer == old_global_rid, "view A must observe replacement of the old RID")
	_check(eff_b.previous_data_buffer == old_global_rid, "view B must observe replacement of the old RID")
	_check(eff_b.record_count > old_capacity, "growth with multiple viewports must increase capacity")
	_check((eff_b.record_count & (eff_b.record_count - 1)) == 0, "multi-viewport grown capacity must be a power of two")
	_check_record(eff_a2.last_buffer, id_a2, value_a2, "existing record must survive multi-viewport growth")
	_check_record(eff_b.last_buffer, id_a2, value_a2, "other viewport must see existing record after growth")
	for raw in raw_instances:
		RenderingServer.free_rid(raw)
	await _wait_frames(2)
	await _destroy_view(view_a2)
	await _destroy_view(view_b)


func _test_update_latency() -> void:
	var view := _create_view()
	var pre_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, true, false, false)
	var post_opaque_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, true, false, false)
	var post_trans_eff := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, false)
	var mesh := _add_mesh(view)
	await _wait_frames(4)
	var mesh_id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	var value_a := Vector4i(601, 602, 603, 604)
	var value_b := Vector4i(611, 612, 613, 614)
	var value_c := Vector4i(621, 622, 623, 624)
	mesh.render_object_data = value_a
	await _wait_frames(3)

	var buffer := await _read_buffer(pre_eff)
	_check(pre_eff.last_buffer_callback_type == CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, "readback must happen at PRE_OPAQUE")
	_check_record(buffer, mesh_id, value_a, "PRE_OPAQUE must see initial record")
	# Change after frame N finishes; next frame PRE_OPAQUE must see it.
	RenderingServer.instance_set_render_object_data(mesh.get_instance(), value_b)
	RenderingServer.force_sync()
	buffer = await _read_buffer(pre_eff)
	_check_record(buffer, mesh_id, value_b, "next frame PRE_OPAQUE must see main-thread update")

	# Change inside POST_OPAQUE callback of frame M must not appear in same frame POST_TRANSPARENT.
	post_opaque_eff.setter_instance = mesh.get_instance()
	post_opaque_eff.setter_value = value_c
	post_opaque_eff.setter_on_post_opaque_armed = true
	post_trans_eff.readback_buffer_requested = true
	var waited := 0
	while post_trans_eff.readback_buffer_requested and waited < 120:
		await get_tree().process_frame
		waited += 1
	_check(not post_trans_eff.readback_buffer_requested, "POST_TRANSPARENT same-frame readback did not complete")
	_check(post_opaque_eff.setter_calls == 1, "POST_OPAQUE setter callback must run once")
	_check_record(post_trans_eff.last_buffer, mesh_id, value_b, "same-frame POST_TRANSPARENT must still see pre-frame GPU value")
	buffer = await _read_buffer(pre_eff)
	_check_record(buffer, mesh_id, value_c, "next frame PRE_OPAQUE must see post-callback change")
	await _destroy_view(view)
	# Clean up remaining scripts/effects from destroyed view have no callbacks; nothing else to free.


func _test_update_latency_multi_viewport() -> void:
	var view_setter := _create_view()
	var view_reader := _create_view()
	var setter_eff := _add_effect(view_setter, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_OPAQUE, true, false, false)
	var reader_eff := _add_effect(view_reader, CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE, true, false, false)
	var setter_mesh := _add_mesh(view_setter)
	var _reader_mesh := _add_mesh(view_reader)
	reader_eff.observe_setter_effect = setter_eff
	await _wait_frames(5)
	var setter_mesh_id := RenderingServer.instance_get_render_object_id(setter_mesh.get_instance())
	var value_b := Vector4i(631, 632, 633, 634)
	var value_c := Vector4i(641, 642, 643, 644)
	setter_mesh.render_object_data = value_b
	RenderingServer.force_sync()
	await _wait_frames(3)
	var buffer := await _read_buffer(reader_eff)
	_check_record(buffer, setter_mesh_id, value_b, "second viewport reader must see pre-frame data before setter frame")

	setter_eff.setter_instance = setter_mesh.get_instance()
	setter_eff.setter_value = value_c
	setter_eff.setter_on_post_opaque_armed = true
	reader_eff.readback_buffer_requested = true
	var waited := 0
	while reader_eff.readback_buffer_requested and waited < 120:
		await get_tree().process_frame
		waited += 1
	_check(not reader_eff.readback_buffer_requested, "same-frame multi-viewport readback did not complete")
	_check(setter_eff.setter_calls == 1, "first viewport POST_OPAQUE setter must run once")
	_check(reader_eff.observed_setter_calls == 1, "first viewport must render before the second viewport in the same frame")
	_check_record(reader_eff.last_buffer, setter_mesh_id, value_b, "later viewport in frame N must not see callback change from frame N")
	buffer = await _read_buffer(reader_eff)
	_check_record(buffer, setter_mesh_id, value_c, "later viewport must see callback change at PRE_OPAQUE of frame N+1")
	await _destroy_view(view_reader)
	await _destroy_view(view_setter)


func _test_multiview() -> void:
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	var mesh := _add_mesh(view)
	await _wait_frames(4)
	var mesh_id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	var value := Vector4i(701, 702, 703, 704)
	mesh.render_object_data = value
	await _wait_frames(2)
	var id_before: RID = effect.data_buffer
	await _read_all(effect)
	_verify_compute(effect)

	var vp_rid: RID = view.viewport.get_viewport_rid()
	var camera_rid: RID = view.camera.get_camera_rid()
	var projection: Projection = view.camera.get_camera_projection()
	RenderingServer.viewport_set_size(vp_rid, SIZE, SIZE, 2)
	RenderingServer.camera_set_xr_projections(camera_rid, [projection, projection], [Transform3D(), Transform3D()])
	await _wait_frames(5)
	await _read_all(effect)
	effect.readback_layers_requested = true
	_check(await _wait_flag(effect, "readback_layers_requested"), "multiview layer readback did not complete")
	await _wait_frames(1)
	_check(effect.view_count == 2, "multiview viewport must report two views")
	_check(effect.has_id_texture and effect.has_data_buffer, "multiview viewport must expose ID texture and data buffer")
	_check(effect.data_buffer == id_before, "multiview must reuse the single renderer-global data buffer")
	_check(effect.layer0_rid_valid and effect.layer1_rid_valid, "multiview ID layer accessors must return valid RIDs")
	_check(effect.last_layer0.size() == SIZE * SIZE * 4, "multiview layer 0 ID readback size")
	_check(effect.last_layer1.size() == SIZE * SIZE * 4, "multiview layer 1 ID readback size")
	_check(_pixel_id(effect.last_layer0, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == mesh_id, "multiview layer 0 must contain mesh ID")
	_check(_pixel_id(effect.last_layer1, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == mesh_id, "multiview layer 1 must contain mesh ID")
	_verify_compute_layers(effect)
	_check(_pixel_compute(effect.last_compute_layer0, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == _vec_u32(value), "multiview layer 0 compute must read the shared record")
	_check(_pixel_compute(effect.last_compute_layer1, SIZE / 2, SIZE / 2, Vector2i(SIZE, SIZE)) == _vec_u32(value), "multiview layer 1 compute must read the shared record")
	var buffer := await _read_buffer(effect)
	_check_record(buffer, mesh_id, value, "single shared data buffer must serve multiview layers")
	await _destroy_view(view)


func _test_reflection_probe() -> void:
	# Probe render buffers live inside the ReflectionAtlas and compositor callbacks
	# return early for reflection probes, so probe view accessors cannot be read
	# from a callback. The renderer predicate and cleared view-state path are
	# covered directly in test_render_object_id.cpp; this test checks no probe
	# callbacks and that main-view data stays valid.
	var view := _create_view()
	var effect := _add_effect(view, CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT, true, false, true)
	var mesh := _add_mesh(view)
	await _wait_frames(4)
	var value := Vector4i(801, 802, 803, 804)
	mesh.render_object_data = value
	await _wait_frames(2)
	var callbacks_before: int = effect.callback_count
	var probe := ReflectionProbe.new()
	probe.size = Vector3(4, 4, 4)
	probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
	view.viewport.add_child(probe)
	await _wait_frames(5)
	var callbacks_during: int = effect.callback_count - callbacks_before
	var id := RenderingServer.instance_get_render_object_id(mesh.get_instance())
	await _read_all(effect)
	_check(effect.has_data_buffer and effect.has_id_texture, "main view must keep data access with reflection probe present")
	_check(effect.has_data_buffer and effect.record_count > 0 and effect.data_buffer.is_valid(), "main view accessors must stay valid with reflection probe present")
	_check(callbacks_during >= 4 and callbacks_during <= 6, "reflection probe faces must not invoke compositor effect callbacks (observed " + str(callbacks_during) + " main-view callbacks)")
	_check_record(effect.last_buffer, id, value, "main view buffer record must remain correct with reflection probe")
	var buffer := await _read_buffer(effect)
	_check_record(buffer, id, value, "reflection probe must not clear or corrupt shared data uploads")
	await _destroy_view(view)
