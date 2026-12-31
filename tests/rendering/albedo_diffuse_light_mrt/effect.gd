@tool
extends CompositorEffect

const WORKGROUP_SIZE := 16

const COMPUTE_SOURCE := """
#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D albedo_sampler;
layout(set = 0, binding = 1) uniform sampler2D diffuse_light_sampler;
layout(set = 0, binding = 2) uniform sampler2D color_sampler;
layout(rgba16f, set = 0, binding = 3) uniform writeonly image2D albedo_output_image;
layout(rgba16f, set = 0, binding = 4) uniform writeonly image2D diffuse_light_output_image;
layout(rgba16f, set = 0, binding = 5) uniform writeonly image2D color_output_image;

void main() {
	ivec2 coord = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = textureSize(color_sampler, 0);
	if (coord.x >= size.x || coord.y >= size.y) {
		return;
	}
	ivec2 albedo_size = textureSize(albedo_sampler, 0);
	ivec2 diffuse_light_size = textureSize(diffuse_light_sampler, 0);
	imageStore(albedo_output_image, coord, texelFetch(albedo_sampler, clamp(coord, ivec2(0), albedo_size - 1), 0));
	imageStore(diffuse_light_output_image, coord, texelFetch(diffuse_light_sampler, clamp(coord, ivec2(0), diffuse_light_size - 1), 0));
	imageStore(color_output_image, coord, texelFetch(color_sampler, coord, 0));
}
"""

var readback_requested := false
var cleanup_requested := false

var has_albedo := false
var has_diffuse_light := false
var has_render_object_id := false
var layer_accessors_valid := false
var albedo_texture := RID()
var diffuse_light_texture := RID()
var render_object_id_texture := RID()

var last_has_albedo := false
var last_has_diffuse_light := false
var last_has_id := false
var last_layer_valid := false
var last_size := Vector2i.ZERO
var last_msaa := 0
var albedo_layers: Array[PackedByteArray] = []
var diffuse_light_layers: Array[PackedByteArray] = []
var color_layers: Array[PackedByteArray] = []
var last_id_data := PackedByteArray()
var compute_error := ""
var compute_dispatches := 0
var cleaned_up := false

var _shader := RID()
var _pipeline := RID()
var _sampler := RID()
var _dummy_texture := RID()
var _albedo_output := RID()
var _diffuse_light_output := RID()
var _color_output := RID()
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

		var dummy_format := RDTextureFormat.new()
		dummy_format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		dummy_format.width = 1
		dummy_format.height = 1
		dummy_format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		_dummy_texture = rd.texture_create(dummy_format, RDTextureView.new())
		if not _dummy_texture.is_valid():
			compute_error = "dummy texture creation failed"
			_compute_failed = true
			return false

	if _output_size != size:
		for rid: RID in [_albedo_output, _diffuse_light_output, _color_output]:
			if rid.is_valid():
				rd.free_rid(rid)
		_albedo_output = RID()
		_diffuse_light_output = RID()
		_color_output = RID()
		_output_size = size
		var tf := RDTextureFormat.new()
		tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		tf.width = size.x
		tf.height = size.y
		tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_albedo_output = rd.texture_create(tf, RDTextureView.new())
		_diffuse_light_output = rd.texture_create(tf, RDTextureView.new())
		_color_output = rd.texture_create(tf, RDTextureView.new())
		if not _albedo_output.is_valid() or not _diffuse_light_output.is_valid() or not _color_output.is_valid():
			compute_error = "output texture creation failed"
			_compute_failed = true
			return false
	return true


