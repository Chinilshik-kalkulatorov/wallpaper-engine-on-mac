// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// Red follows the loudest left band, green the loudest right band: (0.1, 0.1, 0.3) in silence.
varying vec2 v_TexCoord;
varying vec2 v_Level;

void main() {
	vec2 level = min(v_Level, vec2(1.0, 1.0));
	gl_FragColor = vec4(0.1 + 0.8 * level.x, 0.1 + 0.8 * level.y, 0.3, 1.0);
}
