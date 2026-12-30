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

#include "core/object/class_db.h"
#include "scene/resources/compositor.h"
#include "servers/rendering/render_object_id.h"
#include "servers/rendering/renderer_rd/forward_clustered/render_object_data_table.h"
#include "servers/rendering/renderer_rd/storage_rd/render_object_data_view_state.h"
#include "servers/rendering/renderer_scene_cull.h"
#include "servers/rendering/rendering_server.h"
#include "servers/rendering/storage/compositor_storage.h"

namespace TestRenderObjectID {

static RID _create_test_mesh() {
	return RenderingServer::get_singleton()->mesh_create();
}

static void _clear_instance_data(RID p_instance) {
	RenderingServer *rs = RenderingServer::get_singleton();
	rs->instance_set_base(p_instance, RID());
}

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

TEST_CASE("[RenderObjectIDAllocator] High-water mark is monotonic") {
	RenderObjectIDAllocator allocator;
	CHECK(allocator.get_id_high_water() == 0);

	uint32_t first = allocator.acquire();
	uint32_t second = allocator.acquire();
	CHECK(first != 0);
	CHECK(second != 0);
	CHECK(allocator.get_id_high_water() == MAX(first, second));

	uint32_t highest = MAX(first, second);
	allocator.release(highest);
	CHECK(allocator.get_id_high_water() == highest);

	uint32_t reused = allocator.acquire();
	CHECK(reused == highest);
	CHECK(allocator.get_id_high_water() == highest);
}

TEST_CASE("[RenderObjectIDAllocator] Null ObjectID groups use group count transitions") {
	RenderObjectIDAllocator allocator;

	uint32_t first = allocator.acquire();
	CHECK(allocator.get_group_count() == 1);
	uint32_t second = allocator.acquire();
	CHECK(first != second);
	CHECK(allocator.get_group_count() == 2);
	CHECK(allocator.get_object_id(first).is_null());

	allocator.release(first);
	CHECK(allocator.get_group_count() == 1);
	allocator.release(second);
	CHECK(allocator.get_group_count() == 0);
}

TEST_CASE("[RenderObjectDataTable] Capacity helper exact boundaries") {
	CHECK(RenderObjectDataTable::capacity_for_limit(0) == 0);
	CHECK(RenderObjectDataTable::capacity_for_limit(1) == 1);
	CHECK(RenderObjectDataTable::capacity_for_limit(2) == 2);
	CHECK(RenderObjectDataTable::capacity_for_limit(3) == 4);
	CHECK(RenderObjectDataTable::capacity_for_limit(4) == 4);
	CHECK(RenderObjectDataTable::capacity_for_limit(5) == 8);
	CHECK(RenderObjectDataTable::capacity_for_limit(134217728u) == 134217728u);
	CHECK(RenderObjectDataTable::capacity_for_limit(134217729u) == 0);
	CHECK(RenderObjectDataTable::capacity_for_limit(UINT32_MAX) == 0);
	CHECK(RenderObjectDataTable::MAX_RECORDS == 134217728u);
	CHECK(RenderObjectDataTable::capacity_for_limit(RenderObjectDataTable::MAX_RECORDS) == RenderObjectDataTable::MAX_RECORDS);
	CHECK(RenderObjectDataTable::supported_shadow_limit(RenderObjectDataTable::MAX_RECORDS) == RenderObjectDataTable::MAX_RECORDS);
	CHECK(RenderObjectDataTable::supported_shadow_limit(RenderObjectDataTable::MAX_RECORDS + 1) == 0);
	CHECK(RenderObjectDataTable::supported_shadow_limit(UINT32_MAX) == 0);

	// The boundary itself is accepted (without allocating a 2 GiB test vector),
	// while larger limits are rejected before grow_to_limit can resize.
	RenderObjectDataTable growth_table;
	growth_table.hook_received = true;
	growth_table.grow_to_limit(RenderObjectDataTable::MAX_RECORDS + 1);
	CHECK(growth_table.get_shadow_size() == 0);
	growth_table.grow_to_limit(UINT32_MAX);
	CHECK(growth_table.get_shadow_size() == 0);
	growth_table.grow_to_limit(4);
	CHECK(growth_table.get_shadow_size() == 4);

	// High-water off-by-one boundaries and limit overflow.
	CHECK(RendererSceneCull::render_object_id_limit_for_high_water(0) == 1);
	CHECK(RendererSceneCull::render_object_id_limit_for_high_water(3) == 4);
	CHECK(RenderObjectDataTable::capacity_for_limit(RendererSceneCull::render_object_id_limit_for_high_water(3)) == 4);
	CHECK(RendererSceneCull::render_object_id_limit_for_high_water(4) == 5);
	CHECK(RenderObjectDataTable::capacity_for_limit(RendererSceneCull::render_object_id_limit_for_high_water(4)) == 8);
	CHECK(RendererSceneCull::render_object_id_limit_for_high_water(UINT32_MAX - 1) == UINT32_MAX);
	CHECK(RendererSceneCull::render_object_id_limit_for_high_water(UINT32_MAX) == 0);
	CHECK(RenderObjectDataTable::capacity_for_limit(RendererSceneCull::render_object_id_limit_for_high_water(UINT32_MAX)) == 0);
}

TEST_CASE("[RenderObjectDataTable] Shadow growth, dirty range, and uploads") {
	RenderObjectDataTable table;
	CHECK(table.upload_call_count == 0);
	CHECK(table.uploaded_bytes == 0);
	CHECK(table.get_shadow_size() == 0);
	CHECK_FALSE(table.has_dirty());
	CHECK_FALSE(table.has_deferred_dirty());

	table.grow_to_limit(16);
	CHECK(table.get_shadow_size() == 0);

	table.mark_changed(3, Vector4i(1, 2, 3, 4), true);
	CHECK(table.hook_received);
	CHECK(table.get_shadow_size() == 4);
	CHECK(table.get_record(0) == Vector4i());
	CHECK(table.get_record(2) == Vector4i());
	CHECK(table.get_record(3) == Vector4i(1, 2, 3, 4));
	CHECK(table.has_dirty());
	CHECK(table.get_dirty_min() == 3);
	CHECK(table.get_dirty_max() == 3);

	uint32_t first = 0;
	uint32_t count = 0;
	CHECK(table.get_next_dirty_upload(first, count));
	CHECK(first == 3);
	CHECK(count == 1);
	table.finish_upload(true, count);
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);
	CHECK_FALSE(table.has_dirty());
	CHECK_FALSE(table.get_next_dirty_upload(first, count));
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);

	table.mark_changed(1, Vector4i(9, 0, 0, 0), true);
	table.mark_changed(6, Vector4i(0, 8, 0, 0), true);
	CHECK(table.get_shadow_size() == 7);
	CHECK(table.get_record(4) == Vector4i());
	CHECK(table.get_next_dirty_upload(first, count));
	CHECK(first == 1);
	CHECK(count == 6);

	table.finish_upload(false, count);
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);
	CHECK(table.has_dirty());

	table.grow_to_limit(10);
	CHECK(table.get_shadow_size() == 10);
	CHECK(table.get_record(6) == Vector4i(0, 8, 0, 0));
	CHECK(table.get_record(9) == Vector4i());

	CHECK(table.get_full_upload_range(10, first, count));
	CHECK(first == 1);
	CHECK(count == 6);
	table.finish_upload(false, count);
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);
	CHECK(table.has_dirty());

	table.finish_upload(true, count);
	CHECK(table.get_upload_call_count() == 2);
	CHECK(table.get_uploaded_bytes() == 16 + 6 * 16);
	CHECK_FALSE(table.has_dirty());

	table.mark_changed(3, Vector4i(), true);
	CHECK(table.get_record(3) == Vector4i());
	CHECK(table.has_dirty());
	table.mark_changed(1, Vector4i(), true);
	table.mark_changed(6, Vector4i(), false);
	CHECK(table.get_record(6) == Vector4i());
	CHECK_FALSE(table.get_full_upload_range(10, first, count));

	// UINT32_MAX and out-of-range IDs cannot be represented by a valid buffer.
	const uint32_t shadow_size = table.get_shadow_size();
	table.clear_dirty();
	table.mark_changed(UINT32_MAX, Vector4i(99, 99, 99, 99), true);
	table.mark_changed(RenderObjectDataTable::MAX_RECORDS, Vector4i(88, 88, 88, 88), true);
	CHECK(table.get_shadow_size() == shadow_size);
	CHECK_FALSE(table.has_dirty());
	CHECK_FALSE(table.has_deferred_dirty());
}

