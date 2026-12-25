// Shell geometry: clouds, atmosphere, rings and star field. Each is a mesh whose
// colour and opacity are computed per vertex (strict geometry-only rule);
// the fragment stage only interpolates. Output is linear HDR (#24).
#include <metal_stdlib>
using namespace metal;

struct ShellOut {
    float4 position [[position]];
    float4 color;
    float pointSize [[point_size]];
};

struct ShellUniforms {
    float3 camRelCentre; // planet centre minus camera, in planet radii
    float radius;        // shell radius in planet radii
    int mode;            // 0 cloud, 1 atmosphere
    float weight;        // atmosphere: share left to the shell when the sky pass blends in
    float pad[2];
};

vertex ShellOut shellVertex(device const packed_float3 *dirs [[buffer(0)]],
                            constant PlanetParams &P [[buffer(1)]],
                            constant ShellUniforms &U [[buffer(2)]],
                            uint vid [[vertex_id]]) {
    float3 localDir = float3(dirs[vid]);
    float3 dir = (P.planetRot * float4(localDir, 0)).xyz;
    float3 camRel = U.camRelCentre + dir * U.radius;
    ShellOut o;
    o.position = P.viewProj * float4(camRel, 1);
    o.pointSize = 1;
    float3 l = P.sunDir;
    float mu = dot(dir, l);
    float3 view = normalize(camRel);
    if (U.mode == 0) {
        float d = cloudDensity(localDir, P);
        // Lit side bright, forward-scattering silver lining near the terminator.
        float light = saturate(mu * 1.1 + 0.1);
        float3 sunTint = mix(float3(1.0, 0.45, 0.2), float3(1), saturate(mu * 4.0));
        float3 c = P.sunColor * sunTint * light * (0.85 + 0.15 * d);
        o.color = float4(c * d, d * 0.95); // premultiplied
    } else {
        // Single-scattering approximation evaluated at shell vertices.
        float viewMu = dot(-view, dir);            // grazing at the limb
        float path = 1.0 / max(abs(viewMu), 0.06);  // longer path at the limb
        float phase = 0.75 * (1.0 + pow(dot(view, l), 2.0));
        float3 beta = float3(0.18, 0.42, 1.0);
        float3 tintedBeta = mix(beta, P.atmoColor, 0.5);
        float day = saturate(mu * 2.5 + 0.35);
        // Sunset reddening where light travels far through the air.
        float3 red = exp(-tintedBeta * 2.2 / max(mu + 0.12, 0.04));
        float3 scatter = P.sunColor * tintedBeta * day * phase * mix(float3(1), red * 3.0, saturate(1 - mu * 3.0));
        float a = saturate(path * 0.045 * P.atmoDensity);
        o.color = float4(scatter * a * 0.9, 0); // additive
    }
    return o;
}

// Atmosphere evaluated per pixel: the shell mesh only bounds the ray; the
// fragment integrates single scattering along it through air whose density
// falls off exponentially with height. No hard top edge, sunsets from the
// long light path, still no textures.
struct AtmoOut {
    float4 position [[position]];
    float3 camRel;       // fragment position relative to the camera
};

vertex AtmoOut atmoVertex(device const packed_float3 *dirs [[buffer(0)]],
                          constant PlanetParams &P [[buffer(1)]],
                          constant ShellUniforms &U [[buffer(2)]],
                          uint vid [[vertex_id]]) {
    float3 dir = (P.planetRot * float4(float3(dirs[vid]), 0)).xyz;
    AtmoOut o;
    o.camRel = U.camRelCentre + dir * U.radius;
    o.position = P.viewProj * float4(o.camRel, 1);
    return o;
}

// Ray–sphere intersection from the origin; returns (near, far) or (1, 0) on miss.
inline float2 raySphere(float3 rd, float3 centre, float r) {
    float b = dot(rd, centre);
    float c = dot(centre, centre) - r * r;
    float disc = b * b - c;
    if (disc < 0) return float2(1, 0);
    float s = sqrt(disc);
    return float2(b - s, b + s);
}

