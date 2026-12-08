// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// The texture coordinate of an upright layer grows to the right and downwards. `ddx` and `ddy`
// are Direct3D's: the change one pixel to the right and one pixel further down. Both are
// therefore positive here: green for `ddy`, blue for `ddx`; red means `ddy` runs upwards.
varying vec2 v_TexCoord;

void main() {
	float down = ddy(v_TexCoord.y);
	float right = ddx(v_TexCoord.x);
	gl_FragColor = vec4(down > 0.0 ? 0.0 : 1.0, down > 0.0 ? 1.0 : 0.0, right > 0.0 ? 1.0 : 0.0, 1.0);
}
