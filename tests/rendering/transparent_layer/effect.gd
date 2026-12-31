@tool
extends CompositorEffect

const WORKGROUP_SIZE := 16

const COMPUTE_LAYER_SOURCE := """
#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D opaque_sampler;
layout(set = 0, binding = 1) uniform sampler2D layer_sampler;
layout(set = 0, binding = 2) uniform sampler2D albedo_sampler;
layout(set = 0, binding = 3) uniform sampler2D diffuse_sampler;
layout(rgba16f, set = 0, binding = 4) uniform writeonly image2D opaque_output_image;
layout(rgba32f, set = 0, binding = 5) uniform writeonly image2D layer_output_image;
layout(rgba32f, set = 0, binding = 6) uniform writeonly image2D composite_output_image;
layout(rgba32f, set = 0, binding = 7) uniform writeonly image2D albedo_output_image;
layout(rgba32f, set = 0, binding = 8) uniform writeonly image2D diffuse_output_image;

void main() {
	ivec2 coord = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(opaque_output_image);
	if (coord.x >= size.x || coord.y >= size.y) {
		return;
	}
	vec4 opaque = texelFetch(opaque_sampler, coord, 0);
	vec4 layer = texelFetch(layer_sampler, coord, 0);
	imageStore(opaque_output_image, coord, opaque);
	imageStore(layer_output_image, coord, layer);
	imageStore(composite_output_image, coord, vec4(layer.rgb + opaque.rgb * (1.0 - layer.a), opaque.a));
	imageStore(albedo_output_image, coord, texelFetch(albedo_sampler, coord, 0));
	imageStore(diffuse_output_image, coord, texelFetch(diffuse_sampler, coord, 0));
}
"""

const COMPUTE_COLOR_SOURCE := """
#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D color_sampler;
layout(set = 0, binding = 2) uniform sampler2D albedo_sampler;
layout(set = 0, binding = 3) uniform sampler2D diffuse_sampler;
layout(rgba16f, set = 0, binding = 4) uniform writeonly image2D color_output_image;
layout(rgba32f, set = 0, binding = 7) uniform writeonly image2D albedo_output_image;
layout(rgba32f, set = 0, binding = 8) uniform writeonly image2D diffuse_output_image;

void main() {
	ivec2 coord = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(color_output_image);
	if (coord.x >= size.x || coord.y >= size.y) {
		return;
	}
	imageStore(color_output_image, coord, texelFetch(color_sampler, coord, 0));
	imageStore(albedo_output_image, coord, texelFetch(albedo_sampler, coord, 0));
	imageStore(diffuse_output_image, coord, texelFetch(diffuse_sampler, coord, 0));
}
"""

var readback_requested := false
var cleanup_requested := false

var observed_callback_type := -1
var observed_has_layer := false
var observed_color_rid_valid := false
var observed_id_rid_valid := false

var last_has_layer := false
var last_has_color := false
var last_has_albedo := false
var last_has_diffuse := false
var last_has_opaque_id := false
var last_layer_color_rid_valid := false
var last_layer_id_rid_valid := false
var last_layer_rids_empty := false
var last_size := Vector2i.ZERO
var last_callback_type := -1
var color_data := PackedByteArray()
var layer_color_data := PackedByteArray()
var composite_data := PackedByteArray()
var albedo_data := PackedByteArray()
var diffuse_data := PackedByteArray()
var opaque_id_data := PackedByteArray()
var transparent_id_data := PackedByteArray()
var compute_error := ""
var cleaned_up := false

var _layer_shader := RID()
var _layer_pipeline := RID()
var _color_shader := RID()
var _color_pipeline := RID()
var _sampler := RID()
var _dummy_texture := RID()
var _opaque_color_output := RID()
var _layer_color_output := RID()
var _composite_output := RID()
var _albedo_output := RID()
var _diffuse_output := RID()
var _output_size := Vector2i.ZERO
var _compute_failed := false


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT


func _compile_compute(rd: RenderingDevice, source: String) -> Array:
	var shader_source := RDShaderSource.new()
	shader_source.source_compute = source
	var spirv := rd.shader_compile_spirv_from_source(shader_source)
	if spirv == null:
		compute_error = "shader_compile_spirv_from_source returned null"
		return []
	var compile_error: String = spirv.compile_error_compute
	if not compile_error.is_empty():
		compute_error = compile_error
		return []
	var shader := rd.shader_create_from_spirv(spirv)
	if not shader.is_valid():
		compute_error = "shader_create_from_spirv failed"
		return []
	var pipeline := rd.compute_pipeline_create(shader)
	if not pipeline.is_valid():
		compute_error = "compute_pipeline_create failed"
		return []
	return [shader, pipeline]


