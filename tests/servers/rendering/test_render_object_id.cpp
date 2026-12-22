/**************************************************************************/
/*  test_render_object_id.cpp                                             */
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

TEST_FORCE_LINK(test_render_object_id)

#include "servers/rendering/render_object_id.h"

namespace TestRenderObjectID {

TEST_CASE("[RenderObjectIDAllocator] IDs are nonzero and unique") {
	RenderObjectIDAllocator allocator;

	ObjectID first_object(uint64_t(1));
	ObjectID second_object(uint64_t(2));
	uint32_t first_id = allocator.acquire(first_object);
	uint32_t second_id = allocator.acquire(second_object);

	CHECK(first_id != 0);
	CHECK(second_id != 0);
	CHECK(first_id != second_id);
	CHECK(allocator.get_object_id(first_id) == first_object);
	CHECK(allocator.get_object_id(second_id) == second_object);
}

TEST_CASE("[RenderObjectIDAllocator] Shared ObjectID shares one render object ID") {
	RenderObjectIDAllocator allocator;

	ObjectID object_id(uint64_t(42));
	uint32_t first_id = allocator.acquire(object_id);
	uint32_t second_id = allocator.acquire(object_id);

	CHECK(first_id == second_id);
	CHECK(allocator.get_group_count() == 1);

	allocator.release(first_id);
	CHECK(allocator.get_group_count() == 1);
	CHECK(allocator.get_object_id(first_id) == object_id);

	allocator.release(second_id);
	CHECK(allocator.get_group_count() == 0);
	CHECK(allocator.get_object_id(first_id).is_null());
}

TEST_CASE("[RenderObjectIDAllocator] Null ObjectID allocates independent IDs") {
	RenderObjectIDAllocator allocator;

	uint32_t first_id = allocator.acquire();
	uint32_t second_id = allocator.acquire();

	CHECK(first_id != 0);
	CHECK(second_id != 0);
	CHECK(first_id != second_id);
	CHECK(allocator.get_object_id(first_id).is_null());
	CHECK(allocator.get_object_id(second_id).is_null());
}

TEST_CASE("[RenderObjectIDAllocator] Released IDs are reused and zero is reserved") {
	RenderObjectIDAllocator allocator;

	ObjectID object_id(uint64_t(7));
	uint32_t first_id = allocator.acquire(object_id);
	allocator.release(first_id);

	uint32_t reused_id = allocator.acquire(ObjectID(uint64_t(8)));
	CHECK(reused_id == first_id);
	CHECK(reused_id != 0);
	CHECK(allocator.get_object_id(reused_id) == ObjectID(uint64_t(8)));

	allocator.release(0);
	allocator.release(reused_id);
	allocator.release(reused_id);
	CHECK(allocator.get_group_count() == 0);
}

} // namespace TestRenderObjectID
