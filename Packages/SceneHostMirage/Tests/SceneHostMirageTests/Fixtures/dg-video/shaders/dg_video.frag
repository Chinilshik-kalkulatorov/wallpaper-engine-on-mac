// Synthetic probe shader written for the Driftglass tests. Not Wallpaper Engine content.
varying vec2 v_TexCoord;

uniform sampler2D g_Texture0;

void main() {
	gl_FragColor = vec4(texSample2D(g_Texture0, v_TexCoord).rgb, 1.0);
}