func _ensure_compute(rd: RenderingDevice, size: Vector2i) -> bool:
	if _compute_failed or cleaned_up:
		return false
	if not _layer_shader.is_valid():
		var layer_result := _compile_compute(rd, COMPUTE_LAYER_SOURCE)
		if layer_result.is_empty():
			_compute_failed = true
			return false
		_layer_shader = layer_result[0]
		_layer_pipeline = layer_result[1]
		var color_result := _compile_compute(rd, COMPUTE_COLOR_SOURCE)
		if color_result.is_empty():
			_compute_failed = true
			return false
		_color_shader = color_result[0]
		_color_pipeline = color_result[1]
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
		for rid: RID in [_opaque_color_output, _layer_color_output, _composite_output, _albedo_output, _diffuse_output]:
			if rid.is_valid():
				rd.free_rid(rid)
		_opaque_color_output = RID()
		_layer_color_output = RID()
		_composite_output = RID()
		_albedo_output = RID()
		_diffuse_output = RID()
		_output_size = size

		var color_tf := RDTextureFormat.new()
		color_tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		color_tf.width = size.x
		color_tf.height = size.y
		color_tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_opaque_color_output = rd.texture_create(color_tf, RDTextureView.new())

		var float_tf := RDTextureFormat.new()
		float_tf.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
		float_tf.width = size.x
		float_tf.height = size.y
		float_tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_layer_color_output = rd.texture_create(float_tf, RDTextureView.new())
		_composite_output = rd.texture_create(float_tf, RDTextureView.new())
		_albedo_output = rd.texture_create(float_tf, RDTextureView.new())
		_diffuse_output = rd.texture_create(float_tf, RDTextureView.new())
		if not _opaque_color_output.is_valid() or not _layer_color_output.is_valid() or not _composite_output.is_valid() or not _albedo_output.is_valid() or not _diffuse_output.is_valid():
			compute_error = "output texture creation failed"
			_compute_failed = true
			return false
	return true


func _add_sampler_uniform(uniforms: Array[RDUniform], binding: int, texture: RID) -> void:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(_sampler)
	uniform.add_id(texture)
	uniforms.append(uniform)


func _add_image_uniform(uniforms: Array[RDUniform], binding: int, texture: RID) -> void:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	uniform.binding = binding
	uniform.add_id(texture)
	uniforms.append(uniform)


