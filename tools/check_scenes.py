#!/usr/bin/env python3
"""Validate the .tscn scenes against the Godot 4.7 property tables.

Only sub_resources are checked (node properties are not enumerated here);
the point is to catch renamed/removed properties that would silently be
ignored by the engine.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

VALID_ENV = {
    "background_mode", "sky", "ambient_light_source", "ambient_light_color",
    "ambient_light_energy", "ambient_light_sky_contribution", "tonemap_mode",
    "tonemap_exposure", "tonemap_white", "tonemap_agx_contrast", "tonemap_agx_white",
    "ssao_enabled", "ssao_intensity", "ssao_radius", "ssao_power", "ssao_detail",
    "ssao_sharpness", "ssao_light_affect", "ssao_ao_channel_affect", "ssao_bias",
    "glow_enabled", "glow_intensity", "glow_strength", "glow_bloom",
    "glow_blend_mode", "glow_hdr_threshold", "glow_hdr_scale",
    "glow_hdr_luminance_cap", "glow_mix", "glow_normalized", "glow_map",
    "glow_map_strength", "glow_levels/1", "glow_levels/2", "glow_levels/3",
    "glow_levels/4", "glow_levels/5", "glow_levels/6", "glow_levels/7",
    "fog_enabled", "fog_mode", "fog_density", "fog_light_color",
    "fog_light_energy", "fog_sky_affect", "fog_aerial_perspective",
    "fog_sun_scatter", "fog_height", "fog_height_density", "fog_depth_begin",
    "fog_depth_end", "fog_depth_curve", "adjustment_enabled",
    "adjustment_brightness", "adjustment_contrast", "adjustment_saturation",
    "adjustment_color_correction", "reflected_light_source",
    "volumetric_fog_enabled", "volumetric_fog_albedo", "ssr_enabled",
    "ssil_enabled", "sdfgi_enabled", "sky_custom_fov", "sky_rotation",
    "background_color", "background_energy_multiplier", "background_intensity",
    "resource_local_to_scene", "resource_name",
}
VALID_SKY = {"sky_material", "radiance_size", "process_mode", "panorama_offset",
             "resource_local_to_scene", "resource_name"}
VALID_PHYSICAL_SKY = {
    "sun_angle_max", "sun_curve", "sun_energy_multiplier", "sun_disk_size",
    "sun_disk_scale", "sun_max_angle", "sun_angular_distance", "sky_top_color",
    "sky_horizon_color", "sky_curve", "sky_energy_multiplier", "sky_cover",
    "sky_cover_modulate", "ground_bottom_color", "ground_horizon_color",
    "ground_curve", "ground_energy_multiplier", "ground_cover",
    "ground_cover_modulate", "ground_depression", "ground_normal_bias",
    "ground_color", "atmosphere_size", "atmosphere_depth", "atmosphere_density",
    "atmosphere_light_energy", "atmosphere_light_color", "atmosphere_light_indirect",
    "aerial_perspective", "aerial_perspective_density", "aerial_perspective_sky_blend",
    "aerial_perspective_max_distance", "aerial_perspective_curve", "turbidity",
    "rayleigh_coefficient", "rayleigh_color", "mie_coefficient", "mie_color",
    "mie_eccentricity", "mie_anisotropy", "mie_direction", "use_debanding",
    "energy_multiplier", "texture_filter", "texture_map_size", "night_sky",
    "resource_local_to_scene", "resource_name",
}

TABLES = {
    "Environment": VALID_ENV,
    "Sky": VALID_SKY,
    "PhysicalSkyMaterial": VALID_PHYSICAL_SKY,
}

errors = []
for scene in sorted((ROOT / "scenes").glob("*.tscn")):
    txt = scene.read_text()
    # split into sections on "[header]" lines
    sections = re.split(r'^\[', txt, flags=re.M)
    checked = 0
    for sec in sections[1:]:
        header = sec.split('\n', 1)[0].rstrip(']')
        m = re.match(r'sub_resource\s+type="(\w+)"', header)
        if not m:
            continue
        btype = m.group(1)
        table = TABLES.get(btype)
        if table is None:
            continue
        checked += 1
        body = sec.split('\n', 1)[1] if '\n' in sec else ''
        for p in re.findall(r'^(\w[\w/]*)\s*=', body, flags=re.M):
            if p not in table:
                errors.append(f"{scene.name}: {btype}.{p} is not a valid property")
    print(f"{scene.name}: validated {checked} sub_resource(s)")

print()
if errors:
    print("FAILED:")
    for e in errors:
        print("  -", e)
    sys.exit(1)
print("OK: all scene sub_resource properties are valid")