fragment float4 atmoFragment(AtmoOut in [[stage_in]],
                             constant PlanetParams &P [[buffer(1)]],
                             constant ShellUniforms &U [[buffer(2)]]) {
    float3 rd = normalize(in.camRel);
    float3 C = U.camRelCentre;
    float top = U.radius;
    float2 ta = raySphere(rd, C, top);
    if (ta.y <= ta.x) discard_fragment();
    float t0 = max(ta.x, 0.0), t1 = ta.y;
    // Stop at the ground (smooth sphere). Where the ray hits the ground the
    // surface shader already adds aerial perspective; fade this pass out for
    // steep views so it only continues the limb glow (no double haze).
    float2 tg = raySphere(rd, C, 1.0);
    float groundW = 1.0;
    if (tg.y > tg.x && tg.x > 0) {
        t1 = min(t1, tg.x);
        float3 hitN = normalize(rd * tg.x - C);
        groundW = mix(0.4, 1.0, 1.0 - smoothstep(0.03, 0.3, dot(-rd, hitN)));
    }
    if (t1 <= t0 || groundW <= 0.0) discard_fragment();
    float H = (top - 1.0) * 0.22;                       // scale height
    // Vertical optical depth ~0.1 (blue) at density 1, like Earth's ~0.3 scaled
    // for the exaggerated shell; the limb path is ~40x longer and saturates.
    float3 beta = mix(float3(0.18, 0.42, 1.0), P.atmoColor, 0.5) * P.atmoDensity / max(H, 1e-4) * 0.1;
    float3 l = P.sunDir;
    float cosT = dot(rd, l);
    float phaseR = 0.75 * (1.0 + cosT * cosT);
    // Mie forward lobe: bright haze around the sun and on the sunset limb.
    float g = 0.76;
    float phaseM = (1 - g * g) / pow(1 + g * g - 2 * g * cosT, 1.5) * 0.08;
    const int N = 16;
    float dt = (t1 - t0) / float(N);
    // Per-pixel jitter of the sample positions (interleaved gradient noise):
    // turns step artefacts from the finite sample count into fine grain.
    float2 fc = in.position.xy;
    float jit = fract(52.9829189 * fract(dot(fc, float2(0.06711056, 0.00583715))));
    float3 sum = 0; float odView = 0;
    float3 aur = 0;
    // Magnetic poles: spin axis tilted by a seeded ~10° offset.
    float3 spin = normalize((P.planetRot * float4(0, 1, 0, 0)).xyz);
    float3 magAxis = normalize(spin + 0.17 * normalize(cross(spin, float3(0.3, 0.1, 0.9))));
    for (int i = 0; i < N; i++) {
        float t = t0 + (float(i) + jit) * dt;
        float3 x = rd * t - C;                          // relative to planet centre
        float r = length(x);
        float dens = exp(-(r - 1.0) / H);
        if (P.aurora > 0.001) {
            // Auroral oval at ~70° magnetic latitude, curtains in a thin
            // height band, rippled along the oval; only out of sunlight.
            // Cheap rejects first: most samples are far from the oval or lit.
            float3 xn = x / r;
            float ml = abs(dot(xn, magAxis));
            float dark = 1.0 - smoothstep(-0.15, 0.05, dot(xn, l));
            float hgt = (r - 1.0) / max(top - 1.0, 1e-4);
            float band = smoothstep(0.08, 0.2, hgt) * (1.0 - smoothstep(0.35, 0.75, hgt));
            if (ml > 0.84 && dark * band > 0.001) {
                float3 tang = normalize(cross(magAxis, xn) + 1e-5);
                float wob = gnoise(tang * 6.0 + P.seedOffset + P.time * 0.05) * 0.04;
                float oval = exp(-pow((ml - 0.94 - wob) / 0.022, 2.0));
                float curtain = 0.5 + 0.5 * gnoise(tang * 40.0 + P.seedOffset * 2.0 + P.time * 0.2);
                // Green oxygen line low, red higher up.
                float3 ac = mix(float3(0.15, 1.0, 0.45), float3(0.9, 0.2, 0.35), smoothstep(0.25, 0.6, hgt));
                if (P.kind != 0) ac = float3(0.55, 0.35, 1.0);   // H₂ aurora on giants: violet
                aur += ac * oval * band * curtain * dark * dt;
            }
        }
        odView += dens * dt;
        // Optical depth towards the sun: Chapman-like closed form.
        float mu = dot(x / r, l);
        float odSun = dens * H / max(mu + 0.15 * sqrt(H / 0.006), 0.02);
        // Soft planet shadow: how far the sun ray passes above the ground,
        // relative to a scale height, instead of a hard lit/unlit switch.
        float along = dot(x, l);
        float miss = along > 0 ? 1e3 : length(x - l * along) - 1.0;
        float lit = smoothstep(-0.5 * H, 1.5 * H, miss);
        float3 tr = exp(-beta * (odView + odSun));
        sum += dens * dt * tr * lit;
    }
    float3 col = P.sunColor * sum * beta * (phaseR + phaseM) * 0.8 * groundW;
    // Haze (Titan, Venus): a thick, coloured aerosol layer. Adds light
    // scattered by the haze in its own tint, broadest at the limb.
    col += P.cloudColor * P.sunColor * sum * P.haze * 0.9 * (0.3 + phaseM * 2.0) / max(H, 1e-4) * 0.02 * groundW;
    col += aur * P.aurora * 14.0 / max(top - 1.0, 1e-4);
    col *= U.weight;
    // Linear HDR (#24): banding in the twilight gradient is dithered once,
    // after tone mapping, in the post pass.
    return float4(col, 0);
}

