// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// A fullscreen layer whose vertex shader transforms nothing: the corners of its quad are
// written out as they come, so they have to arrive in clip space, from -1 to 1.
attribute vec3 a_Position;
attribute vec2 a_TexCoord;

varying vec2 v_TexCoord;

void main() {
	gl_Position = vec4(a_Position, 1.0);
	v_TexCoord = a_TexCoord;
}
