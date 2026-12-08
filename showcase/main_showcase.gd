extends Control
const Card=preload("res://components/player_card.gd")
var loc=Plus90Localization.new()
var lang:Button
func _ready()->void:
 theme=Plus90Theme.build()
 loc.locale_changed.connect(_refresh)
 var bg=TextureRect.new()
 bg.texture=load("res://assets/backgrounds/stadium.svg")
 bg.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
 bg.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_COVERED
 bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
 add_child(bg)
 var shade=ColorRect.new()
 shade.color=Color(0.02,0.03,0.04,0.82)
 shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
 add_child(shade)
 var scroll=ScrollContainer.new()
 scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
 scroll.offset_left=22
 scroll.offset_right=-22
 scroll.offset_top=22
 scroll.offset_bottom=-22
 add_child(scroll)
 var v=VBoxContainer.new()
 v.size_flags_horizontal=Control.SIZE_EXPAND_FILL
 v.add_theme_constant_override("separation",18)
 scroll.add_child(v)
 var header=HBoxContainer.new()
 v.add_child(header)
 var logo=TextureRect.new()
 logo.texture=load("res://assets/branding/plus90.svg")
 logo.custom_minimum_size=Vector2(64,64)
 logo.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
 header.add_child(logo)
 var brand=Label.new()
 brand.text="PLUS90  /  UI FOUNDATION"
 brand.size_flags_horizontal=Control.SIZE_EXPAND_FILL
 brand.add_theme_color_override("font_color",Color("#E2B84B"))
 header.add_child(brand)
 lang=Button.new()
 lang.pressed.connect(loc.toggle)
 header.add_child(lang)
 v.add_child(_label(loc.tr("title"),30,Color("#F4F6F7")))
 v.add_child(_label(loc.tr("subtitle"),18,Color("#AAB4BC")))
 v.add_child(_label(loc.tr("buttons"),16,Color("#E2B84B")))
 var row=HBoxContainer.new()
 v.add_child(row)
 for pair in [["Primary",Color("#19C784")],["Secondary",Color("#182128")],["Premium",Color("#947126")]]:
  var b=Button.new()
  b.text=pair[0]
  b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
  b.custom_minimum_size.y=52
  row.add_child(b)
 v.add_child(_label("PLAYER CARD",16,Color("#E2B84B")))
 var player=Plus90PlayerCard.new()
 v.add_child(player)
 v.add_child(_label("ART DIRECTION",16,Color("#E2B84B")))
 var art=TextureRect.new()
 art.texture=load("res://assets/backgrounds/premium.svg")
 art.custom_minimum_size.y=190
 art.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
 art.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_COVERED
 v.add_child(art)
 _refresh("en")
func _label(value:String,size:int,color:Color)->Label:
 var l=Label.new()
 l.text=value
 l.add_theme_font_size_override("font_size",size)
 l.add_theme_color_override("font_color",color)
 l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
 return l
func _refresh(_locale:String)->void:
 lang.text=loc.tr("language")
 layout_direction=Control.LAYOUT_DIRECTION_RTL if loc.locale=="ar" else Control.LAYOUT_DIRECTION_LTR