TEST_CASE("[RenderObjectDataTable] Deferred callback changes and frame upload gate") {
	RenderObjectDataTable table;
	RenderObjectDataUploadGate gate;

	// Main-thread changes can upload in frame 10.
	table.mark_changed(2, Vector4i(10, 0, 0, 0), true, false, 9);
	CHECK(table.has_dirty());
	CHECK_FALSE(table.has_deferred_dirty());
	CHECK(gate.can_upload(10));
	CHECK_FALSE(gate.is_failed(10));
	CHECK(complete_render_object_data_upload(table, gate, 10, 1, true));
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);

	// Unchanged frame 11 does no upload and keeps exact counters.
	uint32_t first = 0;
	uint32_t count = 0;
	CHECK_FALSE(table.has_dirty());
	CHECK_FALSE(table.get_next_dirty_upload(first, count));
	CHECK(gate.can_upload(11));
	gate.record_attempt(11, true);
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);

	// Callback changes in frame 11 stay deferred even if another viewport renders.
	table.mark_changed(2, Vector4i(20, 0, 0, 0), true, true, 11);
	CHECK(table.has_deferred_dirty());
	CHECK_FALSE(table.has_dirty());
	CHECK(table.get_record(2) == Vector4i(10, 0, 0, 0));
	table.promote_deferred_dirty(11);
	CHECK(table.has_deferred_dirty());
	CHECK_FALSE(gate.can_upload(11));

	// Frame 12 promotes deferred changes and uploads them once.
	table.promote_deferred_dirty(12);
	CHECK_FALSE(table.has_deferred_dirty());
	CHECK(table.has_dirty());
	CHECK(table.get_record(2) == Vector4i(20, 0, 0, 0));
	CHECK(gate.can_upload(12));
	CHECK(table.get_next_dirty_upload(first, count));
	CHECK(first == 2);
	CHECK(count == 1);

	// The dummy --test renderer has no RenderingDevice, so GPU create/clear/upload
	// failures cannot be injected directly. These helpers are the exact decision
	// functions called by RenderForwardClustered::_update_render_object_data().
	CHECK_FALSE(complete_render_object_data_upload(table, gate, 12, count, false));
	CHECK(table.has_dirty());
	CHECK(gate.is_failed(12));
	CHECK_FALSE(gate.can_upload(12));
	CHECK(table.get_upload_call_count() == 1);
	CHECK(table.get_uploaded_bytes() == 16);
	RenderObjectDataViewState view_state;
	view_state.set(RID::from_uint64(1), 8, true);
	view_state.set(RID(), 0, false);
	CHECK_FALSE(view_state.has_buffer());
	CHECK_FALSE(view_state.get_buffer().is_valid());
	CHECK(view_state.get_record_count() == 0);

	CHECK_FALSE(gate.is_failed(13));
	CHECK(gate.can_upload(13));
	CHECK(table.get_next_dirty_upload(first, count));
	CHECK(complete_render_object_data_upload(table, gate, 13, count, true));
	CHECK_FALSE(table.has_dirty());
	CHECK(table.get_upload_call_count() == 2);
	CHECK(table.get_uploaded_bytes() == 16 + 16);

	// Allocation/capacity failure marks the frame failed until the next frame.
	RenderObjectDataUploadGate failure_gate;
	fail_render_object_data_frame(failure_gate, 20);
	CHECK(failure_gate.is_failed(20));
	CHECK_FALSE(failure_gate.can_upload(20));
	CHECK_FALSE(failure_gate.is_failed(21));
	CHECK(failure_gate.can_upload(21));

	// Unrequested frames never upload even with pending deferred work.
	table.mark_changed(2, Vector4i(30, 0, 0, 0), true, true, 14);
	table.promote_deferred_dirty(15);
	CHECK(table.has_dirty());
	CHECK(table.get_upload_call_count() == 2);
	CHECK(table.get_uploaded_bytes() == 32);
}

