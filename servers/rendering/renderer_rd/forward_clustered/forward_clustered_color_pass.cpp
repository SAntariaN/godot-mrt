/**************************************************************************/
/*  forward_clustered_color_pass.cpp                                      */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#include "forward_clustered_color_pass.h"

#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"

namespace RendererSceneRenderImplementation {

RD::DataFormat ForwardClusteredColorPassLayout::get_albedo_lighting_format() {
	return RD::DATA_FORMAT_R16G16B16A16_SFLOAT;
}

uint32_t ForwardClusteredColorPassLayout::get_albedo_lighting_usage_bits(bool p_resolve, bool p_msaa, bool p_storage) {
	return RenderSceneBuffersRD::get_color_usage_bits(p_resolve, p_msaa, p_storage);
}

ForwardClusteredColorPassFormat build_forward_clustered_color_pass_format(
		RD::DataFormat p_color_format,
		bool p_can_be_storage,
		RD::TextureSamples p_samples,
		bool p_specular,
		bool p_velocity,
		bool p_render_object_id,
		bool p_albedo_lighting,
		RD::DataFormat p_depth_format) {
	const bool multisampling = p_samples > RD::TEXTURE_SAMPLES_1;
	ForwardClusteredColorPassFormat format;
	const uint32_t color_attachment_count = ForwardClusteredColorPassLayout::get_attachment_count(p_render_object_id, p_albedo_lighting);
	format.attachments.reserve(color_attachment_count + 1);

	RD::AttachmentFormat attachment;
	attachment.samples = p_samples;

	RD::AttachmentFormat unused_attachment;
	unused_attachment.usage_flags = RD::AttachmentFormat::UNUSED_ATTACHMENT;

	// Color attachment.
	attachment.format = p_color_format;
	attachment.usage_flags = RenderSceneBuffersRD::get_color_usage_bits(false, multisampling, p_can_be_storage);
	format.attachments.push_back(attachment);

	if (p_specular) {
		attachment.format = ForwardClusteredColorPassLayout::get_albedo_lighting_format();
		attachment.usage_flags = ForwardClusteredColorPassLayout::get_albedo_lighting_usage_bits(false, multisampling, p_can_be_storage);
		format.attachments.push_back(attachment);
	} else {
		format.attachments.push_back(unused_attachment);
	}

	if (p_velocity) {
		attachment.format = RenderSceneBuffersRD::get_velocity_format();
		attachment.usage_flags = RenderSceneBuffersRD::get_velocity_usage_bits(false, multisampling, p_can_be_storage);
		format.attachments.push_back(attachment);
	} else {
		format.attachments.push_back(unused_attachment);
	}

	if (p_render_object_id) {
		attachment.format = RD::DATA_FORMAT_R32_UINT;
		attachment.usage_flags = RenderSceneBuffersRD::get_color_usage_bits(false, multisampling, p_can_be_storage) | RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT;
		format.attachments.push_back(attachment);
	}

	if (p_albedo_lighting) {
		attachment.format = ForwardClusteredColorPassLayout::get_albedo_lighting_format();
		attachment.usage_flags = ForwardClusteredColorPassLayout::get_albedo_lighting_usage_bits(false, multisampling, p_can_be_storage);
		format.attachments.push_back(attachment);
		format.attachments.push_back(attachment);
	}

	attachment.format = p_depth_format;
	attachment.usage_flags = RenderSceneBuffersRD::get_depth_usage_bits(false, multisampling, p_can_be_storage);
	format.attachments.push_back(attachment);

	DEV_ASSERT(format.attachments.size() == color_attachment_count + 1);

	format.pass.color_attachments.resize(color_attachment_count);
	int32_t *color_attachments = format.pass.color_attachments.ptrw();
	for (uint32_t i = 0; i < color_attachment_count; i++) {
		color_attachments[i] = (format.attachments[i].usage_flags == RD::AttachmentFormat::UNUSED_ATTACHMENT) ? RD::ATTACHMENT_UNUSED : int32_t(i);
	}
	format.pass.depth_attachment = color_attachment_count;

	return format;
}

} // namespace RendererSceneRenderImplementation
