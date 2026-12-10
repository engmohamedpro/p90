# Artwork for the LED advertising boards, drawn in code so the project needs no image files.
# The sponsors are invented. To use your own, drop PNG/JPG files into res://textures/ads/
# (any size; they are scaled to 384 x 48, which is 8 m x 1 m of board at 48 LEDs per metre).
extends RefCounted

const LedFont := preload("res://scripts/led_font.gd")

const W := 384
const H := 48
const MAX_ADS := 16
const CUSTOM_DIR := "res://textures/ads"

# Returns {"images": Array[Image], "params": PackedVector4Array}.
# params per ad: x = scroll speed in metres per second, y = shine strength, z = pulse strength.
static func make(use_custom: bool = true) -> Dictionary:
	var images: Array[Image] = []
	var params := PackedVector4Array()
	if use_custom:
		for image in _custom_images():
			images.append(image)
			params.append(Vector4(0.0, 0.6, 0.0, 0.0))
	if images.size() < 2:
		images.clear()
		params.clear()
		for ad in [_nova_bank(), _arctic_cola(), _volt_energy(), _skyway_air(), _titan_tyres(), _pixel_tv(), _fresco_market(), _orbit_mobile()]:
			images.append(ad.image)
			params.append(ad.params)
	while params.size() < MAX_ADS:
		params.append(Vector4.ZERO)
	for image in images:
		image.generate_mipmaps()
	return {"images": images, "params": params}

static func _custom_images() -> Array[Image]:
	var out: Array[Image] = []
	if not DirAccess.dir_exists_absolute(CUSTOM_DIR):
		return out
	var files := DirAccess.get_files_at(CUSTOM_DIR)
	files.sort()
	for file in files:
		var name := String(file).trim_suffix(".import")
		var ext := name.get_extension().to_lower()
		if not (ext in ["png", "jpg", "jpeg", "webp"]) or out.size() >= MAX_ADS:
			continue
		var texture := load("%s/%s" % [CUSTOM_DIR, name]) as Texture2D
		if texture == null:
			continue
		var image := texture.get_image()
		if image == null:
			continue
		if image.is_compressed():
			image.decompress()
		image.convert(Image.FORMAT_RGBA8)
		image.resize(W, H, Image.INTERPOLATE_BILINEAR)
		if out.find(image) < 0:
			out.append(image)
	return out

# ---- the invented sponsors ----------------------------------------------------------------

static func _nova_bank() -> Dictionary:
	var img := _canvas()
	_gradient(img, Color("0a2a8c"), Color("2a74e6"))
	_ring(img, 52.0, 24.0, 17.0, 11.0, Color.WHITE)
	_disc(img, 52.0, 24.0, 6.0, Color("5ee0ff"))
	_text_centered(img, "NOVA BANK", 4, 10, Color.WHITE, 92, W - 12)
	return {"image": img, "params": Vector4(0.0, 0.9, 0.0, 0.0)}

static func _arctic_cola() -> Dictionary:
	var img := _canvas()
	_gradient(img, Color("c3101e"), Color("e8303a"))
	_marquee(img, "ARCTIC COLA", 4, 10, Color.WHITE, Color("ffd4d8"))
	return {"image": img, "params": Vector4(2.5, 0.0, 0.0, 0.0)}

static func _volt_energy() -> Dictionary:
	var img := _canvas(Color("0b0b10"))
	for x in W:
		for y in H:
			if (x + y) % 24 < 8 and (x < 70 or x > W - 70):
				img.set_pixel(x, y, Color("ffd400"))
	_polygon(img, [Vector2(52, 4), Vector2(28, 28), Vector2(42, 28), Vector2(34, 44), Vector2(62, 20), Vector2(47, 20), Vector2(58, 4)], Color("fff04d"))
	_text_centered(img, "VOLT ENERGY", 4, 10, Color("ffd400"), 84, W - 78)
	return {"image": img, "params": Vector4(0.0, 0.5, 1.0, 0.0)}

static func _skyway_air() -> Dictionary:
	var img := _canvas()
	_gradient(img, Color("a6dcff"), Color("e9f7ff"))
	_polygon(img, [Vector2(30, 8), Vector2(84, 24), Vector2(30, 40), Vector2(42, 24)], Color("0b3d8f"))
	_polygon(img, [Vector2(42, 24), Vector2(84, 24), Vector2(30, 40)], Color("2f7fe0"))
	_text_centered(img, "SKYWAY AIR", 4, 10, Color("0b3d8f"), 96, W - 14)
	return {"image": img, "params": Vector4(0.0, 1.0, 0.0, 0.0)}