TEST_CASE("[RenderObjectDataTable] View update ordering before old buffer free") {
	struct FakeView {
		RID buffer;
		bool requested = false;
		bool updated = false;
		uint32_t capacity = 0;
		RID get_render_object_data_buffer() const { return requested ? buffer : RID(); }
	};

	RID old_buffer = RID::from_uint64(10);
	RID new_buffer = RID::from_uint64(11);
	FakeView current;
	current.buffer = old_buffer;
	current.requested = true;
	FakeView other_requesting;
	other_requesting.buffer = old_buffer;
	other_requesting.requested = true;
	FakeView other_unrequested;
	other_unrequested.buffer = RID::from_uint64(12);
	other_unrequested.requested = false;

	HashSet<FakeView *> views;
	views.insert(&current);
	views.insert(&other_requesting);
	views.insert(&other_unrequested);

	bool free_called = false;
	bool update_after_free = false;
	bool all_updated_before_free = false;
	auto update = [&](FakeView *p_view, RID p_buffer, uint32_t p_capacity) {
		if (free_called) {
			update_after_free = true;
		}
		p_view->buffer = p_buffer;
		p_view->requested = true;
		p_view->capacity = p_capacity;
		p_view->updated = true;
	};
	auto free_old = [&](RID p_old_buffer) {
		free_called = true;
		all_updated_before_free = p_old_buffer == old_buffer && current.buffer == new_buffer && other_requesting.buffer == new_buffer && other_unrequested.buffer == RID::from_uint64(12);
	};
	commit_render_object_data_view_states(old_buffer, new_buffer, 8, &current, views, update, free_old);
	CHECK(free_called);
	CHECK_FALSE(update_after_free);
	CHECK(all_updated_before_free);
	CHECK(current.updated);
	CHECK(other_requesting.updated);
	CHECK_FALSE(other_unrequested.updated);
	CHECK(current.capacity == 8);
	CHECK(other_requesting.capacity == 8);

	// Without an old buffer only the current view is updated and nothing is freed.
	FakeView current_no_old;
	bool free_called_no_old = false;
	current_no_old.buffer = RID();
	commit_render_object_data_view_states(RID(), new_buffer, 8, &current_no_old, views, [](FakeView *p_view, RID p_buffer, uint32_t p_capacity) {
				p_view->buffer = p_buffer;
				p_view->requested = true;
				p_view->capacity = p_capacity;
				p_view->updated = true; }, [&](RID) { free_called_no_old = true; });
	CHECK(current_no_old.updated);
	CHECK(current_no_old.buffer == new_buffer);
	CHECK_FALSE(free_called_no_old);
}

