#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// The Idle Bloom's heat-haze waver (`dreamWarp()` in IdleBloom.swift): each pixel is sampled from a
/// spot nudged by slow, crossing sine waves, so text and shapes ripple gently, mostly up and down.
/// `amount` is the largest nudge in points; 0 leaves the view untouched.
[[ stitchable ]] float2 dreamWave(float2 position, float time, float amount) {
    float dx = sin(position.y * 0.05 + time * 0.8) * amount * 0.5;
    float dy = sin(position.x * 0.028 + time * 0.65) * amount * 0.7
             + sin(position.x * 0.011 - time * 0.37 + position.y * 0.02) * amount * 0.5;
    return position + float2(dx, dy);
}
