#!/usr/bin/env python3
"""Static sanity check for the GDScript files touched by the visual pass.

Not a full parser: it checks the things that actually break at runtime in
Godot 4 (unknown material properties, wrong argument counts, bad enum
members, unbalanced blocks) plus cross-file wiring.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = [
    "scripts/car_builder.gd",
    "scripts/car_data.gd",
    "scripts/racer_controller.gd",
    "scripts/main_controller.gd",
    "scripts/track_generator.gd",
]

errors = []

# --- Godot 4.7 API tables (verified against the official class reference) ---
VALID_BASEMAT = {
    "albedo_color", "albedo_texture", "anisotropy", "anisotropy_enabled",
    "ao_enabled", "ao_light_affect", "ao_texture", "backlight",
    "backlight_enabled", "billboard_keep_scale", "billboard_mode",
    "blend_mode", "clearcoat", "clearcoat_enabled", "clearcoat_roughness",
    "clearcoat_texture", "cull_mode", "depth_draw_mode", "depth_test",
    "detail_albedo", "detail_blend_mode", "detail_enabled", "detail_mask",
    "detail_normal", "detail_uv_layer", "diffuse_mode", "disable_ambient_light",
    "disable_fog", "disable_receive_shadows", "disable_specular_occlusion",
    "distance_fade_max_distance", "distance_fade_min_distance",
    "distance_fade_mode", "emission", "emission_enabled",
    "emission_energy_multiplier", "emission_intensity", "emission_operator",
    "emission_texture", "fov_override", "grow", "grow_amount",
    "heightmap_enabled", "heightmap_pixel_depth_scale", "metallic",
    "metallic_specular", "metallic_texture", "normal_enabled", "normal_scale",
    "normal_texture", "orm_texture", "particles_anim_h_frames",
    "particles_anim_v_frames", "point_size", "proximity_fade_distance",
    "proximity_fade_enabled", "refraction_enabled", "refraction_scale",
    "refraction_texture", "resource_name", "resource_local_to_scene", "rim",
    "rim_enabled", "rim_texture", "rim_tint", "roughness", "roughness_texture",
    "shading_mode", "shadow_to_opacity", "specular_mode", "stencil_color",
    "stencil_compare", "stencil_flags", "stencil_mode", "stencil_opacity",
    "stencil_opacity_reference", "stencil_read_mask", "stencil_write_mask",
    "texture_filter", "texture_repeat", "transparency", "uv1_offset",
    "uv1_scale", "uv1_triplanar", "uv1_triplanar_sharpness",
    "uv1_world_triplanar", "uv2_offset", "uv2_scale", "uv2_triplanar",
    "uv2_triplanar_sharpness", "uv2_world_triplanar", "vertex_color_is_srgb",
    "vertex_color_use_as_albedo", "z_clip_scale",
}

VALID_ENV = {
    "adjustment_brightness", "adjustment_color_correction", "adjustment_contrast",
    "adjustment_enabled", "adjustment_saturation", "ambient_light_color",
    "ambient_light_energy", "ambient_light_sky_contribution",
    "ambient_light_source", "background_camera_feed_id", "background_color",
    "background_energy_multiplier", "background_intensity", "background_mode",
    "fog_aerial_perspective", "fog_density", "fog_depth_begin", "fog_depth_curve",
    "fog_depth_end", "fog_enabled", "fog_height", "fog_height_density",
    "fog_light_color", "fog_light_energy", "fog_mode", "fog_sky_affect",
    "fog_sun_scatter", "glow_blend_mode", "glow_bloom", "glow_enabled",
    "glow_hdr_luminance_cap", "glow_hdr_scale", "glow_hdr_threshold",
    "glow_intensity", "glow_levels", "glow_map", "glow_map_strength",
    "glow_mix", "glow_normalized", "glow_strength", "reflected_light_source",
    "sky", "sky_custom_fov", "sky_rotation", "ssao_ao_channel_affect",
    "ssao_detail", "ssao_enabled", "ssao_intensity", "ssao_light_affect",
    "ssao_power", "ssao_radius", "ssao_sharpness", "ssil_enabled",
    "ssil_intensity", "ssil_normal_rejection", "ssil_radius", "ssil_sharpness",
    "ssr_depth_tolerance", "ssr_enabled", "ssr_fade_in", "ssr_fade_out",
    "ssr_ray_count", "ssr_ray_length", "ssr_ray_step", "ssr_scale",
    "tonemap_agx_contrast", "tonemap_agx_white", "tonemap_exposure",
    "tonemap_mode", "tonemap_white", "volumetric_fog_albedo",
}

VALID_BASEMAT_ENUMS = {
    "SPECULAR_SCHLICK_GGX", "SPECULAR_TOON", "SPECULAR_DISABLED",
    "SHADING_MODE_UNSHADED", "SHADING_MODE_PER_PIXEL", "SHADING_MODE_PER_VERTEX",
    "CULL_BACK", "CULL_FRONT", "CULL_DISABLED", "TRANSPARENCY_DISABLED",
    "TRANSPARENCY_ALPHA", "TRANSPARENCY_ALPHA_SCISSOR", "TRANSPARENCY_ALPHA_HASH",
    "TRANSPARENCY_ALPHA_DEPTH_PRE_PASS", "DEPTH_DRAW_OPAQUE_ONLY",
    "DEPTH_DRAW_ALWAYS", "DEPTH_DRAW_DISABLED", "DEPTH_TEST_DEFAULT",
    "DEPTH_TEST_INVERTED",
}

# AABB methods in Godot 4. Note there is no translate(): a shifted box has to
# be built as AABB(pos + offset, size) and merged.
VALID_AABB_METHODS = {
    "abs", "encloses", "expand", "get_area", "get_center", "get_endpoint",
    "get_longest_axis", "get_longest_axis_index", "get_longest_axis_size",
    "get_shortest_axis", "get_shortest_axis_index", "get_shortest_axis_size",
    "get_support", "get_volume", "grow", "grow_individual", "grow_side",
    "has_height", "has_surface", "has_volume", "intersection", "intersects",
    "intersects_plane", "intersects_ray", "intersects_segment",
    "is_equal_approx", "is_finite", "merge",
}

# Names that read like AABB helpers but do not exist in Godot 4.
REMOVED_AABB_METHODS = {"translate", "translated", "scaled", "rotated", "expand_to"}

VALID_SHADER_RENDER_MODES = {
    "unshaded", "blend_mix", "blend_add", "blend_sub", "blend_mul",
    "blend_premul_alpha", "depth_draw_opaque", "depth_draw_always",
    "depth_draw_never", "depth_prepass_alpha", "depth_test_disabled",
    "depth_test_default", "depth_test_inverted", "cull_back", "cull_front",
    "cull_disabled", "diffuse_burley", "diffuse_lambert", "diffuse_lambert_wrap",
    "diffuse_toon", "specular_schlick_ggx", "specular_toon", "specular_disabled",
    "shadows_disabled", "ambient_light_disabled", "fog_disabled", "wireframe",
    "vertex_lighting", "world_vertex_coords", "skip_vertex_transform",
}


def strip_code(code: str) -> str:
    """Remove strings and comments so scanning does not trip on them."""
    out, i, n = [], 0, len(code)
    while i < n:
        if code.startswith('"""', i):
            j = code.find('"""', i + 3)
            i = n if j < 0 else j + 3
            out.append('""')
            continue
        c = code[i]
        if c in '"\'':
            q, j = c, i + 1
            while j < n:
                if code[j] == '\\':
                    j += 2
                    continue
                if code[j] == q:
                    break
                j += 1
            out.append('""')
            i = j + 1
            continue
        if c == '#':
            j = code.find('\n', i)
            i = n if j < 0 else j
            continue
        out.append(c)
        i += 1
    return ''.join(out)