fragment float4 shellFragment(ShellOut in [[stage_in]]) {
    float3 c = in.color.rgb;
    return float4(sceneOut(c), in.color.a);
}

// Cloud layer drawn on the same adaptive quadtree patches as the ground, so
// cloud detail refines with zoom like the terrain does. Density, lighting and
// opacity are all evaluated per vertex.
vertex ShellOut cloudPatchVertex(device const SurfaceVertex *verts [[buffer(0)]],
                                 constant PlanetParams &P [[buffer(1)]],
                                 constant DrawPatch &D [[buffer(2)]],
                                 constant ShellUniforms &U [[buffer(3)]],
                                 uint vid [[vertex_id]]) {
    float3 local = normalize(float3(verts[vid].position) + D.centreLocal);
    float3 dir = (P.planetRot * float4(local, 0)).xyz;
    float3 rotCentre = (P.planetRot * float4(D.centreLocal, 0)).xyz;
    // Offset relative to patch centre keeps precision when flying close.
    float3 camRel = D.centreRel + (dir - rotCentre) * U.radius;
    ShellOut o;
    o.position = P.viewProj * float4(camRel, 1);
    o.pointSize = 1;
    // Moving weather (#62): beyond D.pad (planet radii) density comes from
    // the weather clock every frame; close vertices keep the value cached at
    // generation time, which dense low-flight patches could not afford per
    // frame. Per vertex, so neighbouring patches agree on shared edges.
    float d = verts[vid].cloud;
    float liveShare = smoothstep(D.pad, D.pad * 2.0, length(camRel));
    if (P.weatherDays != 0.0 && liveShare > 0.0) {
        float live = cloudDensity(local, P, clamp(5 + D.depth, 6, 13));
        d = mix(d, live, liveShare);
    }
    float mu = dot(dir, P.sunDir);
    float3 view = normalize(camRel);
    // Thickness from density: thin veils (cirrus-like) are translucent and
    // bright; dense cores are opaque, and seen from below (low flight) they
    // show a dark, grey underside.
    float thick = smoothstep(0.15, 0.9, d);
    float light = saturate(mu * 1.1 + 0.1);
    // Twilight: light grazing through the long air path reddens; the cloud
    // tops keep the sun a little past the ground terminator.
    float3 sunTint = mix(float3(1.0, 0.42, 0.18), float3(1), saturate(mu * 4.0));
    float glow = smoothstep(-0.08, 0.02, mu) * (1.0 - smoothstep(0.02, 0.15, mu));
    float below = saturate(dot(view, dir));          // looking up at the cloud base
    float shade = mix(1.0, mix(0.85, 0.35, thick), below);
    // Top side: thicker clouds a touch brighter (multiple scattering).
    float3 c = P.sunColor * sunTint * (light * (0.75 + 0.3 * thick) + glow * 0.25) * shade;
    // Cloud albedo: tinted per world (yellow-white sulphuric acid on Venus,
    // orange tholin haze on Titan) with darker, more saturated bands in
    // overcast decks so the planet is not a single-coloured ball.
    float tone = P.cloudCoverage > 0.85 ? cloudTone(local, P) : 1.0;
    float3 tint = mix(P.cloudColor * P.cloudColor * 0.7, P.cloudColor, tone);
    c *= mix(tint, P.cloudColor, 0.15 * thick);
    // Ambient sky light keeps undersides from going black.
    c += P.atmoColor * 0.04 * P.atmoDensity * saturate(mu + 0.3);
    // City glow on cloud bases at night: thick decks above cities light up
    // orange from below, as seen from orbit and from the ground.
    float glowC = verts[vid].skyglow;
    if (glowC > 0.001) {
        float night = 1.0 - smoothstep(-0.12, 0.05, mu);
        // Magma oceans light the steam decks from below on both sides.
        float3 lc = P.proto == 1 ? float3(1.0, 0.38, 0.12) : cityLightColor(P);
        if (P.proto == 1) night = 1.0;
        c += lc * glowC * night * mix(0.15, 0.5, thick) * mix(0.6, 1.0, below);
    }
    float alpha = d * mix(0.55, 0.98, thick);
    o.color = float4(c * alpha, alpha);
    return o;
}

