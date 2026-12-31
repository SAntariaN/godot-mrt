/**************************************************************************/
/*  render_object_data_table.h                                            */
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

#include "core/math/vector4i.h"
#include "core/templates/hash_map.h"
#include "core/templates/hash_set.h"
#include "core/templates/local_vector.h"
#include "core/templates/rid.h"
#include "core/typedefs.h"

// CPU-side dense shadow table and dirty range tracking for the Forward+
// render object data storage buffer.
struct RenderObjectDataTable {
	// Limits whose next power-of-two capacity exceeds this many records are
	// rejected, so IDs at or above this bound cannot be represented.
	static constexpr uint32_t MAX_RECORDS = 1u << 27;

	LocalVector<Vector4i> shadow;
	HashMap<uint32_t, Vector4i> deferred_changes;
	uint32_t dirty_min = UINT32_MAX;
	uint32_t dirty_max = 0;
	uint64_t deferred_frame = 0;
	bool hook_received = false;
	uint64_t upload_call_count = 0;
	uint64_t uploaded_bytes = 0;

	static uint32_t capacity_for_limit(uint32_t p_limit);
	static uint32_t supported_shadow_limit(uint32_t p_limit);

	void mark_changed(uint32_t p_id, const Vector4i &p_data, bool p_valid, bool p_defer = false, uint64_t p_frame = 0);
	void promote_deferred_dirty(uint64_t p_current_frame, bool p_force = false);
	void grow_to_limit(uint32_t p_limit);

	bool has_dirty() const { return dirty_min <= dirty_max && dirty_min != UINT32_MAX; }
	uint32_t get_dirty_min() const { return dirty_min; }
	uint32_t get_dirty_max() const { return dirty_max; }
	bool has_deferred_dirty() const { return !deferred_changes.is_empty(); }
	void clear_dirty();

	bool get_next_dirty_upload(uint32_t &r_first_record, uint32_t &r_record_count) const;
	bool get_full_upload_range(uint32_t p_shadow_limit, uint32_t &r_first_record, uint32_t &r_record_count) const;
	void finish_upload(bool p_success, uint32_t p_record_count);

	uint64_t get_upload_call_count() const { return upload_call_count; }
	uint64_t get_uploaded_bytes() const { return uploaded_bytes; }
	Vector4i get_record(uint32_t p_id) const { return p_id < shadow.size() ? shadow[p_id] : Vector4i(); }
	uint32_t get_shadow_size() const { return shadow.size(); }
	const Vector4i *get_shadow_data() const { return shadow.ptr(); }

private:
	void _apply_change(uint32_t p_id, const Vector4i &p_data, bool p_valid);
};

// Frame-scoped upload gate: dirty uploads occur at most once per frame, and a
// failed attempt waits until a later frame before retrying.
struct RenderObjectDataUploadGate {
	uint64_t last_upload_frame = 0;
	uint64_t failed_frame = 0;

	bool can_upload(uint64_t p_frame) const { return p_frame != 0 && last_upload_frame != p_frame; }
	bool is_failed(uint64_t p_frame) const { return p_frame != 0 && failed_frame == p_frame; }
	void record_attempt(uint64_t p_frame, bool p_success) {
		last_upload_frame = p_frame;
		if (!p_success) {
			failed_frame = p_frame;
		}
	}
};

inline void fail_render_object_data_frame(RenderObjectDataUploadGate &r_gate, uint64_t p_frame) {
	r_gate.record_attempt(p_frame, false);
}

inline bool complete_render_object_data_upload(RenderObjectDataTable &r_table, RenderObjectDataUploadGate &r_gate, uint64_t p_frame, uint32_t p_record_count, bool p_success) {
	r_table.finish_upload(p_success, p_record_count);
	r_gate.record_attempt(p_frame, p_success);
	return p_success;
}

// Update every requesting view that exposes the old buffer, then the current
// view, and only then free the previous renderer-global buffer.
template <typename View, typename UpdateFn, typename FreeFn>
void commit_render_object_data_view_states(RID p_old_buffer, RID p_new_buffer, uint32_t p_new_capacity, View *p_current_view, const HashSet<View *> &p_views, UpdateFn p_update_view, FreeFn p_free_old_buffer) {
	if (p_old_buffer.is_valid()) {
		for (View *view : p_views) {
			if (view != p_current_view && view->get_render_object_data_buffer() == p_old_buffer) {
				p_update_view(view, p_new_buffer, p_new_capacity);
			}
		}
	}
	p_update_view(p_current_view, p_new_buffer, p_new_capacity);
	if (p_old_buffer.is_valid()) {
		p_free_old_buffer(p_old_buffer);
	}
}

// Reflection probes never expose surface buffers, and views without a valid
// Forward+ render buffer cannot request them.
inline bool render_object_data_view_requested(bool p_needs_buffers, bool p_is_reflection_probe, bool p_render_buffer_valid) {
	return p_needs_buffers && !p_is_reflection_probe && p_render_buffer_valid;
}
