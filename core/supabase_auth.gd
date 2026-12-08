extends Node
## SupabaseAuth — email + password auth for Plus90 (Supabase GoTrue REST API).
##
## Register as an autoload named "SupabaseAuth":
##   Project Settings > Autoload > path: res://core/supabase_auth.gd
##
## Free-tier friendly by design:
##   - publishable key only (anon-level access; RLS still protects the data)
##   - one request per user action (no polling, no realtime connections)
##   - refresh token cached on disk -> players log in once per device
##   - client-side validation first, so obvious mistakes never hit the API
##
## Error codes emitted by auth_failed (formats verified against the live API):
##   invalid_email, invalid_username, weak_password, username_taken,
##   email_taken, invalid_credentials, rate_limited, email_rate_limited,
##   network, server_error

signal registered(user: Dictionary)
signal logged_in(user: Dictionary)
signal logged_out
signal auth_failed(code: String)
signal stats_loaded(xp: int, coins: int)
## Fired once per login when sync_profile returns the player's {xp, coins}.

const SUPABASE_URL := "https://ygtyytmzwiefeyqvvqjp.supabase.co"
const SUPABASE_KEY := "sb_publishable_2azS2YDDw-JoCtz_wjO-4Q_I0HB8ZDx"
const MIN_PASSWORD_LENGTH := 8

const SESSION_FILE := "p90_session.bin"
const SESSION_PASSPHRASE := "plus90-local-session-v1"
const EMAIL_PATTERN := "^[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}$"

var user: Dictionary = {}
var access_token := ""
var refresh_token := ""
## Player progression, synced by the sync_profile RPC on every login.
## Level is derived client-side from data/progression.json (one source of
## truth: the server only ever stores the raw totals).
var xp := 0
var coins := 0


var _busy := false
var _pending := {}
var _email_regex: RegEx = _build_email_regex()


func is_busy() -> bool:
        return _busy


func is_logged_in() -> bool:
        return not access_token.is_empty()


func get_username() -> String:
        return str(user.get("username", ""))


# ------------------------------------------------------------------- actions

func register(email: String, password: String, username: String) -> void:
        email = email.strip_edges().to_lower()
        username = _normalize_username(username)
        if not _validate_signup(email, password, username):
                return
        if _busy:
                return
        _busy = true
        _pending = {"email": email, "password": password, "username": username}
        # One cheap read first so "username taken" is a clear message instead of a
        # database error from the signup trigger (citext, case-insensitive).
        _api_get("/rest/v1/profiles?select=id&username=eq.%s&limit=1" % username.uri_encode(),
                _on_username_checked)


func login(email: String, password: String) -> void:
        email = email.strip_edges().to_lower()
        if not _email_is_valid(email):
                _fail("invalid_email")
                return
        if password.is_empty():
                _fail("invalid_credentials")
                return
        if _busy:
                return
        _busy = true
        _post("/auth/v1/token?grant_type=password", {"email": email, "password": password},
                _on_login_done)


func restore_session() -> bool:
        ## Call once at startup. Returns true when a cached refresh token is being
        ## exchanged for a fresh session; the result arrives via logged_in/logged_out.
        if _busy or is_logged_in():
                return false
        var cached := _read_session()
        if cached.is_empty():
                return false
        refresh_token = str(cached.get("refresh_token", ""))
        user = cached.get("user", {})
        if refresh_token.is_empty():
                return false
        _busy = true
        _post("/auth/v1/token?grant_type=refresh_token", {"refresh_token": refresh_token},
                _on_restore_done)
        return true


func logout() -> void:
        ## Revokes the session server-side (best effort) and wipes the local cache.
        if not access_token.is_empty():
                _post("/auth/v1/logout", {}, func(_code: int, _data: Variant) -> void: pass,
                        access_token, true)
        _clear_local_session()
        logged_out.emit()


# ----------------------------------------------------------------- callbacks

func _on_username_checked(code: int, data: Variant) -> void:
        if code != 200:
                _fail("server_error")
                return
        if data is Array and data.size() > 0:
                _fail("username_taken")
                return
        _post("/auth/v1/signup", {
                "email": _pending["email"],
                "password": _pending["password"],
                "data": {"username": _pending["username"]},
        }, _on_signup_done)


func _on_signup_done(code: int, data: Variant) -> void:
        _busy = false
        _pending = {}
        if code >= 400 or data is not Dictionary:
                _fail(_map_error(code, data))
                return
        user = _extract_user(data)
        if data.has("access_token"):
                # Email confirmation OFF in the dashboard -> signup logs straight in.
                _finish_login(data)
        else:
                # Confirmation ON: account exists, session arrives after the email link.
                # (Free plan built-in mailer: ~2 emails/hour project-wide.)
                registered.emit(user)


func _on_login_done(code: int, data: Variant) -> void:
        _busy = false
        if code >= 400 or data is not Dictionary or not data.has("access_token"):
                _fail(_map_error(code, data))
                return
        _finish_login(data)


func _on_restore_done(code: int, data: Variant) -> void:
        _busy = false
        if code >= 400 or data is not Dictionary or not data.has("access_token"):
                # Expired or revoked: clean local state quietly, no error spam.
                _clear_local_session()
                logged_out.emit()
                return
        _finish_login(data)