def split_top(s: str) -> list:
    """Split a comma separated list, ignoring commas nested in brackets."""
    depth, out, cur = 0, [], ''
    for ch in s:
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(cur)
            cur = ''
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return [x.strip() for x in out]


def balanced_args(text: str, start: int) -> str:
    """Return the argument text of a call whose '(' is just before `start`."""
    i, depth, s = start, 1, start
    while i < len(text) and depth:
        if text[i] in '([{':
            depth += 1
        elif text[i] in ')]}':
            depth -= 1
        i += 1
    return text[s:i - 1]


def find_calls(text: str, name: str):
    for m in re.finditer(rf'(?<![A-Za-z0-9_]){name}\(', text):
        yield balanced_args(text, m.end())


def find_sig(text: str, name: str):
    m = re.search(rf'(?:static )?func {name}\(', text)
    if not m:
        return None
    return split_top(balanced_args(text, m.end()))


# --- individual checks --------------------------------------------------
def check_balance(path, code):
    s = strip_code(code)
    for o, c in (('{', '}'), ('(', ')'), ('[', ']')):
        d = s.count(o) - s.count(c)
        if d != 0:
            errors.append(f"{path.name}: unbalanced '{o}{c}' (diff {d})")
    if code.count('"""') % 2 != 0:
        errors.append(f"{path.name}: odd number of triple quotes")