TEST_CASE("[RenderObjectDataTable] View state and reflection probe exclusion") {
	RenderObjectDataViewState state;
	CHECK_FALSE(state.has_buffer());
	CHECK_FALSE(state.get_buffer().is_valid());
	CHECK(state.get_record_count() == 0);

	RID buffer = RID::from_uint64(123);
	state.set(buffer, 7, true);
	CHECK(state.has_buffer());
	CHECK(state.get_buffer() == buffer);
	CHECK(state.get_record_count() == 7);

	state.set(buffer, 7, false);
	CHECK_FALSE(state.has_buffer());
	CHECK_FALSE(state.get_buffer().is_valid());
	CHECK(state.get_record_count() == 0);

	state.set(RID(), 7, true);
	CHECK_FALSE(state.has_buffer());
	CHECK_FALSE(state.get_buffer().is_valid());
	CHECK(state.get_record_count() == 0);

	CHECK(render_object_data_view_requested(true, false, true));
	CHECK_FALSE(render_object_data_view_requested(false, false, true));
	CHECK_FALSE(render_object_data_view_requested(true, true, true));
	CHECK_FALSE(render_object_data_view_requested(true, false, false));

	// Reflection probe path clears the view state in _update_render_object_data().
	RenderObjectDataViewState probe_state;
	probe_state.set(RID::from_uint64(9), 4, true);
	bool probe_requested = render_object_data_view_requested(true, true, true);
	CHECK_FALSE(probe_requested);
	if (!probe_requested) {
		probe_state.set(RID(), 0, false);
	}
	CHECK_FALSE(probe_state.has_buffer());
	CHECK_FALSE(probe_state.get_buffer().is_valid());
	CHECK(probe_state.get_record_count() == 0);
}