static func _titan_tyres() -> Dictionary:
	var img := _canvas(Color("101010"))
	for x in W:
		for y in H:
			if (x - y) % 30 < 12:
				img.set_pixel(x, y, Color("ff7a00"))
	img.fill_rect(Rect2i(34, 5, W - 68, H - 10), Color("111111"))
	_ring(img, 62.0, 24.0, 15.0, 9.0, Color("ff7a00"))
	_text_centered(img, "TITAN TYRES", 3, 14, Color.WHITE, 88, W - 40)
	return {"image": img, "params": Vector4(0.0, 0.6, 0.0, 0.0)}

static func _pixel_tv() -> Dictionary:
	var img := _canvas(Color("0d0d1c"))
	_marquee(img, "PIXEL TV", 4, 10, Color("ffffff"), Color("ff3df0"))
	for i in 3:
		img.fill_rect(Rect2i(0, 0, W, 2), Color("18d1ff"))
		img.fill_rect(Rect2i(0, H - 2, W, 2), Color("ff3df0"))
	return {"image": img, "params": Vector4(-3.0, 0.0, 0.0, 0.0)}

static func _fresco_market() -> Dictionary:
	var img := _canvas()
	_gradient(img, Color("0f6b2f"), Color("3fb757"))
	_disc(img, 50.0, 24.0, 15.0, Color("d8f5a0"))
	_polygon(img, [Vector2(50, 8), Vector2(66, 18), Vector2(50, 40), Vector2(34, 18)], Color("1a8a3c"))
	_text_centered(img, "FRESCO MARKET", 3, 14, Color.WHITE, 80, W - 8)
	return {"image": img, "params": Vector4(0.0, 0.8, 0.0, 0.0)}

static func _orbit_mobile() -> Dictionary:
	var img := _canvas()
	_gradient(img, Color("4a12a8"), Color("e0309a"))
	for r in [18.0, 12.0, 6.0]:
		_ring(img, 52.0, 24.0, r, r - 2.5, Color("ffe1f6"))
	_disc(img, 70.0, 12.0, 3.5, Color.WHITE)
	_text_centered(img, "ORBIT MOBILE", 3, 14, Color.WHITE, 86, W - 8)
	return {"image": img, "params": Vector4(0.0, 0.6, 1.0, 0.0)}

# ---- drawing helpers -----------------------------------------------------------------------

static func _canvas(fill: Color = Color.BLACK) -> Image:
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	img.fill(fill)
	return img

static func _gradient(img: Image, top: Color, bottom: Color) -> void:
	for y in H:
		var c := top.lerp(bottom, float(y) / float(H - 1))
		img.fill_rect(Rect2i(0, y, W, 1), c)

static func _disc(img: Image, cx: float, cy: float, radius: float, color: Color) -> void:
	_ring(img, cx, cy, radius, 0.0, color)

static func _ring(img: Image, cx: float, cy: float, outer: float, inner: float, color: Color) -> void:
	for y in range(maxi(0, int(cy - outer) - 1), mini(H, int(cy + outer) + 2)):
		for x in range(maxi(0, int(cx - outer) - 1), mini(W, int(cx + outer) + 2)):
			var d := Vector2(float(x) + 0.5 - cx, float(y) + 0.5 - cy).length()
			if d <= outer and d >= inner:
				img.set_pixel(x, y, color)

static func _polygon(img: Image, points: Array, color: Color) -> void:
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for p in points:
		lo = lo.min(p)
		hi = hi.max(p)
	var poly := PackedVector2Array(points)
	for y in range(maxi(0, int(lo.y)), mini(H, int(hi.y) + 1)):
		for x in range(maxi(0, int(lo.x)), mini(W, int(hi.x) + 1)):
			if Geometry2D.is_point_in_polygon(Vector2(float(x) + 0.5, float(y) + 0.5), poly):
				img.set_pixel(x, y, color)

static func _text_centered(img: Image, text: String, scale: int, y: int, color: Color, x0: int, x1: int) -> void:
	var s := scale
	while s > 1 and LedFont.text_width(text, s) > x1 - x0:
		s -= 1
	var x := x0 + ((x1 - x0) - LedFont.text_width(text, s)) / 2
	var top := y + (4 * scale - 4 * s) # keep the text vertically centred when it had to shrink
	LedFont.draw_text(img, text, x, top, s, color)

# A line of text repeated so that it wraps seamlessly: the board scrolls it like a ticker.
static func _marquee(img: Image, text: String, scale: int, y: int, color: Color, accent: Color) -> void:
	var item := LedFont.text_width(text, scale) + 6 * scale   # text plus room for a separator
	var copies := maxi(1, int(floor(float(W) / float(item))))
	var pitch := float(W) / float(copies)
	for i in copies:
		var x := int(round(float(i) * pitch))
		LedFont.draw_text(img, text, x, y, scale, color)
		LedFont.draw_text(img, "*", x + LedFont.text_width(text, scale) + scale, y, scale, accent)
