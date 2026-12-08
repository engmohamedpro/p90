extends Node
## Visual capture harness: renders the home screen with the real project
## theme and fonts under Xvfb, saves EN and AR screenshots, then quits.
## AR is triggered through the real language button, not a test hook.

const HOME_SCENE := "res://scenes/home_screen.tscn"
const OUT_DIR := "/home/z/my-project/download"

var home: Control


func _ready() -> void:
	home = (load(HOME_SCENE) as PackedScene).instantiate()
	add_child(home)
	await get_tree().create_timer(1.5).timeout
	_shot("home_hud_en.png")

	var lang_button: Button = home.get("language_button")
	lang_button.pressed.emit()
	await get_tree().create_timer(0.8).timeout
	_shot("home_hud_ar.png")

	print("CAPTURE-PASS")
	get_tree().quit(0)


func _shot(file_name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(OUT_DIR + "/" + file_name)
	print("saved: ", file_name, " ", img.get_size())