func _dispatch_layer(rd: RenderingDevice, opaque_tex: RID, layer_tex: RID, albedo_tex: RID, diffuse_tex: RID) -> void:
	var uniforms: Array[RDUniform] = []
	_add_sampler_uniform(uniforms, 0, opaque_tex)
	_add_sampler_uniform(uniforms, 1, layer_tex)
	_add_sampler_uniform(uniforms, 2, albedo_tex)
	_add_sampler_uniform(uniforms, 3, diffuse_tex)
	_add_image_uniform(uniforms, 4, _opaque_color_output)
	_add_image_uniform(uniforms, 5, _layer_color_output)
	_add_image_uniform(uniforms, 6, _composite_output)
	_add_image_uniform(uniforms, 7, _albedo_output)
	_add_image_uniform(uniforms, 8, _diffuse_output)
	var set_rid := UniformSetCacheRD.get_cache(_layer_shader, 0, uniforms)
	if not rd.uniform_set_is_valid(set_rid):
		compute_error = "layer uniform set is invalid"
		return
	var groups_x := (last_size.x + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var groups_y := (last_size.y + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var compute_list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(compute_list, _layer_pipeline)
	rd.compute_list_bind_uniform_set(compute_list, set_rid, 0)
	rd.compute_list_dispatch(compute_list, groups_x, groups_y, 1)
	rd.compute_list_end()


func _dispatch_color(rd: RenderingDevice, color_tex: RID, albedo_tex: RID, diffuse_tex: RID) -> void:
	var uniforms: Array[RDUniform] = []
	_add_sampler_uniform(uniforms, 0, color_tex)
	_add_sampler_uniform(uniforms, 2, albedo_tex)
	_add_sampler_uniform(uniforms, 3, diffuse_tex)
	_add_image_uniform(uniforms, 4, _opaque_color_output)
	_add_image_uniform(uniforms, 7, _albedo_output)
	_add_image_uniform(uniforms, 8, _diffuse_output)
	var set_rid := UniformSetCacheRD.get_cache(_color_shader, 0, uniforms)
	if not rd.uniform_set_is_valid(set_rid):
		compute_error = "color uniform set is invalid"
		return
	var groups_x := (last_size.x + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var groups_y := (last_size.y + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	var compute_list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(compute_list, _color_pipeline)
	rd.compute_list_bind_uniform_set(compute_list, set_rid, 0)
	rd.compute_list_dispatch(compute_list, groups_x, groups_y, 1)
	rd.compute_list_end()


func _cleanup_compute(rd: RenderingDevice) -> void:
	if cleaned_up:
		return
	cleaned_up = true
	for rid: RID in [_sampler, _dummy_texture, _opaque_color_output, _layer_color_output, _composite_output, _albedo_output, _diffuse_output, _layer_pipeline, _color_pipeline, _layer_shader, _color_shader]:
		if rid.is_valid():
			rd.free_rid(rid)
	_sampler = RID()
	_dummy_texture = RID()
	_opaque_color_output = RID()
	_layer_color_output = RID()
	_composite_output = RID()
	_albedo_output = RID()
	_diffuse_output = RID()
	_layer_pipeline = RID()
	_color_pipeline = RID()
	_layer_shader = RID()
	_color_shader = RID()


func _capture(rd: RenderingDevice, rb: RenderSceneBuffersRD) -> void:
	last_size = rb.get_internal_size()
	last_has_layer = rb.has_transparent_layer()
	last_has_color = rb.get_color_texture().is_valid()
	last_has_albedo = rb.has_albedo_texture()
	last_has_diffuse = rb.has_diffuse_light_texture()
	last_has_opaque_id = rb.has_render_object_id_texture()
	last_layer_color_rid_valid = rb.get_transparent_color_texture().is_valid()
	last_layer_id_rid_valid = rb.get_transparent_render_object_id_texture().is_valid()
	last_layer_rids_empty = not last_layer_color_rid_valid and not last_layer_id_rid_valid
	color_data = PackedByteArray()
	layer_color_data = PackedByteArray()
	composite_data = PackedByteArray()
	albedo_data = PackedByteArray()
	diffuse_data = PackedByteArray()
	opaque_id_data = PackedByteArray()
	transparent_id_data = PackedByteArray()
	if last_has_opaque_id:
		opaque_id_data = rd.texture_get_data(rb.get_render_object_id_texture(), 0)
	if last_has_layer:
		transparent_id_data = rd.texture_get_data(rb.get_transparent_render_object_id_texture(), 0)
	if not last_has_color:
		compute_error = "color texture is invalid"
		return
	if not _ensure_compute(rd, last_size):
		return
	var color_tex := rb.get_color_texture()
	var albedo_tex := rb.get_albedo_texture() if last_has_albedo else _dummy_texture
	var diffuse_tex := rb.get_diffuse_light_texture() if last_has_diffuse else _dummy_texture
	if last_has_layer:
		_dispatch_layer(rd, color_tex, rb.get_transparent_color_texture(), albedo_tex, diffuse_tex)
		if compute_error.is_empty():
			layer_color_data = rd.texture_get_data(_layer_color_output, 0)
			composite_data = rd.texture_get_data(_composite_output, 0)
	else:
		_dispatch_color(rd, color_tex, albedo_tex, diffuse_tex)
	if compute_error.is_empty():
		color_data = rd.texture_get_data(_opaque_color_output, 0)
		if last_has_albedo:
			albedo_data = rd.texture_get_data(_albedo_output, 0)
		if last_has_diffuse:
			diffuse_data = rd.texture_get_data(_diffuse_output, 0)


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

	observed_callback_type = callback_type
	observed_has_layer = rb.has_transparent_layer()
	observed_color_rid_valid = rb.get_transparent_color_texture().is_valid()
	observed_id_rid_valid = rb.get_transparent_render_object_id_texture().is_valid()

	if readback_requested:
		readback_requested = false
		last_callback_type = callback_type
		_capture(rd, rb)
