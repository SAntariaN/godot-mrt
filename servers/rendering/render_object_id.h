/**************************************************************************/
/*  render_object_id.h                                                    */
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

#include "core/object/object_id.h"
#include "core/templates/hash_map.h"
#include "core/templates/local_vector.h"

// Allocates nonzero, 32-bit IDs for the renderer's object ID attachment.
// Instances that share an ObjectID share the same render object ID while any
// of them is alive. IDs may be reused immediately after the last instance
// using them is freed, so reverse lookups are only valid for the lifetime of
// the group.
class RenderObjectIDAllocator {
	struct Entry {
		ObjectID object_id;
		uint32_t ref_count = 0;
	};

	HashMap<uint32_t, Entry> entries;
	HashMap<ObjectID, uint32_t> object_to_id;
	LocalVector<uint32_t> free_ids;
	uint32_t next_id = 1;
	uint32_t id_high_water = 0;

	uint32_t _allocate_id();

public:
	uint32_t acquire(ObjectID p_object_id = ObjectID());
	void release(uint32_t p_id);
	ObjectID get_object_id(uint32_t p_id) const;
	uint32_t get_group_count() const { return entries.size(); }
	uint32_t get_id_high_water() const { return id_high_water; }
};