TEST_CASE("[RendererSceneCull] Render object data pending, grouping, and release rules") {
	RenderingServer *rs = RenderingServer::get_singleton();
	REQUIRE(rs != nullptr);

	RID mesh = _create_test_mesh();

	// Pending data before base assignment seeds the group created by that instance.
	RID instance = rs->instance_create();
	CHECK(rs->instance_get_render_object_id(instance) == 0);
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i());
	rs->instance_set_render_object_data(instance, Vector4i(5, 6, 7, 8));
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i(5, 6, 7, 8));

	rs->instance_set_base(instance, mesh);
	uint32_t first_id = rs->instance_get_render_object_id(instance);
	CHECK(first_id != 0);
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i(5, 6, 7, 8));

	// Non-geometry instance with the same attached ObjectID cannot update the group.
	ObjectID shared_object(uint64_t(0x1001));
	rs->instance_attach_object_instance_id(instance, shared_object);
	CHECK(rs->instance_get_render_object_id(instance) != 0);
	RID non_geometry = rs->instance_create();
	rs->instance_attach_object_instance_id(non_geometry, shared_object);
	CHECK(rs->instance_get_render_object_id(non_geometry) == 0);
	rs->instance_set_render_object_data(non_geometry, Vector4i(9, 9, 9, 9));
	CHECK(rs->instance_get_render_object_data(non_geometry) == Vector4i(9, 9, 9, 9));
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i(5, 6, 7, 8));

	// Group sharing and last-write-wins, with pending caches kept per instance.
	RID second = rs->instance_create();
	rs->instance_attach_object_instance_id(second, shared_object);
	rs->instance_set_base(second, mesh);
	CHECK(rs->instance_get_render_object_id(second) == rs->instance_get_render_object_id(instance));
	rs->instance_set_render_object_data(second, Vector4i(1, 2, 3, 4));
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i(1, 2, 3, 4));
	rs->instance_set_render_object_data(instance, Vector4i(5, 6, 7, 8));
	CHECK(rs->instance_get_render_object_data(second) == Vector4i(5, 6, 7, 8));

	// Removing one member keeps the shared record; removing the last clears it.
	_clear_instance_data(second);
	CHECK(rs->instance_get_render_object_data(instance) == Vector4i(5, 6, 7, 8));
	rs->instance_set_base(second, mesh);
	CHECK(rs->instance_get_render_object_data(second) == Vector4i(5, 6, 7, 8));

	_clear_instance_data(instance);
	CHECK(rs->instance_get_render_object_data(second) == Vector4i(5, 6, 7, 8));
	_clear_instance_data(second);
	CHECK(rs->instance_get_render_object_data(second) == Vector4i(1, 2, 3, 4));

	// Re-adding uses this instance's pending value (the last value it wrote).
	rs->instance_set_base(second, mesh);
	uint32_t recreated_id = rs->instance_get_render_object_id(second);
	CHECK(recreated_id != 0);
	CHECK(rs->instance_get_render_object_data(second) == Vector4i(1, 2, 3, 4));
	_clear_instance_data(second);

	// Reused ID starts from zero when the acquiring instance has no pending data.
	uint32_t released_id = recreated_id;
	rs->instance_set_base(instance, mesh);
	CHECK(rs->instance_get_render_object_id(instance) == released_id);
	rs->instance_set_render_object_data(instance, Vector4i(4, 4, 4, 4));
	_clear_instance_data(instance);
	RID fresh = rs->instance_create();
	rs->instance_set_base(fresh, mesh);
	CHECK(rs->instance_get_render_object_id(fresh) == released_id);
	CHECK(rs->instance_get_render_object_data(fresh) == Vector4i());
	_clear_instance_data(fresh);

	// Active ObjectID reassignment joins an existing group without applying pending data,
	// then splitting off seeds a new group from the moving instance's pending cache.
	RID group_a = rs->instance_create();
	RID group_b = rs->instance_create();
	ObjectID object_a(uint64_t(0x2001));
	ObjectID object_b(uint64_t(0x2002));
	ObjectID object_c(uint64_t(0x2003));
	rs->instance_attach_object_instance_id(group_a, object_a);
	rs->instance_set_base(group_a, mesh);
	rs->instance_attach_object_instance_id(group_b, object_b);
	rs->instance_set_base(group_b, mesh);
	rs->instance_set_render_object_data(group_a, Vector4i(11, 0, 0, 0));
	rs->instance_set_render_object_data(group_b, Vector4i(22, 0, 0, 0));
	CHECK(rs->instance_get_render_object_id(group_a) != rs->instance_get_render_object_id(group_b));

	rs->instance_attach_object_instance_id(group_b, object_a);
	CHECK(rs->instance_get_render_object_id(group_b) == rs->instance_get_render_object_id(group_a));
	CHECK(rs->instance_get_render_object_data(group_b) == Vector4i(11, 0, 0, 0));

	rs->instance_attach_object_instance_id(group_b, object_c);
	CHECK(rs->instance_get_render_object_id(group_b) != rs->instance_get_render_object_id(group_a));
	CHECK(rs->instance_get_render_object_data(group_a) == Vector4i(11, 0, 0, 0));
	CHECK(rs->instance_get_render_object_data(group_b) == Vector4i(22, 0, 0, 0));

	// Live null-ObjectID groups remain independent.
	RID standalone = rs->instance_create();
	rs->instance_set_base(standalone, mesh);
	uint32_t standalone_id = rs->instance_get_render_object_id(standalone);
	CHECK(standalone_id != 0);
	rs->instance_set_render_object_data(standalone, Vector4i(31, 32, 33, 34));
	CHECK(rs->instance_get_render_object_data(standalone) == Vector4i(31, 32, 33, 34));

	rs->free_rid(standalone);
	rs->free_rid(group_b);
	rs->free_rid(group_a);
	rs->free_rid(fresh);
	rs->free_rid(second);
	rs->free_rid(non_geometry);
	rs->free_rid(instance);
	rs->free_rid(mesh);
}

