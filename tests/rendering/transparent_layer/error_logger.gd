extends Logger

var _mutex := Mutex.new()
var _errors: Array[String] = []
var _warnings: Array[String] = []


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	var detail := rationale if not rationale.is_empty() else code
	_mutex.lock()
	if error_type == ERROR_TYPE_WARNING:
		_warnings.append("%s at %s (%s:%d)" % [detail, function, file, line])
	else:
		_errors.append("%s at %s (%s:%d)" % [detail, function, file, line])
	_mutex.unlock()


func get_errors() -> Array[String]:
	_mutex.lock()
	var errors: Array[String] = _errors.duplicate()
	_mutex.unlock()
	return errors


func get_warnings() -> Array[String]:
	_mutex.lock()
	var warnings: Array[String] = _warnings.duplicate()
	_mutex.unlock()
	return warnings