// Rings: annulus mesh with fine radial resolution; gaps and ringlets come from
// a 1D hash along radius, so detail is in vertex colour, not an image.
struct RingVertex { packed_float2 rt; }; // radius in planet radii, angle

// Ring vertices carry colour and density; the planet's shadow is evaluated
// per fragment from the interpolated ring-plane position, so its edge is a
// smooth curve with a penumbra instead of steps along the mesh segments.
struct RingOut {
    float4 position [[position]];
    float4 color;        // lit colour (premultiplied by density), alpha
    float3 emit;         // light that does not depend on the sun (magma underlight)
    float3 world;        // point relative to the planet centre (world frame, radii)
};

vertex RingOut ringVertex(device const RingVertex *verts [[buffer(0)]],
                          constant PlanetParams &P [[buffer(1)]],
                          constant ShellUniforms &U [[buffer(2)]],
                          uint vid [[vertex_id]]) {
    float x = verts[vid].rt.x, t = verts[vid].rt.y;
    float r = mix(P.ringInner, P.ringOuter, x);
    float3 local = float3(cos(t) * r, 0, sin(t) * r);
    float3 p = (P.planetRot * float4(local, 0)).xyz;
    float3 camRel = U.camRelCentre + p;
    RingOut o;
    o.position = P.viewProj * float4(camRel, 1);
    o.world = p;
    float dens = ringDensity(x, P);
    float3 toSun = P.sunDir;
    float3 col = P.ringColor * (0.6 + 0.4 * gnoise(float3(x * 90.0, 1, 2)));
    float lit = 0.5 + 0.5 * abs(dot(normalize((P.planetRot * float4(0, 1, 0, 0)).xyz), toSun));
    float3 emit = 0;
    if (P.proto == 1) {
        // Impact debris around a magma world: a broad, clumpy, dusty band of
        // dark grey-brown rock and glass instead of Saturn-like ringlets.
        float2 q = local.xz;
        dens = debrisDensity(x, q, P);
        float grain = gnoise(float3(q * 22.0 + P.seedOffset.xy, 5.0)) * 0.5 + 0.5;
        col = mix(float3(0.16, 0.14, 0.12), float3(0.24, 0.18, 0.13), grain) * (0.8 + 0.4 * grain);
        // Dusty particles scatter little and evenly: flatter lighting than ice.
        lit = 0.55 + 0.25 * lit;
        // Faint orange underlight from the glowing magma surface, falling off
        // with distance from the planet (planet-facing sides of the clods).
        emit = float3(1.0, 0.36, 0.10) * 0.10 / (r * r) * (0.7 + 0.6 * grain);
    }
    o.color = float4(col * P.sunColor * lit * dens, dens * 0.9);
    o.emit = emit * dens;
    return o;
}

fragment float4 ringFragment(RingOut in [[stage_in]], constant PlanetParams &P [[buffer(1)]]) {
    // Planet shadow: distance of the sun ray through this point from the
    // planet centre. Penumbra ~1 % of the radius (the sun's disc plus a
    // little atmosphere), wide enough to stay smooth at any zoom.
    float3 p = in.world;
    float along = dot(p, P.sunDir);
    float perp = length(p - P.sunDir * along);
    float shadow = along < 0 ? mix(0.05, 1.0, smoothstep(0.985, 1.01, perp)) : 1.0;
    float3 c = in.color.rgb * shadow + in.emit;
    return float4(sceneOut(c), in.color.a);
}

// Orientation guides: equator ring and spin axis as thin line strips. Drawn
// without depth; each vertex is hidden when the planet sphere lies between it
// and the camera, so the far side of the ring and the axis inside the planet
// disappear while the guide never sinks under mountains.
struct GuideVertex { packed_float3 local; float kind; };