TEST_CASE("[RendererSceneCull] Freeing an instance clears active and pending data") {
	RenderingServer *rs = RenderingServer::get_singleton();
	REQUIRE(rs != nullptr);
	RendererSceneCull *cull = RendererSceneCull::singleton;
	REQUIRE(cull != nullptr);

	RID mesh = _create_test_mesh();
	RID geometry = rs->instance_create();
	rs->instance_set_base(geometry, mesh);
	rs->instance_set_render_object_data(geometry, Vector4i(1, 2, 3, 4));
	uint32_t id = rs->instance_get_render_object_id(geometry);
	CHECK(id != 0);
	CHECK(cull->render_object_data_records.has(id));
	CHECK(cull->render_object_data_pending.has(geometry));

	rs->free_rid(geometry);
	CHECK_FALSE(cull->render_object_data_records.has(id));
	CHECK_FALSE(cull->render_object_data_pending.has(geometry));

	RID non_geometry = rs->instance_create();
	rs->instance_set_render_object_data(non_geometry, Vector4i(5, 6, 7, 8));
	CHECK(cull->render_object_data_pending.has(non_geometry));
	rs->free_rid(non_geometry);
	CHECK_FALSE(cull->render_object_data_pending.has(non_geometry));

	ERR_PRINT_OFF;
	rs->instance_set_render_object_data(RID(), Vector4i(1, 2, 3, 4));
	CHECK(rs->instance_get_render_object_data(RID()) == Vector4i());
	ERR_PRINT_ON;

	rs->free_rid(mesh);
}

