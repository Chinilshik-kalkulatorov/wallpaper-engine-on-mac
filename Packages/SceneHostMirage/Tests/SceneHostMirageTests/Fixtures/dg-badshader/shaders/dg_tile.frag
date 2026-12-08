// Test fixture: this shader is broken on purpose.
varying vec2 v_TexCoord;

void main() {
	gl_FragColor = this is not glsl at all(;
}
