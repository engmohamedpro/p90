# 5x7 dot-matrix font for the LED boards. Generated from tools; edit glyphs here.
# Each glyph is 7 rows of 5 bits, top row first, written as a comma separated string.
extends RefCounted

const GLYPH_W := 5
const GLYPH_H := 7
const ADVANCE := 6   # glyph width + 1 column of space

const GLYPHS := {
	"A": "01110,10001,10001,11111,10001,10001,10001",
	"B": "11110,10001,10001,11110,10001,10001,11110",
	"C": "01110,10001,10000,10000,10000,10001,01110",
	"D": "11110,10001,10001,10001,10001,10001,11110",
	"E": "11111,10000,10000,11110,10000,10000,11111",
	"F": "11111,10000,10000,11110,10000,10000,10000",
	"G": "01110,10001,10000,10111,10001,10001,01111",
	"H": "10001,10001,10001,11111,10001,10001,10001",
	"I": "01110,00100,00100,00100,00100,00100,01110",
	"J": "00111,00010,00010,00010,00010,10010,01100",
	"K": "10001,10010,10100,11000,10100,10010,10001",
	"L": "10000,10000,10000,10000,10000,10000,11111",
	"M": "10001,11011,10101,10101,10001,10001,10001",
	"N": "10001,11001,10101,10011,10001,10001,10001",
	"O": "01110,10001,10001,10001,10001,10001,01110",
	"P": "11110,10001,10001,11110,10000,10000,10000",
	"Q": "01110,10001,10001,10001,10101,10010,01101",
	"R": "11110,10001,10001,11110,10100,10010,10001",
	"S": "01111,10000,10000,01110,00001,00001,11110",
	"T": "11111,00100,00100,00100,00100,00100,00100",
	"U": "10001,10001,10001,10001,10001,10001,01110",
	"V": "10001,10001,10001,10001,10001,01010,00100",
	"W": "10001,10001,10001,10101,10101,10101,01010",
	"X": "10001,10001,01010,00100,01010,10001,10001",
	"Y": "10001,10001,01010,00100,00100,00100,00100",
	"Z": "11111,00001,00010,00100,01000,10000,11111",
	"0": "01110,10001,10011,10101,11001,10001,01110",
	"1": "00100,01100,00100,00100,00100,00100,01110",
	"2": "01110,10001,00001,00010,00100,01000,11111",
	"3": "11111,00010,00100,00010,00001,10001,01110",
	"4": "00010,00110,01010,10010,11111,00010,00010",
	"5": "11111,10000,11110,00001,00001,10001,01110",
	"6": "00110,01000,10000,11110,10001,10001,01110",
	"7": "11111,00001,00010,00100,01000,01000,01000",
	"8": "01110,10001,10001,01110,10001,10001,01110",
	"9": "01110,10001,10001,01111,00001,00010,01100",
	"-": "00000,00000,00000,11111,00000,00000,00000",
	".": "00000,00000,00000,00000,00000,01100,01100",
	"!": "00100,00100,00100,00100,00100,00000,00100",
	"&": "01100,10010,10100,01000,10101,10010,01101",
	"+": "00000,00100,00100,11111,00100,00100,00000",
	":": "00000,01100,01100,00000,01100,01100,00000",
	"*": "00000,10101,01110,11111,01110,10101,00000",
}

static var _cache: Dictionary = {}

static func _rows(ch: String) -> PackedStringArray:
	if not _cache.has(ch):
		_cache[ch] = String(GLYPHS.get(ch, "")).split(",")
	return _cache[ch]

# Width in pixels of `text` drawn at `scale` (1 glyph column = scale pixels).
static func text_width(text: String, scale: int, tracking: int = 0) -> int:
	if text.is_empty():
		return 0
	return text.length() * (ADVANCE * scale + tracking) - scale - tracking

# Draws `text` with its top-left corner at (x, y). Unknown characters are skipped, a space advances.
static func draw_text(image: Image, text: String, x: int, y: int, scale: int, color: Color, tracking: int = 0) -> void:
	var cx := x
	for ch in text.to_upper():
		var rows := _rows(ch)
		if rows.size() == GLYPH_H:
			for gy in GLYPH_H:
				var row: String = rows[gy]
				for gx in GLYPH_W:
					if row[gx] == "1":
						_block(image, cx + gx * scale, y + gy * scale, scale, color)
		cx += ADVANCE * scale + tracking

static func _block(image: Image, x: int, y: int, size: int, color: Color) -> void:
	var rect := Rect2i(x, y, size, size).intersection(Rect2i(0, 0, image.get_width(), image.get_height()))
	if rect.size.x > 0 and rect.size.y > 0:
		image.fill_rect(rect, color)
