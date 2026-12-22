/**************************************************************************/
/*  render_object_data_table.cpp                                          */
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

#include "render_object_data_table.h"

#include "core/math/math_funcs.h"

static_assert(sizeof(Vector4i) == 16, "Render object data records must be 16 bytes.");

uint32_t RenderObjectDataTable::capacity_for_limit(uint32_t p_limit) {
	if (p_limit == 0) {
		return 0;
	}

	uint64_t capacity = 1;
	while (capacity < uint64_t(p_limit)) {
		capacity <<= 1;
	}
	if (capacity > uint64_t(UINT32_MAX) / 16ULL) {
		return 0;
	}
	return uint32_t(capacity);
}

void RenderObjectDataTable::mark_changed(uint32_t p_id, const Vector4i &p_data, bool p_valid) {
	hook_received = true;

	if (p_id >= shadow.size()) {
		uint32_t old_size = shadow.size();
		shadow.resize(p_id + 1);
		for (uint32_t i = old_size; i < shadow.size(); i++) {
			shadow[i] = Vector4i();
		}
	}

	shadow[p_id] = p_valid ? p_data : Vector4i();
	dirty_min = MIN(dirty_min, p_id);
	dirty_max = MAX(dirty_max, p_id);
}

void RenderObjectDataTable::grow_to_limit(uint32_t p_limit) {
	if (!hook_received || p_limit == 0 || p_limit <= shadow.size()) {
		return;
	}

	uint32_t old_size = shadow.size();
	shadow.resize(p_limit);
	for (uint32_t i = old_size; i < shadow.size(); i++) {
		shadow[i] = Vector4i();
	}
}

void RenderObjectDataTable::clear_dirty() {
	dirty_min = UINT32_MAX;
	dirty_max = 0;
}

bool RenderObjectDataTable::get_next_dirty_upload(uint32_t &r_first_record, uint32_t &r_record_count) const {
	if (!has_dirty()) {
		return false;
	}

	r_first_record = dirty_min;
	r_record_count = dirty_max - dirty_min + 1;
	return true;
}

bool RenderObjectDataTable::get_full_upload_range(uint32_t p_shadow_limit, uint32_t &r_first_record, uint32_t &r_record_count) const {
	uint32_t limit = MIN(shadow.size(), p_shadow_limit);
	uint32_t first = UINT32_MAX;
	uint32_t last = 0;
	for (uint32_t i = 0; i < limit; i++) {
		const Vector4i &value = shadow[i];
		if (value != Vector4i()) {
			first = MIN(first, i);
			last = MAX(last, i);
		}
	}

	if (first == UINT32_MAX) {
		return false;
	}

	r_first_record = first;
	r_record_count = last - first + 1;
	return true;
}

void RenderObjectDataTable::finish_dirty_upload(bool p_success, uint32_t p_record_count) {
	if (!p_success) {
		return;
	}

	clear_dirty();
	if (p_record_count > 0) {
		upload_call_count++;
		uploaded_bytes += uint64_t(p_record_count) * 16ULL;
	}
}

void RenderObjectDataTable::finish_full_upload(bool p_success, uint32_t p_record_count) {
	if (!p_success) {
		return;
	}

	clear_dirty();
	if (p_record_count > 0) {
		upload_call_count++;
		uploaded_bytes += uint64_t(p_record_count) * 16ULL;
	}
}
