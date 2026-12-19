extends Control


func _ready() -> void:
	$ResumePanel/Dismiss.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if $ResumePanel.visible and event.is_action_pressed(&"ui_cancel"):
		$ResumePanel.hide()
		get_viewport().set_input_as_handled()
