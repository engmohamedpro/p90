extends RefCounted
class_name Plus90Theme
const C={"void":Color("#080B0E"),"primary":Color("#11171C"),"surface":Color("#182128"),"elevated":Color("#222D35"),"border":Color("#303A42"),"gold":Color("#E2B84B"),"gold_dark":Color("#947126"),"silver":Color("#C4CDD3"),"green":Color("#19C784"),"text":Color("#F4F6F7"),"secondary":Color("#AAB4BC"),"muted":Color("#74818A")}
static func build()->Theme:
 var t=Theme.new()
 t.default_font_size=22
 t.set_color("font_color","Label",C.text)
 t.set_color("font_color","Button",C.text)
 t.set_color("font_hover_color","Button",C.gold)
 t.set_stylebox("normal","Button",_box(C.surface,C.border,12))
 t.set_stylebox("hover","Button",_box(C.elevated,C.gold,12))
 t.set_stylebox("pressed","Button",_box(C.primary,C.gold,12))
 return t
static func _box(bg:Color,border:Color,r:int)->StyleBoxFlat:
 var s=StyleBoxFlat.new()
 s.bg_color=bg
 s.border_color=border
 s.set_border_width_all(1)
 s.set_corner_radius_all(r)
 s.content_margin_left=16
 s.content_margin_right=16
 s.content_margin_top=10
 s.content_margin_bottom=10
 return s
