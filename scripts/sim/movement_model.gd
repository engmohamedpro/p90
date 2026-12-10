# Deterministic movement constraints shared by on-ball and off-ball players.
extends RefCounted

# A player cannot instantly accelerate in a direction their hips are not facing.
# At 180 degrees the model allows a controlled pivot/backpedal rather than a snap.
static func directional_speed_scale(face: Vector2, wanted: Vector2, current_speed: float) -> float:
    if wanted.length_squared() < 0.0001:
        return 1.0
    var angle := absf(face.angle_to(wanted.normalized()))
    var alignment := 1.0 - angle / PI
    var momentum_penalty := clampf(current_speed / 8.5, 0.0, 1.0)
    return clampf(0.62 + alignment * 0.38 - momentum_penalty * (1.0 - alignment) * 0.12, 0.52, 1.0)

# Turning becomes harder at high speed; skilled/balanced players retain quick footwork at low speed.
static func turn_rate(base_rate: float, speed: float, balance: float) -> float:
    var speed_factor := 1.0 - clampf(maxf(0.0, speed - 1.2) / 9.2, 0.0, 0.78) * 0.58
    var balance_factor := 0.84 + clampf(balance, 0.0, 1.0) * 0.30
    return base_rate * speed_factor * balance_factor

# Limit desired speed so the player can stop before overshooting a target.
static func braking_speed(distance: float, deceleration: float, safety_margin: float = 0.12) -> float:
    return sqrt(2.0 * maxf(0.1, deceleration) * maxf(0.0, distance - safety_margin))