func _finish_login(data: Dictionary) -> void:
        user = _extract_user(data)
        access_token = str(data.get("access_token", ""))
        refresh_token = str(data.get("refresh_token", ""))
        _write_session()
        # One tiny round trip per login: DAU tick + the player's {xp, coins}
        # for the home HUD. Fire-and-forget; failures keep last known stats.
        _post("/rest/v1/rpc/sync_profile", {}, _on_stats_synced, access_token, true)
        logged_in.emit(user)


func _on_stats_synced(code: int, data: Variant) -> void:
        if code == 200 and data is Dictionary:
                xp = int(data.get("xp", xp))
                coins = int(data.get("coins", coins))
                stats_loaded.emit(xp, coins)


# ----------------------------------------------------------------- internals

static func _build_email_regex() -> RegEx:
        var re := RegEx.new()
        if re.compile(EMAIL_PATTERN) != OK:
                push_error("SupabaseAuth: EMAIL_PATTERN failed to compile")
        return re


func _email_is_valid(email: String) -> bool:
        return _email_regex.search(email) != null


func _normalize_username(raw: String) -> String:
        ## Trim, and collapse internal runs of spaces to single spaces. Case is
        ## kept as typed; uniqueness stays case-insensitive (citext in the DB).
        return " ".join(raw.strip_edges().split(" ", false))


func _validate_signup(email: String, password: String, username: String) -> bool:
        if not _email_is_valid(email):
                _fail("invalid_email")
                return false
        if username.length() < 3 or username.length() > 20:
                _fail("invalid_username")
                return false
        if password.length() < MIN_PASSWORD_LENGTH:
                _fail("weak_password")
                return false
        return true


func _extract_user(data: Dictionary) -> Dictionary:
        var u: Dictionary = data.get("user", {})
        var meta: Dictionary = u.get("user_metadata", {})
        return {
                "id": str(u.get("id", "")),
                "email": str(u.get("email", "")),
                "username": str(meta.get("username", "")),
        }


func _map_error(code: int, data: Variant) -> String:
        var error_code := ""
        var msg := ""
        if data is Dictionary:
                error_code = str(data.get("error_code", ""))
                msg = str(data.get("msg", data.get("message", "")))
        match error_code:
                "invalid_credentials":
                        return "invalid_credentials"
                "email_exists", "user_already_exists":
                        return "email_taken"
                "weak_password":
                        return "weak_password"
                "email_address_invalid":
                        return "invalid_email"
                "over_email_send_rate_limit":
                        # Free plan: ~2 built-in mailer emails/hour project-wide. Hits only
                        # when "Confirm email" is ON in the dashboard. Turning it off removes
                        # this entire class of failure (and burns zero emails per signup).
                        return "email_rate_limited"
                "over_request_rate_limit":
                        return "rate_limited"
        if code == 429:
                return "rate_limited"
        if msg.contains("profiles_username_key"):
                return "username_taken"
        return "server_error"


func _fail(code: String) -> void:
        _busy = false
        _pending = {}
        auth_failed.emit(code)


# --------------------------------------------------------------- http layer

func _api_get(path: String, on_done: Callable) -> void:
        _request(HTTPClient.METHOD_GET, path, {}, on_done, "", false)


func _post(path: String, body: Dictionary, on_done: Callable, bearer := "", silent := false) -> void:
        _request(HTTPClient.METHOD_POST, path, body, on_done, bearer, silent)


func _request(method: int, path: String, body: Dictionary, on_done: Callable,
                bearer: String, silent: bool) -> void:
        var http := HTTPRequest.new()
        http.use_threads = true
        http.timeout = 15.0
        add_child(http)
        http.request_completed.connect(
                func(_result: int, response_code: int, _headers: PackedStringArray,
                                raw: PackedByteArray) -> void:
                        http.queue_free()
                        if _result != HTTPRequest.RESULT_SUCCESS:
                                if not silent:
                                        _fail("network")
                                return
                        var parsed: Variant = JSON.parse_string(raw.get_string_from_utf8())
                        on_done.call(response_code, parsed)
        )
        var headers := PackedStringArray(["apikey: " + SUPABASE_KEY,
                "Content-Type: application/json"])
        if not bearer.is_empty():
                headers.append("Authorization: Bearer " + bearer)
        var payload := JSON.stringify(body) if method == HTTPClient.METHOD_POST else ""
        var err := http.request(SUPABASE_URL + path, headers, method, payload)
        if err != OK:
                http.queue_free()
                if not silent:
                        _fail("network")


# ------------------------------------------------------------ session cache

func _write_session() -> void:
        var f := FileAccess.open_encrypted_with_pass("user://" + SESSION_FILE,
                FileAccess.WRITE, SESSION_PASSPHRASE)
        if f == null:
                return
        f.store_string(JSON.stringify({"refresh_token": refresh_token, "user": user}))
        f.close()


func _read_session() -> Dictionary:
        if not FileAccess.file_exists("user://" + SESSION_FILE):
                return {}
        var f := FileAccess.open_encrypted_with_pass("user://" + SESSION_FILE,
                FileAccess.READ, SESSION_PASSPHRASE)
        if f == null:
                return {}
        var parsed: Variant = JSON.parse_string(f.get_as_text())
        f.close()
        return parsed if parsed is Dictionary else {}


func _clear_local_session() -> void:
        access_token = ""
        refresh_token = ""
        user = {}
        xp = 0
        coins = 0
        var dir := DirAccess.open("user://")
        if dir != null and dir.file_exists(SESSION_FILE):
                dir.remove(SESSION_FILE)
