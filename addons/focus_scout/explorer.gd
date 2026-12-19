extends RefCounted
## Bounded exploration of an opted-in fixture's observed keyboard-navigation graph.
## Every outgoing edge starts from a fresh instance; no input is injected globally.

const Driver = preload("res://addons/focus_scout/driver.gd")
const ACTIONS = ["ui_down", "ui_up", "ui_left", "ui_right", "ui_accept", "ui_cancel"]


func explore(host: Node, scene: PackedScene, options: Dictionary = {}) -> Dictionary:
	var stats := _new_stats()
	for name in ["max_depth", "max_states", "max_transitions"]:
		if options.has(name) and typeof(options[name]) != TYPE_INT:
			return _result("error", name + " must be an integer.", stats)
	var max_depth: int = options.get("max_depth", 6)
	var max_states: int = options.get("max_states", 64)
	var max_transitions: int = options.get("max_transitions", 350)
	if max_depth < 0 or max_states < 1 or max_transitions < 0:
		return _result("error", "Require depth >= 0, states >= 1, transitions >= 0.", stats)

	var driver := Driver.new()
	var result := await _search(driver, host, scene, max_depth, max_states, max_transitions, stats)
	await driver.cleanup()
	return result


func _search(driver, host: Node, scene: PackedScene, max_depth: int, max_states: int, max_transitions: int, stats: Dictionary) -> Dictionary:
	var error := await _reset(driver, host, scene, stats)
	if not error.is_empty():
		return _result("error", error, stats)
	var first: Dictionary = driver.observe()
	var first_key: String = first["key"]
	var queue: Array = [{"actions": [], "keys": [first_key]}]
	var seen: Dictionary = {}
	seen[first_key] = true
	stats["states"] = 1
	var head := 0
	var depth_cutoff := false
	while head < queue.size():
		var entry: Dictionary = queue[head]
		head += 1
		var prefix: Array = entry["actions"]
		var keys: Array = entry["keys"]
		if prefix.size() >= max_depth:
			depth_cutoff = true
			continue
		for action in ACTIONS:
			if stats["transitions"] >= max_transitions:
				return _result("bounded", "max_transitions reached with edges untested.", stats)
			# The initial reset already positioned us at the first edge source.
			if stats["transitions"] > 0:
				error = await _restore(driver, host, scene, prefix, keys, stats)
				if not error.is_empty():
					return _result("error", error, stats)
			var before: Dictionary = driver.observe()
			await driver.step(action)
			var after: Dictionary = driver.observe()
			stats["transitions"] += 1
			var path := prefix.duplicate()
			path.append(action)
			stats["deepest"] = maxi(stats["deepest"], path.size())
			# Check EDGES, even when their destination is already in seen.
			if _is_fault(before, after):
				return _witness("fault", _fault_reason(), stats, path, before, after)
			var key: String = after["key"]
			if seen.has(key):
				continue
			if seen.size() >= max_states:
				return _result("bounded", "max_states reached before admitting a new state.", stats)
			seen[key] = true
			stats["states"] = seen.size()
			var child_keys := keys.duplicate()
			child_keys.append(key)
			queue.append({"actions": path, "keys": child_keys})
	if depth_cutoff:
		return _result("bounded", "max_depth reached with boundary states unexpanded.", stats)
	return _result("clear", "Exhausted the reachable observed graph; no matching transition.", stats)


