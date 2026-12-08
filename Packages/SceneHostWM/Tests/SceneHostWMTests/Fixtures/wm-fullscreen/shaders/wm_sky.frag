// Written for the Driftglass tests. Not Wallpaper Engine content.
varying vec2 v_TexCoord;

void main() {
	// Red follows u, green follows v: the whole range must cross the picture.
	gl_FragColor = vec4(v_TexCoord.x, v_TexCoord.y, 0.5, 1.0);
}