static bool _has_property(const List<PropertyInfo> &p_properties, const String &p_name) {
	for (const PropertyInfo &info : p_properties) {
		if (info.name == p_name) {
			return true;
		}
	}
	return false;
}

TEST_CASE("[SurfaceBuffers] CompositorEffect flag, property, and accessors") {
	CHECK(static_cast<uint32_t>(RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_SURFACE_BUFFERS) == 32u);

	RenderingServer *rs = RenderingServer::get_singleton();
	REQUIRE(rs != nullptr);
	RendererCompositorStorage *storage = RendererCompositorStorage::get_singleton();
	REQUIRE(storage != nullptr);

	Ref<CompositorEffect> effect;
	effect.instantiate();
	REQUIRE(effect.is_valid());

	CHECK_FALSE(effect->get_needs_surface_buffers());
	CHECK_FALSE(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_SURFACE_BUFFERS));

	effect->set_needs_surface_buffers(true);
	rs->sync();
	CHECK(effect->get_needs_surface_buffers());
	CHECK(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_SURFACE_BUFFERS));

	effect->set_needs_surface_buffers(false);
	rs->sync();
	CHECK_FALSE(effect->get_needs_surface_buffers());
	CHECK_FALSE(storage->compositor_effect_get_flag(effect->get_rid(), RSE::COMPOSITOR_EFFECT_FLAG_NEEDS_SURFACE_BUFFERS));

	List<PropertyInfo> properties;
	ClassDB::get_property_list("CompositorEffect", &properties);
	CHECK(_has_property(properties, "needs_surface_buffers"));
	CHECK_FALSE(_has_property(properties, "needs_render_object_id"));
	CHECK_FALSE(_has_property(properties, "needs_render_object_data"));
	CHECK_FALSE(_has_property(properties, "needs_albedo_lighting"));
	CHECK(ClassDB::get_property_setter("CompositorEffect", "needs_surface_buffers") == StringName("set_needs_surface_buffers"));
	CHECK(ClassDB::get_property_getter("CompositorEffect", "needs_surface_buffers") == StringName("get_needs_surface_buffers"));

	const char *surface_accessors[] = {
		"has_render_object_id_texture",
		"get_render_object_id_texture",
		"get_render_object_id_layer",
		"has_albedo_texture",
		"get_albedo_texture",
		"get_albedo_layer",
		"has_lighting_texture",
		"get_lighting_texture",
		"get_lighting_layer",
		"has_render_object_data_buffer",
		"get_render_object_data_buffer",
		"get_render_object_data_record_count",
	};
	for (const char *method : surface_accessors) {
		CHECK(ClassDB::has_method("RenderSceneBuffersRD", method, true));
	}
	effect.unref();
}

} // namespace TestRenderObjectID
