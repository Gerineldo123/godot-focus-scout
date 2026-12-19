extends SceneTree
## After an initial godot --headless --import, run: godot --headless --path . --script res://tests/integration.gd

const Explorer = preload("res://addons/focus_scout/explorer.gd")
const BROKEN = preload("res://demo/broken.tscn")
const FIXED = preload("res://demo/fixed.tscn")
const ALTERNATE = preload("res://tests/alternate.tscn")
const NOT_OPTED_IN = preload("res://tests/not_opted_in.tscn")

class InputSentinel extends Button:
	var action_count := 0

	func _input(event: InputEvent) -> void:
		if event is InputEventAction:
			action_count += 1


var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var host := Node.new()
	root.add_child(host)
	var explorer := Explorer.new()
	var safe_button := InputSentinel.new()
	safe_button.text = "Host input sentinel"
	root.add_child(safe_button)
	safe_button.grab_focus()
	var host_probe := InputEventAction.new()
	host_probe.action = &"ui_right"
	host_probe.pressed = true
	host_probe.strength = 1.0
	root.push_input(host_probe, true)
	_check(safe_button.action_count == 1, "positive control: host window receives local synthetic input")
	safe_button.action_count = 0

	var broken: Dictionary = await explorer.explore(host, BROKEN)
	_expect_status(broken, "fault", "broken fixture")
	var actions: Array = broken.get("actions", [])
	_check(actions.size() == 3, "broken fixture: shortest route has exactly three edges")
	_check(actions.slice(0, 2) == ["ui_down", "ui_accept"], "broken fixture: first navigate to modal opener")
	var before: Dictionary = broken.get("before", {})
	var after: Dictionary = broken.get("after", {})
	_check(not before.get("modals", []).is_empty(), "fault starts with a visible modal")
	_check(not before.get("focus", "").is_empty(), "modal had a focus owner before dismissal")
	_check(after.get("modals", ["missing"]).is_empty(), "fault ends with the last modal closed")
	_check(after.get("focus", "missing") == "", "fault ends without a focus owner")
	_check(not after.get("buttons", []).is_empty(), "fault leaves enabled focusable menu buttons")

	var shallow: Dictionary = await explorer.explore(host, BROKEN, {"max_depth": 2})
	_expect_status(shallow, "bounded", "depth cutoff below shortest fault")
	_check(shallow.get("stats", {}).get("deepest", -1) == 2, "depth cutoff respected")

	var state_cap: Dictionary = await explorer.explore(host, BROKEN, {"max_states": 1})
	_expect_status(state_cap, "bounded", "state cutoff")
	_check(state_cap.get("stats", {}).get("states", -1) == 1, "state cutoff respected")

	var edge_cap: Dictionary = await explorer.explore(host, BROKEN, {"max_transitions": 1})
	_expect_status(edge_cap, "bounded", "transition cutoff")
	_check(edge_cap.get("stats", {}).get("transitions", -1) == 1, "transition cutoff respected")

	var keys := {"expected_before_key": before.get("key", ""), "expected_after_key": after.get("key", "")}
	var replayed: Dictionary = await explorer.replay(host, BROKEN, actions, keys)
	_expect_status(replayed, "fault", "exact replay")
	_check(replayed.get("actions", []) == actions, "replay returns same action list")
	_check(replayed.get("before", {}) == before and replayed.get("after", {}) == after, "replay reproduces both recorded snapshots")

	var truncated: Dictionary = await explorer.replay(host, BROKEN, actions.slice(0, 2), keys)
	_expect_status(truncated, "no_fault", "truncated replay with recorded keys")
	var truncated_without_keys: Dictionary = await explorer.replay(host, BROKEN, actions.slice(0, 2))
	_expect_status(truncated_without_keys, "no_fault", "truncated replay without recorded keys")
	_check(not truncated_without_keys.get("after", {}).get("modals", []).is_empty(), "truncation stops at the open modal")
	var extended_actions := actions.duplicate()
	extended_actions.append("ui_cancel")
	var extended: Dictionary = await explorer.replay(host, BROKEN, extended_actions)
	_expect_status(extended, "no_fault", "replay only tests final edge, not earlier fault")

	var mismatched: Dictionary = await explorer.replay(host, BROKEN, actions, {
		"expected_before_key": before.get("key", ""),
		"expected_after_key": "different recorded key",
	})
	_expect_status(mismatched, "no_fault", "replay with incorrect fingerprint")

	var fixed: Dictionary = await explorer.explore(host, FIXED)
	_expect_status(fixed, "clear", "fixed fixture explores to exhaustion")
	var fixed_replay: Dictionary = await explorer.replay(host, FIXED, actions)
	_expect_status(fixed_replay, "no_fault", "same sequence on fixed fixture")
	_check(fixed_replay.get("after", {}).get("focus", "") == "Card/Content/Settings", "fixed fixture restores focus to the modal opener")

	var alternate: Dictionary = await explorer.explore(host, ALTERNATE)
	_expect_status(alternate, "fault", "alternate fixture")
	_check(alternate.get("actions", []) == ["ui_cancel"], "alternate fixture has its own one-edge shortest route")
	_check(alternate.get("before", {}).get("focus", "") == "ResumePanel/Dismiss", "alternate starts within its modal")
	_check(alternate.get("after", {}).get("buttons", []) == ["Continue"], "alternate exposes its own actionable button")

	var rejected: Dictionary = await explorer.explore(host, NOT_OPTED_IN)
	_expect_status(rejected, "error", "root without fixture opt-in")
	var rejected_replay: Dictionary = await explorer.replay(host, NOT_OPTED_IN, ["ui_accept"])
	_expect_status(rejected_replay, "error", "replay without fixture opt-in")
	_check(not Engine.has_meta(&"focus_scout_untrusted_init"), "non-opted-in scene never instantiated")
	_check(not Engine.has_meta(&"focus_scout_untrusted_ready"), "non-opted-in scene never entered the tree")

	_check(host.get_child_count() == 0, "every run removes its disposable viewport")
	_check(safe_button.action_count == 0, "fixture input never reaches the host window")
	_check(root.gui_get_focus_owner() == safe_button, "outer window focus restored after fixture cleanup")
	if _failures == 0:
		print("PASS: Focus Scout integration checks")
	else:
		printerr("FAIL: %d Focus Scout integration check(s)" % _failures)
	quit(1 if _failures else 0)


func _expect_status(result: Dictionary, expected: String, context: String) -> void:
	_check(result.get("status", "") == expected, "%s expected %s; got %s" % [context, expected, result])


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: ", message)