func _make_uniforms(albedo_tex: RID, diffuse_light_tex: RID, color_tex: RID) -> Array[RDUniform]:
	var uniforms: Array[RDUniform] = []

	var albedo_uniform := RDUniform.new()
	albedo_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	albedo_uniform.binding = 0
	albedo_uniform.add_id(_sampler)
	albedo_uniform.add_id(albedo_tex)
	uniforms.append(albedo_uniform)

	var diffuse_light_uniform := RDUniform.new()
	diffuse_light_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	diffuse_light_uniform.binding = 1
	diffuse_light_uniform.add_id(_sampler)
	diffuse_light_uniform.add_id(diffuse_light_tex)
	uniforms.append(diffuse_light_uniform)

	var color_uniform := RDUniform.new()
	color_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	color_uniform.binding = 2
	color_uniform.add_id(_sampler)
	color_uniform.add_id(color_tex)
	uniforms.append(color_uniform)

	var albedo_output_uniform := RDUniform.new()
	albedo_output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	albedo_output_uniform.binding = 3
	albedo_output_uniform.add_id(_albedo_output)
	uniforms.append(albedo_output_uniform)

	var diffuse_light_output_uniform := RDUniform.new()
	diffuse_light_output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	diffuse_light_output_uniform.binding = 4
	diffuse_light_output_uniform.add_id(_diffuse_light_output)
	uniforms.append(diffuse_light_output_uniform)

	var color_output_uniform := RDUniform.new()
	color_output_uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	color_output_uniform.binding = 5
	color_output_uniform.add_id(_color_output)
	uniforms.append(color_output_uniform)

	return uniforms


func _dispatch(rd: RenderingDevice, albedo_tex: RID, diffuse_light_tex: RID, color_tex: RID) -> Array[PackedByteArray]:
	var uniforms := _make_uniforms(albedo_tex, diffuse_light_tex, color_tex)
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
		rd.texture_get_data(_diffuse_light_output, 0),
		rd.texture_get_data(_color_output, 0),
	]


func _capture(rd: RenderingDevice, rb: RenderSceneBuffersRD) -> void:
	if cleaned_up:
		return
	last_has_albedo = has_albedo
	last_has_diffuse_light = has_diffuse_light
	last_has_id = has_render_object_id
	last_layer_valid = layer_accessors_valid
	last_size = rb.get_internal_size()
	last_msaa = rb.get_msaa_3d()
	albedo_layers.clear()
	diffuse_light_layers.clear()
	color_layers.clear()
	last_id_data = PackedByteArray()
	if has_render_object_id:
		last_id_data = rd.texture_get_data(render_object_id_texture, 0)
	if not _ensure_compute(rd, last_size):
		return
	var albedo_tex := rb.get_albedo_texture() if has_albedo else _dummy_texture
	var diffuse_light_tex := rb.get_diffuse_light_texture() if has_diffuse_light else _dummy_texture
	var color_tex := rb.get_color_texture()
	if not color_tex.is_valid():
		compute_error = "color texture is invalid"
		return
	var result := _dispatch(rd, albedo_tex, diffuse_light_tex, color_tex)
	if result.is_empty():
		return
	if has_albedo and has_diffuse_light:
		albedo_layers.append(result[0])
		diffuse_light_layers.append(result[1])
	color_layers.append(result[2])


func _cleanup_compute(rd: RenderingDevice) -> void:
	if cleaned_up:
		return
	cleaned_up = true
	if _sampler.is_valid():
		rd.free_rid(_sampler)
		_sampler = RID()
	if _dummy_texture.is_valid():
		rd.free_rid(_dummy_texture)
		_dummy_texture = RID()
	if _albedo_output.is_valid():
		rd.free_rid(_albedo_output)
		_albedo_output = RID()
	if _diffuse_light_output.is_valid():
		rd.free_rid(_diffuse_light_output)
		_diffuse_light_output = RID()
	if _color_output.is_valid():
		rd.free_rid(_color_output)
		_color_output = RID()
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

	has_albedo = rb.has_albedo_texture()
	has_diffuse_light = rb.has_diffuse_light_texture()
	has_render_object_id = rb.has_render_object_id_texture()
	albedo_texture = rb.get_albedo_texture() if has_albedo else RID()
	diffuse_light_texture = rb.get_diffuse_light_texture() if has_diffuse_light else RID()
	render_object_id_texture = rb.get_render_object_id_texture() if has_render_object_id else RID()
	layer_accessors_valid = false
	if has_albedo and has_diffuse_light and has_render_object_id:
		layer_accessors_valid = rb.get_albedo_layer(0).is_valid() and rb.get_diffuse_light_layer(0).is_valid() and rb.get_render_object_id_layer(0).is_valid()

	if readback_requested:
		readback_requested = false
		_capture(rd, rb)