def check_material_props(path, code):
    s = strip_code(code)
    for var in set(re.findall(r'var\s+(\w+)\s*:?\s*=\s*StandardMaterial3D\.new\(\)', code)):
        for m in re.finditer(rf'\b{var}\.(\w+)\s*=', s):
            if m.group(1) not in VALID_BASEMAT:
                errors.append(f"{path.name}: {var}.{m.group(1)} is not a valid "
                              f"BaseMaterial3D property")
    for var in set(re.findall(r'var\s+(\w+)\s*:?\s*=\s*Environment\.new\(\)', code)):
        for m in re.finditer(rf'\b{var}\.(\w+)\s*=', s):
            if m.group(1) not in VALID_ENV:
                errors.append(f"{path.name}: {var}.{m.group(1)} is not a valid "
                              f"Environment property")


def check_enums(path, code):
    s = strip_code(code)
    for m in re.finditer(r'BaseMaterial3D\.(\w+)', s):
        if m.group(1) not in VALID_BASEMAT_ENUMS:
            errors.append(f"{path.name}: unknown BaseMaterial3D enum "
                          f"'{m.group(1)}'")


def check_shaders(path, code):
    """Embedded GLSL: valid render modes, and ALBEDO/ALPHA written as needed."""
    for m in re.finditer(r'render_mode\s+([^;]+);', code):
        for mode in (x.strip() for x in m.group(1).split(',')):
            if mode not in VALID_SHADER_RENDER_MODES:
                errors.append(f"{path.name}: unsupported render_mode '{mode}'")
    for i, block in enumerate(re.findall(r'shader_type spatial;(.*?)"""', code, re.S)):
        if 'ALBEDO' not in block:
            errors.append(f"{path.name}: shader #{i} never writes ALBEDO")
        # a material that writes ALPHA goes to the transparent pipeline
        writes_alpha = 'ALPHA =' in block or 'ALPHA +=' in block
        additive = 'blend_add' in block
        if writes_alpha and not additive and 'blend_mix' not in block:
            errors.append(f"{path.name}: shader #{i} writes ALPHA without a "
                          f"blend mode (would break the opaque pipeline)")
        if 'COLOR.rgb' in block and 'vertex_color' not in code.lower():
            pass  # informational only


