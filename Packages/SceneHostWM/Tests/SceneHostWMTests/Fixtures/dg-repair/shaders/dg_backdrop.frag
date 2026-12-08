// Synthetic probe shader with deliberate HLSL-isms (implicit truncation, float modulo, lerp/saturate).
varying vec2 v_TexCoord;

uniform float g_Time;

void main() {
	vec3 a = vec4(v_TexCoord, 0.25, 1.0);
	float m = (g_Time * 4.0) % 2.0;
	vec3 c = lerp(a, CAST3(saturate(m)), 0.25);
	gl_FragColor = vec4(c, 1.0);
}
