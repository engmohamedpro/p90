extends Node
class_name Plus90Localization

signal locale_changed(locale: String)

var locale: String = "en"

var words := {
	"en": {
		"language": "العربية",
		"title": "THE BEAUTIFUL GAME. REBUILT.",
		"subtitle": "A visual foundation for every Plus90 football experience.",
		"buttons": "BUTTONS",
		"card": "PLAYER CARD"
	},
	"ar": {
		"language": "English",
		"title": "اللعبة الجميلة... برؤية جديدة",
		"subtitle": "الأساس البصري لكل تجارب Plus90 لكرة القدم",
		"buttons": "الأزرار",
		"card": "بطاقة اللاعب"
	}
}

func translate_key(key: String) -> String:
	return str(words.get(locale, words["en"]).get(key, key))

func toggle() -> void:
	locale = "ar" if locale == "en" else "en"
	locale_changed.emit(locale)