def check_builtin_methods(path, code):
    """Guard against Godot 3 leftovers on the built-in math types."""
    s = strip_code(code)
    for m in re.finditer(r'get_aabb\(\)\s*\.\s*(\w+)\s*\(', s):
        if m.group(1) not in VALID_AABB_METHODS:
            errors.append(f"{path.name}: AABB has no method '{m.group(1)}()'")
    # receivers that are plainly AABBs: by type declaration or by name
    recevrs = set(re.findall(r'\bvar\s+(\w+)\s*:?\s*=?\s*AABB\b', s))
    recevrs |= set(re.findall(r'\b(\w*(?:aabb|box|bounds)\w*)\b', s, re.I))
    for name in recevrs:
        for m in re.finditer(rf'\b{name}\s*\.\s*(\w+)\s*\(', s):
            if m.group(1) in REMOVED_AABB_METHODS:
                errors.append(f"{path.name}: {name}.{m.group(1)}() is not a "
                              f"Godot 4 AABB method")


def check_helper_signatures(path, code):
    """Every helper call must match its definition."""
    s = strip_code(code)
    for fn in ('_box', '_box_rot', '_push', '_push_prim', '_lamp', '_lights',
               '_add_details', '_add_wing', '_add_splitter', '_add_diffuser',
               '_add_mirrors', '_add_exhausts', '_add_blade', '_add_gill',
               '_add_shell', '_commit_shell', '_tri_quad', '_tri_cap', '_tri',
               '_ring_point', '_station_center', '_is_glass_quad', '_section_at',
               '_make_multimesh', '_tire_mesh', '_rim_mesh', '_rubber_material',
               '_add_wheels', 'spin_wheels', '_add_contact_shadow'):
        params = find_sig(s, fn)
        if params is None:
            continue
        req = sum(1 for p in params if '=' not in p)
        mx = len(params)
        for a in find_calls(s, fn):
            n = len(split_top(a))
            if not (req <= n <= mx):
                errors.append(f"{path.name}: {fn}() called with {n} args "
                              f"(need {req}..{mx}): {a.strip()[:60]}")


def check_return_types(path, code):
    """`var x: T = local_fn(...)` must not contradict local_fn's return type.

    Catches the class of error Godot reports as "Cannot assign a value of type
    Dictionary to variable \"mats\" with specified type Array": a typed local
    initialised from a helper whose signature says otherwise."""
    s = strip_code(code)
    rets = {}
    for m in re.finditer(r'\bfunc (\w+)\s*\([^)]*\)\s*->\s*([\w\[\]\.]+)\s*:', s):
        rets[m.group(1)] = m.group(2)
    for m in re.finditer(r'\bvar (\w+)\s*:\s*([\w\[\]\.]+)\s*=\s*(\w+)\s*\(', s):
        name, typ, fn = m.group(1), m.group(2), m.group(3)
        want = rets.get(fn)
        if want is not None and want != typ:
            errors.append(f"{path.name}: var {name}: {typ} = {fn}() but "
                          f"{fn}() returns {want}")


def check_grp_members(path, code):
    s = strip_code(code)
    m = re.search(r'enum Grp \{([^}]+)\}', s)
    if not m:
        return
    members = [x.strip() for x in m.group(1).split(',') if x.strip()]
    for mm in re.finditer(r'Grp\.(\w+)', s):
        if mm.group(1) not in members and mm.group(1) != 'values':
            errors.append(f"{path.name}: unknown Grp member 'Grp.{mm.group(1)}'")


def check_cards_fields(path, code, car_data_code):
    fields = set(re.findall(r'@export var (\w+)', car_data_code))
    s = strip_code(code)
    for m in re.finditer(r'\bd\.(\w+)', s):
        if m.group(1) not in fields:
            errors.append(f"{path.name}: d.{m.group(1)} is not a CarData field")


