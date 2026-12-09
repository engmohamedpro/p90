extends RefCounted
class_name Plus90Localization

signal locale_changed(locale: String)

var locale: String = "en"

var language_names := {
		"en": "English",
		"ar": "العربية"
}

var words := {
		"en": {
				"language": "العربية",
				"title": "THE BEAUTIFUL GAME. REBUILT.",
				"subtitle": "A visual foundation for every Plus90 football experience.",
				"buttons": "BUTTONS",
				"card": "PLAYER CARD",
				"mode_locked": "IN DEVELOPMENT — THIS MODE ISN'T OUT YET.",
				"mode_unavailable": "THIS MODE ISN'T AVAILABLE RIGHT NOW.",
				"level": "LEVEL"
		},
		"ar": {
				"language": "English",
				"title": "اللعبة الجميلة... برؤية جديدة",
				"subtitle": "الأساس البصري لكل تجارب Plus90 لكرة القدم",
				"buttons": "الأزرار",
				"card": "بطاقة اللاعب",
				"mode_locked": "الوضع ده لسه قيد التطوير.",
				"mode_unavailable": "الوضع ده غير متاح حالياً.",
				"level": "المستوى"
		}
}

func translate_key(key: String) -> String:
		return str(words.get(locale, words["en"]).get(key, key))

func get_available_locales() -> Array[String]:
		var available: Array[String] = []
		for code in words.keys():
				available.append(str(code))
		available.sort()
		return available


func get_language_name(code: String) -> String:
		return str(language_names.get(code, code.to_upper()))


func set_locale(code: String) -> void:
		if not words.has(code) or locale == code:
				return
		locale = code
		locale_changed.emit(locale)


func toggle() -> void:
		# Backward-compatible alias; new UI uses the language picker.
		set_locale("ar" if locale == "en" else "en")
