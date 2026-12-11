# The turf noise texture shared by the pitch surface and the grass blades.
#   R = white noise (blade grain), G = broad smooth fBm (10 m patches, wear, colour drift),
#   B = finer smooth fBm (clumps, mowing streaks). Seamless, so it can repeat at any scale.
# Moved here from stadium.gd so the pitch, the preview scene and the tests build the same texture;
# it consumes the RandomNumberGenerator exactly as the old stadium code did.
extends RefCounted

const SIZE := 512

static func build(rng: RandomNumberGenerator) -> ImageTexture:
	var broad := FastNoiseLite.new()
	broad.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	broad.seed = rng.randi() % 100000
	broad.frequency = 0.012
	broad.fractal_type = FastNoiseLite.FRACTAL_FBM
	broad.fractal_octaves = 3
	var fine := FastNoiseLite.new()
	fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fine.seed = rng.randi() % 100000
	fine.frequency = 0.04
	fine.fractal_type = FastNoiseLite.FRACTAL_FBM
	fine.fractal_octaves = 2
	var broad_image: Image = broad.get_seamless_image(SIZE, SIZE)
	var fine_image: Image = fine.get_seamless_image(SIZE, SIZE)
	broad_image.convert(Image.FORMAT_L8)
	fine_image.convert(Image.FORMAT_L8)
	var broad_bytes := broad_image.get_data()
	var fine_bytes := fine_image.get_data()
	var bytes := PackedByteArray()
	bytes.resize(SIZE * SIZE * 3)
	for i in SIZE * SIZE:
		bytes[i * 3] = rng.randi() & 0xFF
		bytes[i * 3 + 1] = broad_bytes[i]
		bytes[i * 3 + 2] = fine_bytes[i]
	var image := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, bytes)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
