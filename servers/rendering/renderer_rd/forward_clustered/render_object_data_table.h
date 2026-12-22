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
#include "core/templates/local_vector.h"
#include "core/typedefs.h"

// CPU-side dense shadow table and dirty range tracking for the Forward+
// render object data storage buffer.
struct RenderObjectDataTable {
	LocalVector<Vector4i> shadow;
	uint32_t dirty_min = UINT32_MAX;
	uint32_t dirty_max = 0;
	bool hook_received = false;
	uint64_t upload_call_count = 0;
	uint64_t uploaded_bytes = 0;

	static uint32_t capacity_for_limit(uint32_t p_limit);

	void mark_changed(uint32_t p_id, const Vector4i &p_data, bool p_valid);
	void grow_to_limit(uint32_t p_limit);

	bool has_dirty() const { return dirty_min <= dirty_max && dirty_min != UINT32_MAX; }
	uint32_t get_dirty_min() const { return dirty_min; }
	uint32_t get_dirty_max() const { return dirty_max; }
	void clear_dirty();

	bool get_next_dirty_upload(uint32_t &r_first_record, uint32_t &r_record_count) const;
	bool get_full_upload_range(uint32_t p_shadow_limit, uint32_t &r_first_record, uint32_t &r_record_count) const;
	void finish_dirty_upload(bool p_success, uint32_t p_record_count);
	void finish_full_upload(bool p_success, uint32_t p_record_count);

	Vector4i get_record(uint32_t p_id) const { return p_id < shadow.size() ? shadow[p_id] : Vector4i(); }
	uint32_t get_shadow_size() const { return shadow.size(); }
	const Vector4i *get_shadow_data() const { return shadow.ptr(); }
};
