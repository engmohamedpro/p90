extends ConfirmationDialog
class_name Plus90YesNoDialog
## Reusable two-choice confirmation dialog.
## Connect yes_selected for the destructive/confirm action; No only dismisses.

signal yes_selected
signal no_selected

func _ready() -> void:
        confirmed.connect(_on_yes)
        canceled.connect(_on_no)
        add_theme_font_size_override("font_size", 14)
        get_ok_button().custom_minimum_size = Vector2(112, 44)
        get_cancel_button().custom_minimum_size = Vector2(112, 44)


func configure(dialog_title: String, message: String, yes_text := "YES", no_text := "NO") -> void:
        title = dialog_title
        dialog_text = message
        ok_button_text = yes_text
        cancel_button_text = no_text


func _on_yes() -> void:
        yes_selected.emit()


func _on_no() -> void:
        no_selected.emit()
