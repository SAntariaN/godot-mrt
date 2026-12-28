/**************************************************************************/
/*  test_albedo_lighting_mrt.cpp                                          */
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

#include "tests/test_macros.h"

TEST_FORCE_LINK(test_albedo_lighting_mrt)

#include "core/object/class_db.h"
#include "scene/resources/compositor.h"
#include "servers/rendering/renderer_rd/forward_clustered/forward_clustered_color_pass.h"
#include "servers/rendering/renderer_rd/forward_clustered/scene_shader_forward_clustered.h"
#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"
#include "servers/rendering/rendering_server.h"
#include "servers/rendering/storage/compositor_storage.h"

namespace TestAlbedoLightingMRT {

using namespace RendererSceneRenderImplementation;

static bool _has_property(const List<PropertyInfo> &p_properties, const String &p_name, PropertyInfo *r_info = nullptr) {
	for (const PropertyInfo &info : p_properties) {
		if (info.name == p_name) {
			if (r_info != nullptr) {
				*r_info = info;
			}
			return true;
		}
	}
	return false;
}

static bool _usage_has(uint32_t p_usage, RD::TextureUsageBits p_bit) {
	return (p_usage & p_bit) != 0;
}

TEST_CASE("[AlbedoLightingMRT] CompositorEffect request flag and property") {
	// The public flag uses the fork-local numbering, leaving room for future upstream flags.
	CHECK(static_cast<uint32_t>(RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_ALBEDO_LIGHTING) == 128u);

	RenderingServer *rs = RenderingServer::get_singleton();
	REQUIRE(rs != nullptr);
	RendererCompositorStorage *storage = RendererCompositorStorage::get_singleton();
	REQUIRE(storage != nullptr);

	Ref<CompositorEffect> effect;
	effect.instantiate();
	REQUIRE(effect.is_valid());

	CHECK_FALSE(effect->get_needs_albedo_lighting());
	CHECK_FALSE(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_ALBEDO_LIGHTING));

	effect->set_needs_albedo_lighting(true);
	rs->sync();
	CHECK(effect->get_needs_albedo_lighting());
	CHECK(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_ALBEDO_LIGHTING));

	effect->set_needs_albedo_lighting(false);
	rs->sync();
	CHECK_FALSE(effect->get_needs_albedo_lighting());
	CHECK_FALSE(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_ALBEDO_LIGHTING));

	// The property is exposed and remains visible at every callback stage.
	for (int callback_type = CompositorEffect::EFFECT_CALLBACK_TYPE_PRE_OPAQUE; callback_type < CompositorEffect::EFFECT_CALLBACK_TYPE_MAX; callback_type++) {
		effect->set_effect_callback_type(CompositorEffect::EffectCallbackType(callback_type));
		List<PropertyInfo> properties;
		effect->get_property_list(&properties);
		PropertyInfo info;
		REQUIRE_MESSAGE(_has_property(properties, "needs_albedo_lighting", &info), "needs_albedo_lighting property must be exposed");
		CHECK(info.type == Variant::BOOL);
		CHECK(info.usage != PROPERTY_USAGE_NONE);
		CHECK(ClassDB::get_property_setter("CompositorEffect", "needs_albedo_lighting") == StringName("set_needs_albedo_lighting"));
		CHECK(ClassDB::get_property_getter("CompositorEffect", "needs_albedo_lighting") == StringName("get_needs_albedo_lighting"));
	}

	effect.unref();
}

