#version 120
// Drizzle Lite - sky (vertex)

varying vec4 starData;
varying vec3 eyeUp;
varying vec3 eyeSun;

uniform vec3 upPosition;
uniform vec3 sunPosition;

void main() {
    gl_Position = ftransform();
    // Stars are drawn with an equal-RGB, non-zero colour.
    starData = vec4(gl_Color.rgb, float(gl_Color.r == gl_Color.g && gl_Color.g == gl_Color.b && gl_Color.r > 0.0));

    // These are constant for the whole draw call, so interpolating them is exact.
    // Doing it here saves the fragment shader two normalise() per sky pixel.
    float ul = max(length(upPosition), 0.0001);
    eyeUp = upPosition / ul;

    float sl = length(sunPosition);
    eyeSun = sl > 0.0001 ? sunPosition / sl : vec3(0.0, 0.0, -1.0);
}
