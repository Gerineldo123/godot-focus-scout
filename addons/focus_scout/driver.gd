@tool
extends RefCounted
## Drives a disposable, explicitly opted-in menu fixture. Input is local to
## its SubViewport; the editor's input system is never used.

const FIXTURE_GROUP := &"focus_scout_fixture"
const MODAL_GROUP := &"focus_scout_modal"
const ACTIONS := [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_accept", &"ui_cancel"]

var last_error := ""

var _viewport: SubViewport
var _root: Control
var _outer_viewport: WeakRef
var _outer_focus: WeakRef


func reset(host: Node, scene: PackedScene) -> bool:
	await cleanup()
	last_error = ""
	if not is_instance_valid(host) or not host.is_inside_tree() or not host.is_node_ready():
		last_error = "The fixture host must be ready and inside the scene tree."
		return false
	if scene == null or not scene.can_instantiate():
		last_error = "No instantiable PackedScene was supplied."
		return false
	var state := scene.get_state()
	if state.get_node_count() < 1 or not FIXTURE_GROUP in state.get_node_groups(0):
		last_error = "The PackedScene root must opt in via the focus_scout_fixture group."
		return false

	var instance := scene.instantiate()
	if not instance is Control:
		last_error = "The opted-in fixture root must be a Control."
		if is_instance_valid(instance):
			instance.free()
		return false

	# Godot may transfer keyboard focus between Viewports in one Window.
	# Preserve the runner's focus across the disposable fixture lifetime.
	var outer := host.get_viewport()
	var owner := outer.gui_get_focus_owner() if outer != null else null
	_outer_viewport = weakref(outer) if outer != null else null
	_outer_focus = weakref(owner) if is_instance_valid(owner) else null
	_viewport = SubViewport.new()
	_viewport.name = "FocusScoutFixtureViewport"
	_viewport.size = Vector2i(
		maxi(2, int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152))),
		maxi(2, int(ProjectSettings.get_setting("display/window/size/viewport_height", 648)))
	)
	_viewport.disable_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_root = instance as Control
	_viewport.add_child(_root)
	host.add_child(_viewport)
	await _settle()
	if not is_instance_valid(_root) or not _root.is_inside_tree() or _root.is_queued_for_deletion():
		last_error = "The fixture root was removed during setup."
		await cleanup()
		return false
	return true


func step(action: String) -> Dictionary:
	if not is_instance_valid(_viewport) or not _viewport.is_inside_tree():
		return observe()
	var input_action := StringName(action)
	if ACTIONS.has(input_action):
		_push_action(input_action, true)
		_push_action(input_action, false)
		await _settle()
	return observe()


func observe() -> Dictionary:
	var focus := ""
	var visible: Array[String] = []
	var modals: Array[String] = []
	var buttons: Array[String] = []
	var extra: Variant = null
	if is_instance_valid(_root) and _root.is_inside_tree() and is_instance_valid(_viewport):
		var owner := _viewport.gui_get_focus_owner()
		if is_instance_valid(owner) and (owner == _root or _root.is_ancestor_of(owner)):
			focus = str(_root.get_path_to(owner))
		_collect(_root, visible, modals, buttons)
		if _root.has_method(&"focus_scout_state_key"):
			extra = _root.call(&"focus_scout_state_key")
	visible.sort()
	modals.sort()
	buttons.sort()
	return {
		"focus": focus,
		"visible": visible,
		"modals": modals,
		"buttons": buttons,
		"key": JSON.stringify([focus, visible, modals, buttons, extra]).sha256_text(),
	}


## A read-only view for human replay; this does not forward pointer or joypad events.
func preview_texture() -> Texture2D:
	return _viewport.get_texture() if is_instance_valid(_viewport) else null


func cleanup() -> void:
	var old_viewport := _viewport
	_viewport = null
	_root = null
	if is_instance_valid(old_viewport):
		var tree := old_viewport.get_tree() if old_viewport.is_inside_tree() else null
		old_viewport.queue_free()
		if tree != null:
			await tree.process_frame
			await tree.process_frame

	if _outer_viewport != null and _outer_focus != null:
		var outer := _outer_viewport.get_ref() as Viewport
		var previous := _outer_focus.get_ref() as Control
		if is_instance_valid(outer) and is_instance_valid(previous) and previous.is_inside_tree() and previous.is_visible_in_tree() and previous.focus_mode != Control.FOCUS_NONE and outer.gui_get_focus_owner() == null:
			previous.grab_focus()
	_outer_viewport = null
	_outer_focus = null


func _settle() -> void:
	if is_instance_valid(_viewport) and _viewport.is_inside_tree():
		var tree := _viewport.get_tree()
		await tree.process_frame
		await tree.process_frame


func _push_action(action: StringName, pressed: bool) -> void:
	if not is_instance_valid(_viewport) or _viewport.is_queued_for_deletion():
		return
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = 1.0 if pressed else 0.0
	_viewport.push_input(event, true)


func _collect(
	node: Node, visible: Array[String], modals: Array[String], buttons: Array[String]
) -> void:
	if node is Control and node.get_viewport() == _viewport and node.is_visible_in_tree():
		var path := str(_root.get_path_to(node))
		visible.append(path)
		if node.is_in_group(MODAL_GROUP):
			modals.append(path)
		if node is BaseButton and not node.disabled and node.focus_mode != Control.FOCUS_NONE:
			buttons.append(path)
	for child in node.get_children():
		_collect(child, visible, modals, buttons)
