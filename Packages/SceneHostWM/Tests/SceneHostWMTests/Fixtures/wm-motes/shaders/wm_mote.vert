// Written for the Driftglass tests. Not Wallpaper Engine content.
uniform mat4 g_ModelViewProjectionMatrix;

attribute vec3 a_Position;
attribute vec4 a_TexCoordVec4;
attribute vec4 a_Color;

uniform vec3 g_ColorA; // {"material":"colora","default":"1 1 1"}
uniform vec3 g_ColorB; // {"material":"colorb","default":"1 1 1"}

varying vec4 v_Color;

void main() {
	// A square of the particle's size around its position; no rotation.
	vec3 corner = a_Position + vec3((a_TexCoordVec4.x - 0.5) * a_TexCoordVec4.w, (0.5 - a_TexCoordVec4.y) * a_TexCoordVec4.w, 0.0);
	gl_Position = mul(vec4(corner, 1.0), g_ModelViewProjectionMatrix);
	// The particle's own red picks between the two colours of the project.
	v_Color = vec4(mix(g_ColorA, g_ColorB, a_Color.r), 1.0);
}
