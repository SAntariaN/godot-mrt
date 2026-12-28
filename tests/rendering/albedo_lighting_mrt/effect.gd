@tool
extends CompositorEffect

const WORKGROUP_SIZE := 16

const COMPUTE_SOURCE := """
#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D albedo_sampler;
layout(set = 0, binding = 1) uniform sampler2D lighting_sampler;
layout(rgba16f, set = 0, binding = 2) uniform writeonly image2D albedo_output_image;
layout(rgba16f, set = 0, binding = 3) uniform writeonly image2D lighting_output_image;

void main() {
	ivec2 coord = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = textureSize(albedo_sampler, 0);
	if (coord.x >= size.x || coord.y >= size.y) {
		return;
	}
	imageStore(albedo_output_image, coord, texelFetch(albedo_sampler, coord, 0));
	imageStore(lighting_output_image, coord, texelFetch(lighting_sampler, coord, 0));
}
"""

var readback_requested := false
var auto_capture := false
var cleanup_requested := false

var callback_count := 0
var last_callback_type := -1
var view_count := 0
var has_albedo := false
var has_lighting := false
var has_render_object_id := false
var render_object_id_texture := RID()
var albedo_texture := RID()
var lighting_texture := RID()
var layer_rid_valid: Array[bool] = []

var last_has_albedo := false
var last_has_lighting := false
var last_size := Vector2i.ZERO
var last_view_count := 0
var last_msaa := 0
var toggle_lighting_on_callback := false
var toggle_callback_type := -1
var toggle_value := false
var toggle_count := 0
var toggle_done := false
var albedo_layers: Array[PackedByteArray] = []
var lighting_layers: Array[PackedByteArray] = []
var compute_error := ""
var compute_dispatches := 0
var cleaned_up := false

var _shader := RID()
var _pipeline := RID()
var _sampler := RID()
var _albedo_output := RID()
var _lighting_output := RID()
var _output_size := Vector2i.ZERO
var _compute_failed := false

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

func _ensure_compute(rd: RenderingDevice, size: Vector2i) -> bool:
	if _compute_failed or cleaned_up:
		return false
	if not _shader.is_valid():
		var source := RDShaderSource.new()
		source.source_compute = COMPUTE_SOURCE
		var spirv := rd.shader_compile_spirv_from_source(source)
		if spirv == null:
			compute_error = "shader_compile_spirv_from_source returned null"
			_compute_failed = true
			return false
		var compile_error: String = spirv.compile_error_compute
		if not compile_error.is_empty():
			compute_error = compile_error
			_compute_failed = true
			return false
		_shader = rd.shader_create_from_spirv(spirv)
		if not _shader.is_valid():
			compute_error = "shader_create_from_spirv failed"
			_compute_failed = true
			return false
		_pipeline = rd.compute_pipeline_create(_shader)
		if not _pipeline.is_valid():
			compute_error = "compute_pipeline_create failed"
			_compute_failed = true
			return false

		var sampler_state := RDSamplerState.new()
		sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
		sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
		sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		_sampler = rd.sampler_create(sampler_state)
		if not _sampler.is_valid():
			compute_error = "sampler_create failed"
			_compute_failed = true
			return false

	if _output_size != size:
		if _albedo_output.is_valid():
			rd.free_rid(_albedo_output)
		if _lighting_output.is_valid():
			rd.free_rid(_lighting_output)
		_albedo_output = RID()
		_lighting_output = RID()
		_output_size = size
		var tf := RDTextureFormat.new()
		tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		tf.width = size.x
		tf.height = size.y
		tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_albedo_output = rd.texture_create(tf, RDTextureView.new())
		_lighting_output = rd.texture_create(tf, RDTextureView.new())
		if not _albedo_output.is_valid() or not _lighting_output.is_valid():
			compute_error = "output texture creation failed"
			_compute_failed = true
			return false
	return true

func _make_uniforms(albedo_tex: RID, lighting_tex: RID) -> Array[RDUniform]:
	var uniforms: Array[RDUniform] = []

	var albedo_uniform := RDUniform.new()
	albedo_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	albedo_uniform.binding = 0
	albedo_uniform.add_id(_sampler)
	albedo_uniform.add_id(albedo_tex)
	uniforms.append(albedo_uniform)

	var lighting_uniform := RDUniform.new()
	lighting_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	lighting_uniform.binding = 1
	lighting_uniform.add_id(_sampler)
	lighting_uniform.add_id(lighting_tex)
	uniforms.append(lighting_uniform)

	var albedo_output_uniform := RDUniform.new()
	albedo_output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	albedo_output_uniform.binding = 2
	albedo_output_uniform.add_id(_albedo_output)
	uniforms.append(albedo_output_uniform)

	var lighting_output_uniform := RDUniform.new()
	lighting_output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	lighting_output_uniform.binding = 3
	lighting_output_uniform.add_id(_lighting_output)
	uniforms.append(lighting_output_uniform)

	return uniforms

