extends RefCounted
class_name Plus90Localization

signal locale_changed(locale: String)

var locale: String = "en"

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

func toggle() -> void:
        locale = "ar" if locale == "en" else "en"
        locale_changed.emit(locale)