TEST_CASE("[AlbedoLightingMRT] Color pass attachment layout and usage helpers") {
	using Layout = ForwardClusteredColorPassLayout;

	CHECK(Layout::get_attachment_count(false, false) == 3);
	CHECK(Layout::get_attachment_count(true, false) == 4);
	CHECK(Layout::get_attachment_count(false, true) == 5);
	CHECK(Layout::get_attachment_count(true, true) == 6);

	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_ALBEDO, false, false) == UINT32_MAX);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_LIGHTING, false, false) == UINT32_MAX);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_RENDER_OBJECT_ID, false, false) == UINT32_MAX);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_ALBEDO, false, true) == 3);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_LIGHTING, false, true) == 4);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_RENDER_OBJECT_ID, true, false) == 3);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_ALBEDO, true, true) == 4);
	CHECK(Layout::get_attachment_index(Layout::ATTACHMENT_LIGHTING, true, true) == 5);

	CHECK(Layout::get_albedo_lighting_format() == RD::DATA_FORMAT_R16G16B16A16_SFLOAT);

	const uint32_t single_usage = Layout::get_albedo_lighting_usage_bits(false, false, false);
	CHECK(_usage_has(single_usage, RD::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT));
	CHECK(_usage_has(single_usage, RD::TEXTURE_USAGE_SAMPLING_BIT));
	CHECK(_usage_has(single_usage, RD::TEXTURE_USAGE_INPUT_ATTACHMENT_BIT));
	CHECK_FALSE(_usage_has(single_usage, RD::TEXTURE_USAGE_CAN_COPY_TO_BIT));
	CHECK_FALSE(_usage_has(single_usage, RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT));
	CHECK_FALSE(_usage_has(single_usage, RD::TEXTURE_USAGE_STORAGE_BIT));

	const uint32_t single_storage_usage = Layout::get_albedo_lighting_usage_bits(false, false, true);
	CHECK(_usage_has(single_storage_usage, RD::TEXTURE_USAGE_STORAGE_BIT));

	const uint32_t resolve_usage = Layout::get_albedo_lighting_usage_bits(true, false, false);
	CHECK(_usage_has(resolve_usage, RD::TEXTURE_USAGE_CAN_COPY_TO_BIT));
	CHECK(_usage_has(resolve_usage, RD::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT));
	CHECK_FALSE(_usage_has(resolve_usage, RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT));

	const uint32_t msaa_usage = Layout::get_albedo_lighting_usage_bits(false, true, false);
	CHECK(_usage_has(msaa_usage, RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT));
	CHECK(_usage_has(msaa_usage, RD::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT));
	CHECK_FALSE(_usage_has(msaa_usage, RD::TEXTURE_USAGE_CAN_COPY_TO_BIT));

	for (int samples = 0; samples < 2; samples++) {
		const RD::TextureSamples texture_samples = samples ? RD::TEXTURE_SAMPLES_4 : RD::TEXTURE_SAMPLES_1;
		const bool multisampling = texture_samples > RD::TEXTURE_SAMPLES_1;
		for (int storage = 0; storage < 2; storage++) {
			for (int specular = 0; specular < 2; specular++) {
				for (int velocity = 0; velocity < 2; velocity++) {
					for (int object_id = 0; object_id < 2; object_id++) {
						for (int albedo_lighting = 0; albedo_lighting < 2; albedo_lighting++) {
							const ForwardClusteredColorPassFormat format = build_forward_clustered_color_pass_format(
									RD::DATA_FORMAT_R8G8B8A8_UNORM, storage, texture_samples, specular, velocity, object_id, albedo_lighting, RD::DATA_FORMAT_D24_UNORM_S8_UINT);
							const uint32_t count = Layout::get_attachment_count(object_id, albedo_lighting);
							REQUIRE(format.attachments.size() == int(count + 1));
							REQUIRE(format.pass.color_attachments.size() == int(count));
							CHECK(format.pass.depth_attachment == int(count));

							CHECK(format.attachments[0].format == RD::DATA_FORMAT_R8G8B8A8_UNORM);
							CHECK(format.attachments[0].samples == texture_samples);
							CHECK(format.attachments[0].usage_flags == RenderSceneBuffersRD::get_color_usage_bits(false, multisampling, storage));
							CHECK(format.pass.color_attachments[0] == 0);

							// Inactive fixed slots keep fresh default values with only the unused marker set.
							for (int slot = 1; slot <= 2; slot++) {
								const bool active = slot == 1 ? specular : velocity;
								if (active) {
									CHECK(format.pass.color_attachments[slot] == slot);
									CHECK(format.attachments[slot].samples == texture_samples);
								} else {
									CHECK(format.pass.color_attachments[slot] == -1);
									CHECK(format.attachments[slot].format == RD::DATA_FORMAT_R8G8B8A8_UNORM);
									CHECK(format.attachments[slot].samples == RD::TEXTURE_SAMPLES_1);
									CHECK(format.attachments[slot].usage_flags == RD::AttachmentFormat::UNUSED_ATTACHMENT);
								}
							}

							if (object_id) {
								const uint32_t slot = 3;
								CHECK(format.pass.color_attachments[slot] == int(slot));
								CHECK(format.attachments[slot].format == RD::DATA_FORMAT_R32_UINT);
								CHECK(format.attachments[slot].samples == texture_samples);
								CHECK(format.attachments[slot].usage_flags == (RenderSceneBuffersRD::get_color_usage_bits(false, multisampling, storage) | RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT));
							}

							if (albedo_lighting) {
								const uint32_t albedo_slot = object_id ? 4 : 3;
								const uint32_t lighting_slot = albedo_slot + 1;
								CHECK(format.pass.color_attachments[albedo_slot] == int(albedo_slot));
								CHECK(format.pass.color_attachments[lighting_slot] == int(lighting_slot));
								for (uint32_t slot : { albedo_slot, lighting_slot }) {
									CHECK(format.attachments[slot].format == RD::DATA_FORMAT_R16G16B16A16_SFLOAT);
									CHECK(format.attachments[slot].samples == texture_samples);
									// The format builder describes render-framebuffer attachments, matching the MSAA render target usage.
									CHECK(format.attachments[slot].usage_flags == Layout::get_albedo_lighting_usage_bits(false, multisampling, storage));
								}
							}

							const RD::AttachmentFormat &depth = format.attachments[count];
							CHECK(depth.format == RD::DATA_FORMAT_D24_UNORM_S8_UINT);
							CHECK(depth.samples == texture_samples);
							CHECK(depth.usage_flags == RenderSceneBuffersRD::get_depth_usage_bits(false, multisampling, storage));

							// Single-sample resolve targets have a distinct resolve usage when MSAA is enabled.
							if (albedo_lighting && multisampling) {
								const uint32_t resolve_target_usage = Layout::get_albedo_lighting_usage_bits(true, false, storage);
								const uint32_t albedo_slot = object_id ? 4 : 3;
								CHECK(format.attachments[albedo_slot].usage_flags != resolve_target_usage);
								CHECK(_usage_has(format.attachments[albedo_slot].usage_flags, RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT));
								CHECK(_usage_has(resolve_target_usage, RD::TEXTURE_USAGE_CAN_COPY_TO_BIT));
							}
						}
					}
				}
			}
		}
	}
}