def check_wiring():
    rc = (ROOT / "scripts/racer_controller.gd").read_text()
    mc = (ROOT / "scripts/main_controller.gd").read_text()
    cb = (ROOT / "scripts/car_builder.gd").read_text()
    if 'func attach_mesh' not in rc:
        errors.append("racer_controller: attach_mesh() missing")
    if 'r.attach_mesh(mesh)' not in mc:
        errors.append("main_controller: must call r.attach_mesh(mesh)")
    if 'r.add_child(mesh)' in mc:
        errors.append("main_controller: car mesh must not be added to the body root")
    if 'r.mesh_root = mesh' in mc:
        errors.append("main_controller: mesh_root is owned by attach_mesh()")
    if mc.count('build_car(') < 2:
        errors.append("main_controller: expected a garage and a race build_car call")
    if '"CarShadow"' not in rc:
        errors.append("racer_controller: does not look up the 'CarShadow' node")
    if '"CarShadow"' not in cb:
        errors.append("car_builder: the shadow node must be named 'CarShadow'")
    # wheels: the builder and the spinner must agree on the node names
    for nm in ("WheelTires", "WheelRims"):
        if f'"{nm}"' not in cb:
            errors.append(f"car_builder: node '{nm}' is never created")
    if "spin_wheels" not in rc:
        errors.append("racer_controller: the wheels are never spun")
    if 'CarBuilder.spin_wheels' not in rc:
        errors.append("racer_controller: must call CarBuilder.spin_wheels()")
    if 'CarBuilder.spin_wheels(mesh_root' in rc:
        errors.append("racer_controller: pass the cached wheel list, not the mesh root")
    # the contact shadow must fade smoothly, not toggle on/off
    if '_shadow.visible = is_on_floor()' in rc:
        errors.append("racer_controller: the shadow should fade, not toggle")
    if '_shadow_mat' not in rc:
        errors.append("racer_controller: the shadow material is not cached")
    if 'set_shader_parameter("opacity"' not in rc:
        errors.append("racer_controller: the shadow opacity is never animated")
    # the wheel roll must follow the car's forward axis (-Z)
    if 'fwd: Vector3 = -global_transform.basis.z' not in rc:
        errors.append("racer_controller: forward axis must be -basis.z")
    if '_wheel_angle - fwd_speed' not in rc:
        errors.append("racer_controller: the wheel roll sign is wrong")
    # shadow constants must match between the builder and the controller
    if 'SHADOW_OPACITY' not in cb:
        errors.append("car_builder: SHADOW_OPACITY constant is missing")
    if 'CarBuilder.SHADOW_OPACITY' not in rc:
        errors.append("racer_controller: must use CarBuilder.SHADOW_OPACITY")
    # every move_and_slide must go through _move() so the shadow follows
    rcs = strip_code(rc)
    direct = len(re.findall(r'(?<![A-Za-z0-9_])move_and_slide\(\)', rcs))
    wrapper = re.search(r'func _move\(.*?\n\n', rcs, re.S)
    inside = len(re.findall(r'move_and_slide\(\)', wrapper.group(0))) if wrapper else 0
    if direct != inside:
        errors.append(f"racer_controller: {direct} move_and_slide() call(s) but "
                      f"only {inside} inside _move()")
    # _move() must receive the delta it needs for the wheel roll
    for m in re.finditer(r'(?<![A-Za-z0-9_])_move\(\)', rcs):
        errors.append("racer_controller: _move() must be called with delta")
    if 'func _move(delta: float)' not in rcs:
        errors.append("racer_controller: _move() must take a delta parameter")


# --- run ----------------------------------------------------------------
for rel in FILES:
    p = ROOT / rel
    if not p.exists():
        errors.append(f"missing file {rel}")
        continue
    code = p.read_text()
    check_balance(p, code)
    check_material_props(p, code)
    check_enums(p, code)
    check_shaders(p, code)
    check_builtin_methods(p, code)
    check_helper_signatures(p, code)
    check_return_types(p, code)
    check_grp_members(p, code)
    if rel == "scripts/car_builder.gd":
        check_cards_fields(p, code, (ROOT / "scripts/car_data.gd").read_text())

check_wiring()

print("=" * 64)
if errors:
    print(f"FAILED with {len(errors)} error(s):")
    for e in errors:
        print(f"  - {e}")
    sys.exit(1)
print("OK: no issues found")
