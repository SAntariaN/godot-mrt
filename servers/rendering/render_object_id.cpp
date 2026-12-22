/**************************************************************************/
/*  render_object_id.cpp                                                  */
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

#include "render_object_id.h"

uint32_t RenderObjectIDAllocator::_allocate_id() {
	uint32_t id = 0;
	if (!free_ids.is_empty()) {
		id = free_ids[free_ids.size() - 1];
		free_ids.resize(free_ids.size() - 1);
	} else {
		do {
			id = next_id++;
		} while (id == 0 || entries.has(id));
	}
	id_high_water = MAX(id_high_water, id);
	return id;
}

uint32_t RenderObjectIDAllocator::acquire(ObjectID p_object_id) {
	if (p_object_id.is_valid()) {
		HashMap<ObjectID, uint32_t>::Iterator existing = object_to_id.find(p_object_id);
		if (existing) {
			entries[existing->value].ref_count++;
			return existing->value;
		}
	}

	uint32_t id = _allocate_id();
	Entry entry;
	entry.object_id = p_object_id;
	entry.ref_count = 1;
	entries.insert(id, entry);
	if (p_object_id.is_valid()) {
		object_to_id.insert(p_object_id, id);
	}
	return id;
}

void RenderObjectIDAllocator::release(uint32_t p_id) {
	if (p_id == 0) {
		return;
	}

	HashMap<uint32_t, Entry>::Iterator existing = entries.find(p_id);
	if (!existing) {
		return;
	}

	existing->value.ref_count--;
	if (existing->value.ref_count > 0) {
		return;
	}

	ObjectID object_id = existing->value.object_id;
	if (object_id.is_valid()) {
		object_to_id.erase(object_id);
	}
	entries.erase(p_id);
	free_ids.push_back(p_id);
}

ObjectID RenderObjectIDAllocator::get_object_id(uint32_t p_id) const {
	if (p_id == 0) {
		return ObjectID();
	}

	HashMap<uint32_t, Entry>::ConstIterator existing = entries.find(p_id);
	if (!existing) {
		return ObjectID();
	}
	return existing->value.object_id;
}