TEST_CASE("[AlbedoLightingMRT] Shader group classification and monotonic selection") {
	using Shader = SceneShaderForwardClustered;
	using Group = SceneShaderForwardClustered::ShaderGroup;

	uint32_t group_counts[Shader::SHADER_GROUP_MAX] = {};
	for (int flags = 0; flags < Shader::SHADER_COLOR_PASS_FLAG_COUNT; flags++) {
		const Group group = Shader::get_color_pass_shader_group(flags);
		REQUIRE(group >= Shader::SHADER_GROUP_BASE);
		REQUIRE(group < Shader::SHADER_GROUP_MAX);
		group_counts[group]++;

		const bool advanced = (flags & Shader::SHADER_COLOR_PASS_FLAG_SEPARATE_SPECULAR) || (flags & Shader::SHADER_COLOR_PASS_FLAG_LIGHTMAP) || (flags & Shader::SHADER_COLOR_PASS_FLAG_MOTION_VECTORS);
		const bool multiview = flags & Shader::SHADER_COLOR_PASS_FLAG_MULTIVIEW;
		const bool roi = flags & Shader::SHADER_COLOR_PASS_FLAG_RENDER_OBJECT_ID;
		const bool al = flags & Shader::SHADER_COLOR_PASS_FLAG_ALBEDO_LIGHTING;

		Group expected_family = Shader::SHADER_GROUP_BASE;
		if (al && roi) {
			expected_family = Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_BASE;
		} else if (al) {
			expected_family = Shader::SHADER_GROUP_ALBEDO_LIGHTING_BASE;
		} else if (roi) {
			expected_family = Shader::SHADER_GROUP_RENDER_OBJECT_ID_BASE;
		}
		int expected_offset = 0;
		if (advanced && multiview) {
			expected_offset = 3;
		} else if (advanced) {
			expected_offset = 1;
		} else if (multiview) {
			expected_offset = 2;
		}
		CHECK(int(group) == int(expected_family) + expected_offset);
	}

	// 32 variants per feature combination: 2 BASE, 14 ADVANCED, 2 MULTIVIEW, 14 ADVANCED_MULTIVIEW.
	for (int family = 0; family < 4; family++) {
		const int base = Shader::SHADER_GROUP_BASE + family * 4;
		CHECK(group_counts[base + 0] == 2u);
		CHECK(group_counts[base + 1] == 14u);
		CHECK(group_counts[base + 2] == 2u);
		CHECK(group_counts[base + 3] == 14u);
	}

	const uint32_t base_mask = (1u << Shader::SHADER_GROUP_BASE) | (1u << Shader::SHADER_GROUP_ADVANCED) | (1u << Shader::SHADER_GROUP_MULTIVIEW) | (1u << Shader::SHADER_GROUP_ADVANCED_MULTIVIEW);
	CHECK(Shader::get_optional_groups_to_enable(false, false, base_mask) == 0);
	CHECK(Shader::get_optional_groups_to_enable(true, false, 0) == 0);
	CHECK(Shader::get_optional_groups_to_enable(false, true, 0) == 0);
	CHECK(Shader::get_optional_groups_to_enable(true, true, 0) == 0);

	const uint32_t roi_groups = Shader::get_optional_groups_to_enable(false, true, base_mask);
	const uint32_t al_groups = Shader::get_optional_groups_to_enable(true, false, base_mask);
	const uint32_t combined_family_groups = (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_BASE) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_ADVANCED) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_MULTIVIEW) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_ADVANCED_MULTIVIEW);
	const uint32_t combined_groups = Shader::get_optional_groups_to_enable(true, true, base_mask);
	CHECK(roi_groups == ((1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_BASE) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ADVANCED) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_MULTIVIEW) | (1u << Shader::SHADER_GROUP_RENDER_OBJECT_ID_ADVANCED_MULTIVIEW)));
	CHECK(al_groups == ((1u << Shader::SHADER_GROUP_ALBEDO_LIGHTING_BASE) | (1u << Shader::SHADER_GROUP_ALBEDO_LIGHTING_ADVANCED) | (1u << Shader::SHADER_GROUP_ALBEDO_LIGHTING_MULTIVIEW) | (1u << Shader::SHADER_GROUP_ALBEDO_LIGHTING_ADVANCED_MULTIVIEW)));
	CHECK(combined_groups == (al_groups | roi_groups | combined_family_groups));

	// Only the enabled base groups are reflected, and selection stays monotonic as base groups appear.
	for (uint32_t mask = 0; mask < (1u << 4); mask++) {
		const uint32_t al = Shader::get_optional_groups_to_enable(true, false, mask);
		const uint32_t roi = Shader::get_optional_groups_to_enable(false, true, mask);
		const uint32_t both = Shader::get_optional_groups_to_enable(true, true, mask);
		CHECK((al & ~al_groups) == 0);
		CHECK((roi & ~roi_groups) == 0);
		CHECK((both & ~combined_groups) == 0);
		for (uint32_t i = 0; i < 4; i++) {
			const uint32_t bit = 1u << i;
			if (mask & bit) {
				CHECK((al & (1u << (Shader::SHADER_GROUP_ALBEDO_LIGHTING_BASE + i))) != 0);
				CHECK((roi & (1u << (Shader::SHADER_GROUP_RENDER_OBJECT_ID_BASE + i))) != 0);
				CHECK((both & (1u << (Shader::SHADER_GROUP_ALBEDO_LIGHTING_BASE + i))) != 0);
				CHECK((both & (1u << (Shader::SHADER_GROUP_RENDER_OBJECT_ID_BASE + i))) != 0);
				CHECK((both & (1u << (Shader::SHADER_GROUP_RENDER_OBJECT_ID_ALBEDO_LIGHTING_BASE + i))) != 0);
			}
		}
	}

	// Order-independent union of sequential requests.
	const uint32_t sequence_a = Shader::get_optional_groups_to_enable(true, false, base_mask) | Shader::get_optional_groups_to_enable(false, true, base_mask);
	const uint32_t sequence_b = Shader::get_optional_groups_to_enable(false, true, base_mask) | Shader::get_optional_groups_to_enable(true, false, base_mask);
	CHECK(sequence_a == sequence_b);
	CHECK((sequence_a & combined_family_groups) == 0);
	const uint32_t with_combined = sequence_a | combined_family_groups;
	CHECK((with_combined & al_groups) == al_groups);
	CHECK((with_combined & roi_groups) == roi_groups);
	CHECK((with_combined & combined_family_groups) == combined_family_groups);
}

