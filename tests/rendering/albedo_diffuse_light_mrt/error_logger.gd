extends Logger

var _mutex := Mutex.new()
var _errors: Array[String] = []


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	if error_type == ERROR_TYPE_WARNING:
		return
	var detail := rationale if not rationale.is_empty() else code
	_mutex.lock()
	_errors.append("%s at %s (%s:%d)" % [detail, function, file, line])
	_mutex.unlock()


func get_errors() -> Array[String]:
	_mutex.lock()
	var errors: Array[String] = _errors.duplicate()
	_mutex.unlock()
	return errors
