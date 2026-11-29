// Sky, sun, light and fog for an hour of the day (Controls/Atmosphere.cs).

import std;
import vec;
import math;
namespace render;

struct Atmosphere {
    sun: float3,
    sun_color: float3,
    light: float3,
    light_color: float3,
    zenith: float3,
    horizon: float3,
    sky_ambient: float3,
    ground_ambient: float3,
    water_deep: float3,
    fog_density: f32,
    night: f32,
}

fn smooth(edge0: f32, edge1: f32, x: f32) -> f32 {
    let t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn vmax(a: float3, b: float3) -> float3 { float3 { max(a.x, b.x), max(a.y, b.y), max(a.z, b.z) } }

fn atmosphere_at(hours: f64) -> Atmosphere {
    let a = ((hours - 6.0) / 12.0 * PI) as f32;
    let sun = normalize(float3 { cos(a), sin(a) * 0.9, 0.35 });
    let e = sun.y;
    let day = smooth(-0.1, 0.2, e);
    let night = 1.0 - smooth(-0.25, 0.02, e);
    let dusk = clamp(1.0 - abs(e) / 0.28, 0.0, 1.0) * smooth(-0.2, 0.0, e);

    let zenith = lerp(float3 { 0.010, 0.014, 0.040 }, float3 { 0.15, 0.33, 0.74 }, day);
    var horizon = lerp(float3 { 0.030, 0.038, 0.070 }, float3 { 0.60, 0.71, 0.86 }, day);
    horizon = lerp(horizon, float3 { 0.92, 0.50, 0.26 }, dusk * 0.65);

    let sun_color = lerp(float3 { 1.0, 0.50, 0.24 }, float3 { 1.0, 0.94, 0.85 }, smooth(0.02, 0.35, e))
        * (1.7 * smooth(-0.06, 0.08, e));
    let moon = normalize(float3 { -sun.x, max(-sun.y, 0.25), -sun.z });
    let moon_color = float3 { 0.20, 0.25, 0.38 } * night;

    let sun_up = e > -0.02;
    let light = if sun_up { normalize(float3 { sun.x, max(sun.y, 0.04), sun.z }) } else { moon };
    let light_color = if sun_up { sun_color + moon_color * 0.3 } else { moon_color };

    let sky_ambient = vmax(zenith * 0.85 + horizon * 0.25, float3 { 0.05, 0.06, 0.10 });
    let ground_ambient = vmax(horizon * 0.30 + float3 { 0.05, 0.045, 0.035 } * day, float3 { 0.03, 0.03, 0.05 });
    let deep = lerp(float3 { 0.004, 0.012, 0.020 }, float3 { 0.02, 0.10, 0.13 }, day);

    return Atmosphere {
        sun: sun, sun_color: sun_color, light: light, light_color: light_color, zenith: zenith,
        horizon: horizon, sky_ambient: sky_ambient, ground_ambient: ground_ambient, water_deep: deep,
        fog_density: 1.0 / 3600.0, night: night,
    };
}