vertex ShellOut guideVertex(device const GuideVertex *verts [[buffer(0)]],
                            constant PlanetParams &P [[buffer(1)]],
                            constant ShellUniforms &U [[buffer(2)]],
                            uint vid [[vertex_id]]) {
    GuideVertex v = verts[vid];
    float3 p = (P.planetRot * float4(float3(v.local), 0)).xyz;
    float3 camRel = U.camRelCentre + p;
    ShellOut o;
    o.position = P.viewProj * float4(camRel, 1);
    o.pointSize = 1;
    // Ray from the camera (origin) to the vertex against a sphere just inside the surface.
    float tp = length(camRel);
    float3 d = camRel / max(tp, 1e-9);
    float b = dot(d, U.camRelCentre);
    float r = 0.998;
    float disc = b * b - (dot(U.camRelCentre, U.camRelCentre) - r * r);
    float vis = 1.0;
    if (disc > 0) {
        float t0 = b - sqrt(disc);
        vis = smoothstep(-0.004, 0.0, t0 - tp);
    }
    float3 col; float a;
    if (v.kind == 0) { col = float3(0.85, 0.9, 1.0); a = 0.45; }
    else if (v.kind > 0) { col = float3(1.0, 0.55, 0.45); a = 0.75; }
    else { col = float3(0.5, 0.7, 1.0); a = 0.75; }
    // Axis fades out towards its tips.
    if (v.kind != 0) a *= smoothstep(1.45, 1.2, abs(float3(v.local).y));
    a *= vis * U.radius; // radius carries the overall guide opacity
    o.color = float4(col * a, a); // premultiplied
    return o;
}

// Star field: points with per-vertex colour and brightness.
struct StarVertex { packed_float3 dir; packed_float3 color; };

vertex ShellOut starVertex(device const StarVertex *stars [[buffer(0)]],
                           constant PlanetParams &P [[buffer(1)]],
                           uint vid [[vertex_id]]) {
    StarVertex s = stars[vid];
    ShellOut o;
    float4 clip = P.viewProj * float4(float3(s.dir) * 1000.0, 1);
    o.position = clip;
    o.pointSize = 1.5 + length(float3(s.color)) * 1.2;
    o.color = float4(float3(s.color), 1);
    return o;
}

fragment float4 starFragment(ShellOut in [[stage_in]], float2 pc [[point_coord]]) {
    float d = length(pc - 0.5) * 2.0;
    float a = saturate(1.0 - d);
    return float4(in.color.rgb * a * a, 0);
}

// The star's disc at its real angular size, plus a soft glow, as a far
// billboard in the sun direction. Drawn before the surface, so the planet and
// its atmosphere cover it.
struct SunOut {
    float4 position [[position]];
    float2 uv;   // in disc radii
};

// kSunQuad, kSunDiscGain, ... come from StarLook.swift (prepended by ShaderLibrary).

vertex SunOut sunVertex(constant PlanetParams &P [[buffer(1)]], uint vid [[vertex_id]]) {
    float3 l = normalize(P.sunDir);
    float3 t1 = normalize(cross(abs(l.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), l));
    float3 t2 = cross(l, t1);
    float2 c = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0) * kSunQuad;
    float r = tan(max(P.sunAngularRadius, 1e-4)) * 1000.0;
    float3 w = l * 1000.0 + (t1 * c.x + t2 * c.y) * r;
    SunOut o;
    o.position = P.viewProj * float4(w, 1);
    o.uv = c;
    return o;
}

fragment float4 sunFragment(SunOut in [[stage_in]], constant PlanetParams &P [[buffer(1)]]) {
    float d = length(in.uv);
    // Limb-darkened disc with an antialiased edge, then a falling glow.
    float edge = fwidth(d) + 1e-3;
    float disc = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, d);
    float limb = sqrt(saturate(1.0 - d * d));
    float3 core = P.sunColor * disc * (kSunLimbBase + kSunLimbWeight * limb) * kSunDiscGain;
    float glow = exp(-max(d - 1.0, 0.0) * kSunGlowFalloff) * (1.0 - disc) * kSunGlowGain;
    float3 c = core + P.sunColor * glow * smoothstep(kSunQuad, kSunQuad * kSunGlowFadeStart, d);
    return float4(sceneOut(c), 0);
}