TEST_CASE("[AlbedoLightingMRT] RenderSceneBuffersRD accessors are bound") {
	struct ExpectedMethod {
		const char *name;
		Variant::Type return_type;
		int argument_count;
		const char *argument_name;
	};
	const ExpectedMethod expected[] = {
		{ "has_albedo_texture", Variant::BOOL, 0, nullptr },
		{ "get_albedo_texture", Variant::RID, 0, nullptr },
		{ "get_albedo_layer", Variant::RID, 1, "layer" },
		{ "has_lighting_texture", Variant::BOOL, 0, nullptr },
		{ "get_lighting_texture", Variant::RID, 0, nullptr },
		{ "get_lighting_layer", Variant::RID, 1, "layer" },
	};

	for (const ExpectedMethod &method : expected) {
		CHECK(ClassDB::has_method("RenderSceneBuffersRD", method.name, true));
		MethodInfo info;
		REQUIRE(ClassDB::get_method_info("RenderSceneBuffersRD", method.name, &info, true));
		CHECK(info.name == method.name);
		CHECK(info.return_val.type == method.return_type);
		REQUIRE(info.arguments.size() == method.argument_count);
		if (method.argument_name != nullptr) {
			CHECK(info.arguments[0].name == method.argument_name);
			CHECK(info.arguments[0].type == Variant::INT);
		}
	}

	List<PropertyInfo> compositor_properties;
	ClassDB::get_property_list("CompositorEffect", &compositor_properties);
	PropertyInfo compositor_property;
	CHECK(_has_property(compositor_properties, "needs_albedo_lighting", &compositor_property));
	CHECK(compositor_property.type == Variant::BOOL);
}

} // namespace TestAlbedoLightingMRT
