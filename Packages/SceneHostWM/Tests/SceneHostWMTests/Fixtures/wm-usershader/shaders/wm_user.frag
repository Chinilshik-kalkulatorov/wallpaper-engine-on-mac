// Written for the Driftglass tests. Not Wallpaper Engine content.
//
// Three bands. Left: the colour the material hands to the project's property "backcolor".
// Middle: the number it hands to the slider "level", as grey. Right: a colour it hands to a
// property the project does not declare, so the default written here stays.
varying vec2 v_TexCoord;

uniform vec3 g_Tint; // {"material":"tint","default":"0.2 0.4 0.6","type":"color"}
uniform float g_Amount; // {"material":"amount","default":0.5}
uniform vec3 g_Keep; // {"material":"keep","default":"0.1 0.9 0.3","type":"color"}

void main() {
	vec3 colour = g_Keep;
	if (v_TexCoord.x < 0.3333) {
		colour = g_Tint;
	} else if (v_TexCoord.x < 0.6666) {
		colour = vec3(g_Amount, g_Amount, g_Amount);
	}
	gl_FragColor = vec4(colour, 1.0);
}
