// Synthetic probe shader written for the Driftglass engine evaluation. Not Wallpaper Engine content.
varying vec2 v_TexCoord;

uniform float g_Time;

void main() {
	// Red follows u, green follows v, blue is a function of the scene clock.
	float blue = frac(g_Time * 0.25);
	gl_FragColor = vec4(v_TexCoord.x, v_TexCoord.y, blue, 1.0);
}
