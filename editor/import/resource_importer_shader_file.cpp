/**************************************************************************/
/*  resource_importer_shader_file.cpp                                     */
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

#include "resource_importer_shader_file.h"

#include "core/io/file_access.h"
#include "core/io/resource_saver.h"
#include "core/object/callable_mp.h"
#include "editor/editor_node.h"
#include "editor/shader/shader_file_editor_plugin.h"
#include "servers/rendering/rendering_device_binds.h"

String ResourceImporterShaderFile::get_importer_name() const {
	return "glsl";
}

String ResourceImporterShaderFile::get_visible_name() const {
	return "GLSL Shader File";
}

void ResourceImporterShaderFile::get_recognized_extensions(List<String> *p_extensions) const {
	p_extensions->push_back("glsl");
}

String ResourceImporterShaderFile::get_save_extension() const {
	return "res";
}

String ResourceImporterShaderFile::get_resource_type() const {
	return "RDShaderFile";
}

int ResourceImporterShaderFile::get_preset_count() const {
	return 0;
}

String ResourceImporterShaderFile::get_preset_name(int p_idx) const {
	return String();
}

void ResourceImporterShaderFile::get_import_options(const String &p_path, List<ImportOption> *r_options, int p_preset) const {
}

bool ResourceImporterShaderFile::get_option_visibility(const String &p_path, const String &p_option, const HashMap<StringName, Variant> &p_options) const {
	return true;
}

#ifdef RD_ENABLED
static String _resolve_include_path(const String &p_include, const String &p_base_path) {
	if (p_include.is_relative_path()) {
		return p_base_path.path_join(p_include);
	}
	return p_include;
}

static String _include_function(const String &p_path, void *userpointer) {
	Error err;

	String *base_path = (String *)userpointer;

	String include = _resolve_include_path(p_path, *base_path);

	Ref<FileAccess> file_inc = FileAccess::open(include, FileAccess::READ, &err);
	if (err != OK) {
		return String();
	}
	return file_inc->get_as_utf8_string();
}

static String _compute_includes_hash(const String &p_source_text, const String &p_base_path) {
	String hash_input;
	for (const String &line : p_source_text.split("\n")) {
		if (!line.strip_edges().begins_with("#include")) {
			continue;
		}
		String include = line.replace("#include", "").strip_edges();
		if (!include.begins_with("\"") || !include.ends_with("\"")) {
			continue;
		}
		include = include.substr(1, include.length() - 2).strip_edges();
		hash_input += include + "\n";
		Error err;
		Ref<FileAccess> file_inc = FileAccess::open(_resolve_include_path(include, p_base_path), FileAccess::READ, &err);
		if (err == OK && file_inc.is_valid()) {
			hash_input += file_inc->get_as_utf8_string();
		} else {
			hash_input += "<missing>";
		}
		hash_input += "\n";
	}
	return hash_input.md5_text();
}

static bool _has_shader_section(const String &p_source_text) {
	for (const String &line : p_source_text.split("\n")) {
		String stripped = line.strip_edges();
		if (stripped.begins_with("#[") && stripped.ends_with("]")) {
			return true;
		}
	}
	return false;
}

static void _report_shader_import_error(const String &p_source_file) {
	if (!ShaderFileEditor::singleton->is_visible_in_tree()) {
		EditorNode::add_io_error(vformat(TTR("Error importing GLSL shader file: '%s'. Open the file in the filesystem dock in order to see the reason."), p_source_file));
	}
}
#endif // RD_ENABLED

bool ResourceImporterShaderFile::are_import_settings_valid(const String &p_path, const Dictionary &p_meta) const {
#ifdef RD_ENABLED
	Error err;
	Ref<FileAccess> file = FileAccess::open(p_path, FileAccess::READ, &err);
	if (err != OK || file.is_null()) {
		return false;
	}
	String includes_hash = _compute_includes_hash(file->get_as_utf8_string(), p_path.get_base_dir());
	String stored_path = ResourceFormatImporter::get_singleton()->get_import_base_path(p_path) + ".includes.md5";
	Ref<FileAccess> stored_file = FileAccess::open(stored_path, FileAccess::READ, &err);
	if (err != OK || stored_file.is_null()) {
		return false;
	}
	return stored_file->get_as_utf8_string().strip_edges() == includes_hash;
#else
	return true;
#endif // RD_ENABLED
}

Error ResourceImporterShaderFile::import(ResourceUID::ID p_source_id, const String &p_source_file, const String &p_save_path, const HashMap<StringName, Variant> &p_options, List<String> *r_platform_variants, List<String> *r_gen_files, Variant *r_metadata) {
#ifdef RD_ENABLED
	Error err;
	Ref<FileAccess> file = FileAccess::open(p_source_file, FileAccess::READ, &err);
	ERR_FAIL_COND_V(err != OK, ERR_CANT_OPEN);
	ERR_FAIL_COND_V(file.is_null(), ERR_CANT_OPEN);

	String file_txt = file->get_as_utf8_string();
	String base_path = p_source_file.get_base_dir();
	// Hash before compiling, so an include edited during the import still triggers a reimport.
	String includes_hash = _compute_includes_hash(file_txt, base_path);
	Ref<RDShaderFile> shader_file;
	shader_file.instantiate();
	if (_has_shader_section(file_txt)) {
		err = shader_file->parse_versions_from_text(file_txt, "", _include_function, &base_path);

		if (err != OK) {
			shader_file->print_errors(p_source_file);
			callable_mp_static(&_report_shader_import_error).call_deferred(p_source_file);
		}
	}

	ResourceSaver::save(shader_file, p_save_path + ".res");

	Ref<FileAccess> hash_file = FileAccess::open(p_save_path + ".includes.md5", FileAccess::WRITE, &err);
	if (hash_file.is_valid()) {
		hash_file->store_string(includes_hash);
	}

	return OK;
#else
	ERR_FAIL_V_MSG(ERR_CANT_OPEN, "RenderingDevice not available.");
#endif // RD_ENABLED
}
