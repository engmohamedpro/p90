extends PanelContainer
class_name Plus90PlayerCard
@export var player_name="A. STRIKER"
@export_range(1,99) var rating=91
@export var player_position: String = "ST"
@export var rarity="ELITE"
func _ready()->void:
 custom_minimum_size=Vector2(250,340)
 var frame=StyleBoxFlat.new()
 frame.bg_color=Color("#151D23")
 frame.border_color=Color("#E2B84B") if rarity=="ELITE" else Color("#C4CDD3")
 frame.set_border_width_all(2)
 frame.set_corner_radius_all(16)
 add_theme_stylebox_override("panel",frame)
 var v=VBoxContainer.new()
 add_child(v)
 var top=HBoxContainer.new()
 v.add_child(top)
 var score=Label.new()
 score.text=str(rating)
 score.add_theme_font_size_override("font_size",42)
 score.add_theme_color_override("font_color",Color("#E2B84B"))
 top.add_child(score)
 var spacer=Control.new()
 spacer.size_flags_horizontal=Control.SIZE_EXPAND_FILL
 top.add_child(spacer)
 var pos=Label.new()
 pos.text=player_position
 top.add_child(pos)
 var portrait=TextureRect.new()
 portrait.texture=load("res://assets/branding/player.svg")
 portrait.custom_minimum_size=Vector2(0,170)
 portrait.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
 portrait.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT
 v.add_child(portrait)
 var name=Label.new()
 name.text=player_name
 name.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
 name.add_theme_font_size_override("font_size",22)
 v.add_child(name)
 var stats=Label.new()
 stats.text="PAC 92    SHO 89    PAS 84"
 stats.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
 stats.add_theme_color_override("font_color",Color("#AAB4BC"))
 v.add_child(stats)
