// P90 turf, medium tier: nap and blade normals, grain, the coarse cut-leaf texture, stud scuffs and wobbling band edges,
// without the ground undulation and the second macro colour layer. About 8 texture reads.
shader_type spatial;

#define TURF_NORMALS
#define TURF_DETAIL
#define TURF_CLEATS
#define TURF_WOBBLE
#define TURF_SPECULAR
#include "res://shaders/grass/turf_surface.gdshaderinc"
