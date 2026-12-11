// P90 turf, low tier: 2 texture reads, Lambert diffuse, no normal map and no specular (that
// also drops the per-light specular maths for every floodlight). Keeps the lines, the
// view-dependent mowing stripes, colour drift, density variation and wear.
shader_type spatial;
render_mode specular_disabled, diffuse_lambert;

#include "res://shaders/grass/turf_surface.gdshaderinc"