## Replay checks the LAST edge, not whether a similar event happened somewhere earlier.
## Provide expected_before_key and expected_after_key to require the exact saved transition.
## Optional GUI-only on_step(index, action, snapshot, live_texture) runs once for
## the start ("") and once per action. step_delay_ms (0..1200) shows each frame;
## extra real time can change timer-driven fixtures, so keys are still checked.
func replay(host: Node, scene: PackedScene, actions: Array, options: Dictionary = {}) -> Dictionary:
	var stats := _new_stats()
	for action in actions:
		if (typeof(action) != TYPE_STRING and typeof(action) != TYPE_STRING_NAME) or not ACTIONS.has(String(action)):
			return _result("error", "Unsupported action in replay.", stats)
	var on_step := Callable()
	if options.has("on_step"):
		if typeof(options["on_step"]) != TYPE_CALLABLE or not options["on_step"].is_valid():
			return _result("error", "on_step must be a valid Callable.", stats)
		on_step = options["on_step"]
	if options.has("step_delay_ms") and typeof(options["step_delay_ms"]) != TYPE_INT:
		return _result("error", "step_delay_ms must be an integer.", stats)
	var delay_ms := clampi(options.get("step_delay_ms", 0), 0, 1200)
	var with_before := options.has("expected_before_key")
	var with_after := options.has("expected_after_key")
	if with_before != with_after:
		return _result("error", "Supply both expected snapshot keys, or neither.", stats)
	if with_before and (typeof(options["expected_before_key"]) != TYPE_STRING or typeof(options["expected_after_key"]) != TYPE_STRING):
		return _result("error", "Expected snapshot keys must be strings.", stats)
	var driver := Driver.new()
	var error := await _reset(driver, host, scene, stats)
	if not error.is_empty():
		await driver.cleanup()
		return _result("error", error, stats)
	var after: Dictionary = driver.observe()
	var before := after
	var seen: Dictionary = {}
	seen[after["key"]] = true
	if on_step.is_valid():
		await _present(driver, host, on_step, 0, "", after, delay_ms)
	for i in range(actions.size()):
		var action := String(actions[i])
		# A delayed GUI preview may let a timer fire: record the actual source.
		before = driver.observe()
		await driver.step(action)
		after = driver.observe()
		seen[before["key"]] = true
		seen[after["key"]] = true
		if on_step.is_valid():
			await _present(driver, host, on_step, i + 1, action, after, delay_ms)
	stats["states"] = seen.size()
	stats["transitions"] = actions.size()
	stats["deepest"] = actions.size()
	await driver.cleanup()
	var match_keys: bool = not with_before or (before["key"] == options["expected_before_key"] and after["key"] == options["expected_after_key"])
	if not actions.is_empty() and match_keys and _is_fault(before, after):
		return _witness("fault", _fault_reason(), stats, actions, before, after)
	var reason := "Final edge does not match the fault predicate."
	if not match_keys:
		reason = "Replayed snapshot keys differ from the recorded transition."
	return _witness("no_fault", reason, stats, actions, before, after)


func _present(driver, host: Node, on_step: Callable, index: int, action: String, snapshot: Dictionary, delay_ms: int) -> void:
	# Give the UI a copy; changing a label or report must not alter the oracle.
	on_step.call(index, action, snapshot.duplicate(true), driver.preview_texture())
	if delay_ms > 0 and is_instance_valid(host) and host.is_inside_tree():
		await host.get_tree().create_timer(float(delay_ms) / 1000.0, true, false, true).timeout


func _restore(driver, host: Node, scene: PackedScene, actions: Array, keys: Array, stats: Dictionary) -> String:
	var error := await _reset(driver, host, scene, stats)
	if not error.is_empty():
		return error
	var snapshot: Dictionary = driver.observe()
	if snapshot["key"] != keys[0]:
		return "Initial snapshot changed after reset; cannot explore deterministically."
	for i in range(actions.size()):
		await driver.step(actions[i])
		stats["replayed_actions"] += 1
		snapshot = driver.observe()
		if snapshot["key"] != keys[i + 1]:
			return "Prefix diverged at step %d; cannot explore deterministically." % (i + 1)
	return ""


func _reset(driver, host: Node, scene: PackedScene, stats: Dictionary) -> String:
	stats["resets"] += 1
	if not await driver.reset(host, scene):
		return "Fixture reset failed: " + str(driver.last_error)
	return ""


func _is_fault(before: Dictionary, after: Dictionary) -> bool:
	# Only returning from the last visible modal to an actionable menu qualifies.
	return not before["modals"].is_empty() and after["modals"].is_empty() and after["focus"] == "" and not after["buttons"].is_empty()


func _fault_reason() -> String:
	return "Last modal closed; settled menu has enabled focusable buttons but no focus owner."


func _new_stats() -> Dictionary:
	return {"states": 0, "transitions": 0, "replayed_actions": 0, "resets": 0, "deepest": 0}


func _result(status: String, reason: String, stats: Dictionary) -> Dictionary:
	return {"status": status, "reason": reason, "stats": stats}


func _witness(status: String, reason: String, stats: Dictionary, actions: Array, before: Dictionary, after: Dictionary) -> Dictionary:
	var result := _result(status, reason, stats)
	result["actions"] = actions.duplicate()
	result["before"] = before
	result["after"] = after
	return result
