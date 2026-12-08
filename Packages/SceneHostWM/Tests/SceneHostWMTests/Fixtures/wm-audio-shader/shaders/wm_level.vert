// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// The loudest band of each side of the 64-band spectrum, handed to the fragment shader.
uniform mat4 g_ModelViewProjectionMatrix;
uniform float g_AudioSpectrum64Left[64];
uniform float g_AudioSpectrum64Right[64];

attribute vec3 a_Position;
attribute vec2 a_TexCoord;

varying vec2 v_TexCoord;
varying vec2 v_Level;

void main() {
	gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix);
	v_TexCoord = a_TexCoord;
	float left = 0.0;
	float right = 0.0;
	for (int band = 0; band < 64; band++) {
		left = max(left, g_AudioSpectrum64Left[band]);
		right = max(right, g_AudioSpectrum64Right[band]);
	}
	v_Level = vec2(left, right);
}
