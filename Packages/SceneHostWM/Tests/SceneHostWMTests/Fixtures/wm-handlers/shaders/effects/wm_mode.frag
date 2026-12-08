// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// The effect paints the layer in the colour its constant "mode" picks: 0 red, 1 green, 2 blue.
uniform sampler2D g_Texture0; // {"material":"framebuffer","hidden":true}
uniform float g_Mode; // {"material":"mode","default":0,"range":[0,2]}

varying vec2 v_TexCoord;

void main() {
	float base = texSample2D(g_Texture0, v_TexCoord).a;
	vec3 colour = vec3(1.0, 0.0, 0.0);
	if (g_Mode > 1.5) {
		colour = vec3(0.0, 0.0, 1.0);
	} else if (g_Mode > 0.5) {
		colour = vec3(0.0, 1.0, 0.0);
	}
	gl_FragColor = vec4(colour * base, 1.0);
}