func _dispatch_layer(rd: RenderingDevice, albedo_tex: RID, lighting_tex: RID) -> Array[PackedByteArray]:
	var uniforms := _make_uniforms(albedo_tex, lighting_tex)
	var set_rid := UniformSetCacheRD.get_cache(_shader, 0, uniforms)
	if not rd.uniform_set_is_valid(set_rid):
		compute_error = "uniform set is invalid"
		return []
	var groups_x := (last_size.x + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var groups_y := (last_size.y + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var compute_list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(compute_list, _pipeline)
	rd.compute_list_bind_uniform_set(compute_list, set_rid, 0)
	rd.compute_list_dispatch(compute_list, groups_x, groups_y, 1)
	rd.compute_list_end()
	compute_dispatches += 1
	return [
		rd.texture_get_data(_albedo_output, 0),
		rd.texture_get_data(_lighting_output, 0),
	]

func _capture(rd: RenderingDevice, rb: RenderSceneBuffersRD) -> void:
	if cleaned_up:
		return
	last_has_albedo = has_albedo
	last_has_lighting = has_lighting
	last_size = rb.get_internal_size()
	last_view_count = view_count
	last_msaa = rb.get_msaa_3d()
	albedo_layers.clear()
	lighting_layers.clear()
	if not has_albedo or not has_lighting:
		return
	if not _ensure_compute(rd, last_size):
		return

	if view_count > 1:
		for layer in view_count:
			var albedo_layer := rb.get_albedo_layer(layer)
			var lighting_layer := rb.get_lighting_layer(layer)
			if not albedo_layer.is_valid() or not lighting_layer.is_valid():
				compute_error = "multiview layer accessor returned an invalid RID"
				return
			var result := _dispatch_layer(rd, albedo_layer, lighting_layer)
			if result.is_empty():
				return
			albedo_layers.append(result[0])
			lighting_layers.append(result[1])
	else:
		var albedo_result := _dispatch_layer(rd, rb.get_albedo_texture(), rb.get_lighting_texture())
		if albedo_result.is_empty():
			return
		albedo_layers.append(albedo_result[0])
		lighting_layers.append(albedo_result[1])

func _cleanup_compute(rd: RenderingDevice) -> void:
	if cleaned_up:
		return
	cleaned_up = true
	if _sampler.is_valid():
		rd.free_rid(_sampler)
		_sampler = RID()
	if _albedo_output.is_valid():
		rd.free_rid(_albedo_output)
		_albedo_output = RID()
	if _lighting_output.is_valid():
		rd.free_rid(_lighting_output)
		_lighting_output = RID()
	if _pipeline.is_valid():
		rd.free_rid(_pipeline)
		_pipeline = RID()
	if _shader.is_valid():
		rd.free_rid(_shader)
		_shader = RID()

func _render_callback(callback_type: int, render_data: RenderData) -> void:
	var rb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rb == null:
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return

	if cleanup_requested:
		cleanup_requested = false
		_cleanup_compute(rd)
		return

	callback_count += 1
	last_callback_type = callback_type
	view_count = rb.get_view_count()
	has_albedo = rb.has_albedo_texture()
	has_lighting = rb.has_lighting_texture()
	has_render_object_id = rb.has_render_object_id_texture()
	albedo_texture = rb.get_albedo_texture() if has_albedo else RID()
	lighting_texture = rb.get_lighting_texture() if has_lighting else RID()
	render_object_id_texture = rb.get_render_object_id_texture() if has_render_object_id else RID()
	layer_rid_valid.clear()
	for layer in view_count:
		layer_rid_valid.append(rb.get_albedo_layer(layer).is_valid() and rb.get_lighting_layer(layer).is_valid())

	if toggle_lighting_on_callback and not toggle_done and callback_type == toggle_callback_type:
		toggle_done = true
		toggle_count += 1
		needs_albedo_lighting = toggle_value

	if readback_requested or auto_capture:
		readback_requested = false
		_capture(rd, rb)
