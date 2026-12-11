// P90 turf, high tier: every layer on. About 13 texture reads per pixel.
// See turf_surface.gdshaderinc for what each feature does and documentation/grass_system.md.
shader_type spatial;

#define TURF_NORMALS
#define TURF_IRREGULAR
#define TURF_DETAIL
#define TURF_LEAVES
#define TURF_DRIFT2
#define TURF_CLEATS
#define TURF_WOBBLE
#define TURF_SPECULAR
#include "res://shaders/grass/turf_surface.gdshaderinc"
