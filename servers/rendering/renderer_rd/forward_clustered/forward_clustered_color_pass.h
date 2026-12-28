/**************************************************************************/
/*  forward_clustered_color_pass.h                                        */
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

#pragma once

#include "core/templates/vector.h"
#include "core/typedefs.h"
#include "servers/rendering/rendering_device.h"

namespace RendererSceneRenderImplementation {

// Shared layout of the Forward+ color pass attachments. The order must match
// the fragment output locations and the framebuffer format helper.
struct ForwardClusteredColorPassLayout {
	enum Attachment {
		ATTACHMENT_COLOR = 0,
		ATTACHMENT_SPECULAR,
		ATTACHMENT_VELOCITY,
		ATTACHMENT_RENDER_OBJECT_ID,
		ATTACHMENT_ALBEDO,
		ATTACHMENT_LIGHTING,
		ATTACHMENT_MAX
	};

	static constexpr uint32_t get_attachment_count(bool p_render_object_id, bool p_albedo_lighting) {
		return p_albedo_lighting ? (p_render_object_id ? 6 : 5)
								 : (p_render_object_id ? 4 : 3);
	}

	static constexpr uint32_t get_attachment_index(Attachment p_attachment, bool p_render_object_id, bool p_albedo_lighting) {
		switch (p_attachment) {
			case ATTACHMENT_COLOR:
				return 0;
			case ATTACHMENT_SPECULAR:
				return 1;
			case ATTACHMENT_VELOCITY:
				return 2;
			case ATTACHMENT_RENDER_OBJECT_ID:
				return p_render_object_id ? 3 : UINT32_MAX;
			case ATTACHMENT_ALBEDO:
				return p_albedo_lighting ? (p_render_object_id ? 4 : 3) : UINT32_MAX;
			case ATTACHMENT_LIGHTING:
				return p_albedo_lighting ? (p_render_object_id ? 5 : 4) : UINT32_MAX;
			default:
				return UINT32_MAX;
		}
	}

	static RD::DataFormat get_albedo_lighting_format();
	static uint32_t get_albedo_lighting_usage_bits(bool p_resolve, bool p_msaa, bool p_storage);
};

struct ForwardClusteredColorPassFormat {
	Vector<RD::AttachmentFormat> attachments;
	RD::FramebufferPass pass;
};

ForwardClusteredColorPassFormat build_forward_clustered_color_pass_format(
		RD::DataFormat p_color_format,
		bool p_can_be_storage,
		RD::TextureSamples p_samples,
		bool p_specular,
		bool p_velocity,
		bool p_render_object_id,
		bool p_albedo_lighting,
		RD::DataFormat p_depth_format);

} // namespace RendererSceneRenderImplementation
