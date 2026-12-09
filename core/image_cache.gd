extends Node
## Small, throttled remote image cache for country flags and club crests.
## Images are cached on-device; this never contacts Supabase.

signal texture_ready(url: String, texture: Texture2D)

const CACHE_DIR := "user://p90_image_cache"
const MAX_CONCURRENT_REQUESTS := 3

var _textures: Dictionary = {}
var _queued: Array[String] = []
var _queued_set: Dictionary = {}
var _in_flight: Dictionary = {}
var _active := 0


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))


func get_texture(url: String) -> Texture2D:
	if url.is_empty():
		return null
	if _textures.has(url):
		return _textures[url] as Texture2D

	var cache_path := _cache_path(url)
	if FileAccess.file_exists(cache_path):
		var cached_image := Image.load_from_file(cache_path)
		if cached_image != null and not cached_image.is_empty():
			var cached_texture := ImageTexture.create_from_image(cached_image)
			_textures[url] = cached_texture
			return cached_texture

	request_texture(url)
	return null


func request_texture(url: String) -> void:
	if url.is_empty() or _textures.has(url) or _queued_set.has(url) or _in_flight.has(url):
		return
	if not url.begins_with("https://"):
		return
	_queued.append(url)
	_queued_set[url] = true
	_start_next()


func _start_next() -> void:
	while _active < MAX_CONCURRENT_REQUESTS and not _queued.is_empty():
		var url: String = _queued.pop_front()
		_queued_set.erase(url)
		_in_flight[url] = true
		var http := HTTPRequest.new()
		http.timeout = 12.0
		http.max_redirects = 4
		add_child(http)
		http.request_completed.connect(_on_request_completed.bind(url, http))
		var error := http.request(url)
		if error == OK:
			_active += 1
		else:
			http.queue_free()
			_in_flight.erase(url)
			texture_ready.emit(url, null)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, url: String, http: HTTPRequest) -> void:
	_active = maxi(0, _active - 1)
	_in_flight.erase(url)
	var texture: Texture2D = null
	if result == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 300 and not body.is_empty():
		var loaded_image := Image.new()
		var load_error := _load_image_from_buffer(loaded_image, body)
		if load_error == OK and not loaded_image.is_empty():
			texture = ImageTexture.create_from_image(loaded_image)
			loaded_image.save_png(_cache_path(url))
	if texture != null:
		_textures[url] = texture
	texture_ready.emit(url, texture)
	http.queue_free()
	_start_next()


func _cache_path(url: String) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(url.to_utf8_buffer())
	return CACHE_DIR.path_join(context.finish().hex_encode() + ".png")


func _load_image_from_buffer(target: Image, body: PackedByteArray) -> Error:
	if body.size() >= 8 and body[0] == 0x89 and body[1] == 0x50 and body[2] == 0x4E and body[3] == 0x47:
		return target.load_png_from_buffer(body)
	if body.size() >= 3 and body[0] == 0xFF and body[1] == 0xD8 and body[2] == 0xFF:
		return target.load_jpg_from_buffer(body)
	if body.size() >= 12 and body.slice(0, 4).get_string_from_ascii() == "RIFF" and body.slice(8, 12).get_string_from_ascii() == "WEBP":
		return target.load_webp_from_buffer(body)
	return ERR_FILE_UNRECOGNIZED
