@tool
extends CompositorEffect

const OUTPUT_SIZE := 64
const WORKGROUP_SIZE := 16

const COMPUTE_SOURCE := """
#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform usampler2D render_object_id_sampler;
layout(std430, set = 0, binding = 1) readonly buffer RenderObjectData {
	uvec4 records[];
} object_data;
layout(rgba32ui, set = 0, binding = 2) uniform writeonly uimage2D output_image;

void main() {
	ivec2 coord = ivec2(gl_GlobalInvocationID.xy);
	if (coord.x >= 64 || coord.y >= 64) {
		return;
	}
	uint id = texelFetch(render_object_id_sampler, coord, 0).r;
	imageStore(output_image, coord, object_data.records[id]);
}
"""

var compute_enabled := false
var readback_buffer_requested := false
var readback_id_requested := false
var cleanup_requested := false

var has_id_texture := false
var has_data_buffer := false
var data_buffer := RID()
var record_count := 0
var last_buffer := PackedByteArray()
var last_id_data := PackedByteArray()
var last_compute := PackedByteArray()
var readback_compute := PackedByteArray()
var compute_error := ""
var compute_dispatches := 0

var _shader := RID()
var _pipeline := RID()
var _output_texture := RID()
var _sampler := RID()
var _compute_failed := false
var _cleaned_up := false


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT


func _ensure_compute(rd: RenderingDevice) -> bool:
	if _compute_failed:
		return false
	if _shader.is_valid():
		return true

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

	var tf := RDTextureFormat.new()
	tf.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_UINT
	tf.width = OUTPUT_SIZE
	tf.height = OUTPUT_SIZE
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	_output_texture = rd.texture_create(tf, RDTextureView.new())
	if not _output_texture.is_valid():
		compute_error = "output texture creation failed"
		_compute_failed = true
		return false

	var sampler_state := RDSamplerState.new()
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_sampler = rd.sampler_create(sampler_state)
	if not _sampler.is_valid():
		compute_error = "sampler creation failed"
		_compute_failed = true
		return false
	return true


func _make_uniforms(id_texture: RID) -> Array[RDUniform]:
	var uniforms: Array[RDUniform] = []

	var id_uniform := RDUniform.new()
	id_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	id_uniform.binding = 0
	id_uniform.add_id(_sampler)
	id_uniform.add_id(id_texture)
	uniforms.append(id_uniform)

	var data_uniform := RDUniform.new()
	data_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	data_uniform.binding = 1
	data_uniform.add_id(data_buffer)
	uniforms.append(data_uniform)

	var out_uniform := RDUniform.new()
	out_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	out_uniform.binding = 2
	out_uniform.add_id(_output_texture)
	uniforms.append(out_uniform)

	return uniforms


func _dispatch_compute(rd: RenderingDevice, rb: RenderSceneBuffersRD) -> void:
	if not has_id_texture or not has_data_buffer:
		return
	var id_texture := rb.get_render_object_id_texture()
	if not id_texture.is_valid():
		return
	if not _ensure_compute(rd):
		return

	var uniforms := _make_uniforms(id_texture)
	var set_rid := UniformSetCacheRD.get_cache(_shader, 0, uniforms)
	if not rd.uniform_set_is_valid(set_rid):
		compute_error = "uniform set is invalid"
		return

	var groups := (OUTPUT_SIZE + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var compute_list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(compute_list, _pipeline)
	rd.compute_list_bind_uniform_set(compute_list, set_rid, 0)
	rd.compute_list_dispatch(compute_list, groups, groups, 1)
	rd.compute_list_end()

	compute_dispatches += 1
	last_compute = rd.texture_get_data(_output_texture, 0)


func _cleanup_compute(rd: RenderingDevice) -> void:
	if _cleaned_up:
		return
	_cleaned_up = true
	if _sampler.is_valid():
		rd.free_rid(_sampler)
		_sampler = RID()
	if _output_texture.is_valid():
		rd.free_rid(_output_texture)
		_output_texture = RID()
	if _pipeline.is_valid():
		rd.free_rid(_pipeline)
		_pipeline = RID()
	if _shader.is_valid():
		rd.free_rid(_shader)
		_shader = RID()


func _render_callback(_callback_type: int, render_data: RenderData) -> void:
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

	has_id_texture = rb.has_render_object_id_texture()
	has_data_buffer = rb.has_render_object_data_buffer()
	data_buffer = rb.get_render_object_data_buffer()
	record_count = rb.get_render_object_data_record_count()

	var did_readback := false
	if readback_buffer_requested:
		readback_buffer_requested = false
		did_readback = true
		last_buffer = PackedByteArray()
		if has_data_buffer:
			last_buffer = rd.buffer_get_data(data_buffer)
	if readback_id_requested:
		readback_id_requested = false
		did_readback = true
		last_id_data = PackedByteArray()
		if has_id_texture:
			last_id_data = rd.texture_get_data(rb.get_render_object_id_texture(), 0)

	if compute_enabled:
		_dispatch_compute(rd, rb)
	if did_readback:
		readback_compute = last_compute
