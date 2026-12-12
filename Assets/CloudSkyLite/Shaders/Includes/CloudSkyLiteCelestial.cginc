#ifndef CLOUDSKY25D_CELESTIAL_INCLUDED
#define CLOUDSKY25D_CELESTIAL_INCLUDED

// ============================================================================
// CloudSky 2.5D - Moon, Lunar Corona, Stars/Milky Way, and Double Rainbow
//   - Zero fwidth/ddx/ddy inside dynamic branches (D3D11 fxc safe!)
//   - Reuses shared cs25d_Linear_Clamp_sampler / cs25d_Trilinear_Repeat_sampler
//   - Compatible with CloudSky's HYG v4.4 _RealStarData (.Load = 0 samplers)
//     AND built-in procedural starfield + Milky Way fallback!
// ============================================================================

#include "Packages/com.vrchat.base/ShaderLibrary/VRCTime.cginc"

CS25D_TEX2D(_MoonAlbedoTex);
float _MoonEnabled;
float _AutoOppositeMoon;
float _MoonUseOverrideDate;
float _MoonOverrideDays;
float _CloudSkyLiteEditorUtcDays;
float4 _MoonDirection;
float4 _MoonColor;
float _MoonIntensity;
float _MoonDiskIntensity;
float _MoonAngularRadius;
float _MoonRotation;
float _LunarCoronaStrength;

#if defined(_CLOUDSKY25D_STARS)
float _StarsEnabled;
float _StarSource; // 0 = Procedural, 1 = Real HYG Catalog
float _StarIntensity;
float _StarDensity;
float _StarSize;
float _StarScintillation;
float _StarSeed;
float _StarLimitMagnitude;
float4 _StarRotation;
float _StarsAutoVisibility;

float _GalaxyEnabled;
float _GalaxyIntensity;
float _GalaxySaturation;
float _GalaxyContrast;
float _GalaxySource;      // 1 = ESO observed panorama (galactic), 2 = NASA SVS 2020 clean HDR (equatorial)
float _GalaxyFineDetail;  // observed-panorama procedural fine modulation
float4 _WorldToEquatorial0;
float4 _WorldToEquatorial1;
float4 _WorldToEquatorial2;

#if defined(SHADER_API_D3D11)
Texture2D _RealStarData;
#else
sampler2D _RealStarData;
#endif
float4 _RealStarData_TexelSize;
CS25D_TEX2D(_ObservedGalaxyTex);
float4 _ObservedGalaxyTex_TexelSize;
#endif

// Rainbow uniforms (0 texture fetches!)
float _RainbowEnabled;
float _RainbowIntensity;
float _SecondaryRainbowIntensity;
float _RainbowWidth;
float4 _RainbowPose; // x: azimuth offset deg, y: elevation offset deg, z: roll deg, w: arc span deg (360=full)

// Meteor shower uniforms (0 texture fetches, fully analytic)
float _MeteorEnabled;
float _MeteorRate;
float _MeteorBrightness;
float _MeteorFireballRatio;
float4 _MeteorRadiant;  // x: radiant elevation (deg), y: radiant azimuth (deg), z/w: reserved

// ----------------------------------------------------------------------------
// Physical Moon Disk & Phase (Lommel-Seeliger + Jensen Opposition Backscatter)
// ----------------------------------------------------------------------------
// 2000-01-06 18:14:00 UTC (Unix 947182440) = J2000 reference New Moon; synodic month = 29.530588853 days.
float CS25DLunarDaysSinceRef()
{
    if (_MoonUseOverrideDate > 0.5)
        return _MoonOverrideDays;
    uint vrcUtc = VRC_GetUTCUnixTimeInSeconds();
    if (vrcUtc > 947182440u)
    {
        uint elapsed = vrcUtc - 947182440u;
        return (float)(elapsed / 86400u) + (float)(elapsed % 86400u) / 86400.0;
    }
    return _CloudSkyLiteEditorUtcDays;
}

float3 CS25DResolveMoonDirection(float3 sunDir, float sunTiltDeg, float sunAzDeg)
{
    if (_AutoOppositeMoon > 1.5)
    {
        const float synodicMonth = 29.530588853;
        float cycle = frac(CS25DLunarDaysSinceRef() / synodicMonth);
        if (cycle < 0.0) cycle += 1.0;
        float elong = cycle * (2.0 * CS25D_PI);

        float tiltRad = radians(clamp(sunTiltDeg, 0.0, 75.0));
        float azRad = radians(sunAzDeg);
        float sA, cA;
        sincos(azRad, sA, cA);
        float3 localN = float3(0.0, sin(tiltRad), cos(tiltRad));
        float3 orbitN = float3(localN.x * cA - localN.z * sA, localN.y, localN.x * sA + localN.z * cA);
        float3 orthoSun = cross(orbitN, sunDir);
        if (dot(orthoSun, orthoSun) < 1e-6)
            orthoSun = cross(float3(0.0, 0.0, 1.0), sunDir);
        orthoSun = normalize(orthoSun);
        orbitN = normalize(cross(sunDir, orthoSun));

        float sE, cE;
        sincos(elong, sE, cE);
        // Move eastward along the solar orbital plane by elongation, plus ~5.14 deg lunar inclination.
        float3 moon = cE * sunDir - sE * orthoSun + 0.089 * sin(elong * 1.07 + 0.4) * orbitN;
        return normalize(moon);
    }
    if (_AutoOppositeMoon > 0.5)
    {
        // Natural slight orbital inclination so the moon isn't locked strictly in Earth's eclipse shadow
        float3 opp = float3(-sunDir.x, -sunDir.y, -sunDir.z);
        float3 tilted = normalize(opp + float3(0.08, 0.14, -0.06));
        return tilted;
    }
    return normalize(_MoonDirection.xyz + float3(0.0, 1e-6, 0.0));
}

float CS25DMoonReflectance(float mu0, float mu, float phaseAngle)
{
    mu0 = max(mu0, 0.0);
    mu = max(mu, 0.0);
    if (mu0 <= 0.0 || mu <= 0.0)
        return 0.0;
    float backscatter = 1.0;
    if (phaseAngle < 0.5 * CS25D_PI)
    {
        float x = 0.6 / max(tan(phaseAngle), 1e-5);
        float atten = exp(-x);
        float integ = (x < 0.001) ? (1.0 - 0.5 * x + x * x / 6.0) : ((1.0 - atten) / x);
        backscatter = 2.0 - 0.5 * integ * (3.0 - atten);
    }
    float c = cos(phaseAngle);
    float phase = (sin(phaseAngle) + (CS25D_PI - phaseAngle) * c) / CS25D_PI
                + 0.1 * (1.0 - 0.5 * c) * (1.0 - 0.5 * c);
    return 2.0 * mu0 / max(mu0 + mu, 1e-5) * backscatter * phase / 2.05;
}

float CS25DMoonOcclusion(float3 direction, float3 moonDir, float rayFootprint)
{
    if (dot(direction, moonDir) <= 0.0)
        return 0.0;
    float3 refUp = abs(moonDir.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(0.0, 0.0, 1.0);
    float3 right = normalize(cross(refUp, moonDir));
    float3 up = cross(moonDir, right);
    float radius = sin(clamp(_MoonAngularRadius, 0.05, 5.0) * (CS25D_PI / 180.0));
    float projR = length(float2(dot(direction, right), dot(direction, up))) / max(radius, 1e-5);
    float edgeW = max(rayFootprint / max(radius, 1e-5), 0.002);
    return 1.0 - smoothstep(1.0 - edgeW, 1.0 + edgeW, projR);
}

float3 CS25DMoonDisk(float3 direction, float3 moonDir, float3 sunDir, float heightKm, float rayFootprint)
{
    float facing = dot(direction, moonDir);
    if (facing <= 0.0)
        return 0.0;

    float3 refUp = abs(moonDir.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(0.0, 0.0, 1.0);
    float3 right = normalize(cross(refUp, moonDir));
    float3 up = cross(moonDir, right);
    float radius = sin(clamp(_MoonAngularRadius, 0.05, 5.0) * (CS25D_PI / 180.0));
    float2 transverse = float2(dot(direction, right), dot(direction, up));
    float projR = length(transverse) / max(radius, 1e-5);
    float edgeW = max(rayFootprint / max(radius, 1e-5), 0.002);
    float disk = 1.0 - smoothstep(1.0 - edgeW, 1.0 + edgeW, projR);
    if (disk <= 0.0)
        return 0.0;

    float tSq = dot(transverse, transverse);
    float root = sqrt(max(radius * radius - tSq, 0.0));
    float dist = facing - root;
    float2 tanN = transverse * dist / max(radius, 1e-5);
    float nearN = (tSq + facing * root) / max(radius, 1e-5);
    float3 localN = normalize(float3(tanN, nearN));
    float3 worldN = localN.x * right + localN.y * up - localN.z * moonDir;

    // In RealTimeLunarPhase mode, use the exact physical sun direction; in OppositeSun mode, keep a subtle offset for 3D relief
    float3 surfaceSun = (_AutoOppositeMoon > 1.5) ? sunDir : normalize(sunDir + float3(0.18, 0.06, -0.14));
    float phaseAngle = acos(clamp(dot(-moonDir, surfaceSun), -1.0, 1.0));
    float refl = CS25DMoonReflectance(dot(worldN, surfaceSun), dot(worldN, -direction), phaseAngle);

    float rot = _MoonRotation * (CS25D_PI / 180.0);
    float sR, cR;
    sincos(rot, sR, cR);
    float2 rXY = float2(localN.x * cR + localN.y * sR, localN.y * cR - localN.x * sR);
    float2 uv = float2(0.5 + atan2(rXY.x, localN.z) / (2.0 * CS25D_PI),
                       0.5 + asin(clamp(rXY.y, -1.0, 1.0)) / CS25D_PI);
    float moonMip = clamp(log2(max(edgeW * 256.0, 1.0)), 0.0, 6.0);
    float3 albedo = CS25D_SAMPLE_CLAMP(_MoonAlbedoTex, saturate(uv), moonMip).rgb;
    albedo = pow(max(albedo, 1e-4), 1.35);

    float horizonMask = smoothstep(-0.015, 0.015, direction.y);
    return albedo * refl * disk * horizonMask * max(_MoonDiskIntensity, 0.0) * _MoonColor.rgb
         * CS25DSunTransmittance(heightKm, max(direction.y, 0.001));
}

float3 CS25DLunarCorona(float3 direction, float3 moonDir, float3 moonColor, float heightKm, float highTau)
{
    if (_LunarCoronaStrength <= 0.005 || direction.y < -0.01)
        return 0.0;
    float mCos = clamp(dot(direction, moonDir), -1.0, 1.0);
    float mDeg = degrees(acos(mCos));
    if (mDeg > 11.0)
        return 0.0;
    float uCor = mDeg / 1.65;
    float3 aureole = float3(1.00, 0.95, 0.85) * exp(-0.5 * uCor * uCor) * 0.32;
    float rRing = exp(-0.5 * pow((uCor - 1.85) / 0.54, 2.0));
    float gRing = exp(-0.5 * pow((uCor - 1.55) / 0.48, 2.0));
    float bRing = exp(-0.5 * pow((uCor - 1.28) / 0.44, 2.0));
    float3 fringe = float3(rRing * 1.08, gRing * 0.94, bRing * 1.12) * 0.14;
    float veil = (0.30 + 0.72 * smoothstep(0.0, 0.12, highTau)) * exp(-highTau * 0.52);
    return moonColor * 1.8 * (aureole + fringe) * (_LunarCoronaStrength * veil * smoothstep(-0.01, 0.04, direction.y))
         * CS25DSunTransmittance(heightKm, max(moonDir.y, 0.02));
}

// Pure cool silver-blue physical lunar Rayleigh + Mie night sky (avoids sampling solar sunset LUT at low moon elevation!)
float3 CS25DEvaluateLunarNightSky(float3 direction, float3 moonDir, float heightKm)
{
    float moonUp = smoothstep(-0.04, 0.16, moonDir.y);
    if (moonUp <= 0.001)
        return 0.0;

    float viewY = max(direction.y, 0.0);
    float cosTheta = clamp(dot(direction, moonDir), -1.0, 1.0);
    float phaseR = (3.0 / (16.0 * CS25D_PI)) * (0.9721 + 1.0279 * cosTheta * cosTheta);
    float gM = 0.62;
    float phaseM = (1.0 - gM * gM) / (4.0 * CS25D_PI * pow(max(1.0 + gM * gM - 2.0 * gM * cosTheta, 0.02), 1.5));

    float airMass = 1.0 / (viewY + 0.18);
    float scatterPath = 1.0 - exp(-0.14 * airMass);
    float horizAtten = lerp(0.52, 1.0, smoothstep(0.0, 0.18, viewY));

    // Cool mesopic purkinje silver-indigo lunar Rayleigh + subtle neutral Mie aureole
    float3 lunarRayleigh = float3(0.048, 0.088, 0.195) * (phaseR * 4.2);
    float3 lunarMie = float3(0.026, 0.032, 0.044) * min(phaseM * 0.55, 0.45);
    return (lunarRayleigh + lunarMie) * (scatterPath * horizAtten * moonUp);
}

// ----------------------------------------------------------------------------
// Stars & Milky Way (Compiled only when _CLOUDSKY25D_STARS is enabled)
// ----------------------------------------------------------------------------
#if defined(_CLOUDSKY25D_STARS)

uint CS25DStarHash(uint v)
{
    v ^= v >> 16;
    v *= 0x7FEB352Du;
    v ^= v >> 15;
    v *= 0x846CA68Bu;
    v ^= v >> 16;
    return v;
}

float CS25DStarUnit(uint v)
{
    return (v & 0x00FFFFFFu) * (1.0 / 16777216.0);
}

float3 CS25DRotateCelestial(float3 dir)
{
    float3 ang = -_StarRotation.xyz * (CS25D_PI / 180.0);
    float3 s, c;
    sincos(ang, s, c);
    dir.xz = float2(c.y * dir.x + s.y * dir.z, -s.y * dir.x + c.y * dir.z);
    dir.yz = float2(c.x * dir.y - s.x * dir.z,  s.x * dir.y + c.x * dir.z);
    dir.xy = float2(c.z * dir.x - s.z * dir.y,  s.z * dir.x + c.z * dir.y);
    return dir;
}

float4 CS25DReadRealStar(float index)
{
#if defined(SHADER_API_D3D11)
    uint idx = (uint)max((int)index, 0);
    uint w = (uint)max((int)_RealStarData_TexelSize.z, 1);
    return _RealStarData.Load(int3((int)(idx % w), (int)(idx / w), 0));
#else
    float2 cell = float2(fmod(index, _RealStarData_TexelSize.z), floor(index / _RealStarData_TexelSize.z));
    return tex2Dlod(_RealStarData, float4((cell + 0.5) * _RealStarData_TexelSize.xy, 0.0, 0.0));
#endif
}

float CS25DRealStarBucket(float3 dir)
{
    float3 a = abs(dir);
    float face;
    float2 uv;
    if (a.x >= a.y && a.x >= a.z)      { face = dir.x >= 0.0 ? 0.0 : 1.0; uv = dir.zy / a.x; }
    else if (a.y >= a.z)               { face = dir.y >= 0.0 ? 2.0 : 3.0; uv = dir.xz / a.y; }
    else                               { face = dir.z >= 0.0 ? 4.0 : 5.0; uv = dir.xy / a.z; }
    float2 cell = clamp(floor((uv * 0.5 + 0.5) * 32.0), 0.0, 31.0);
    return face * 1024.0 + cell.y * 32.0 + cell.x;
}

// Relative optical air mass X(theta) toward sine elevation y (Kasten & Young 1989).
float CS25DStarAirMass(float y)
{
    float elevDeg = asin(clamp(y, 0.0, 1.0)) * (180.0 / CS25D_PI);
    return rcp(max(y, 0.0) + 0.50572 * pow(elevDeg + 6.07995, -1.6364));
}

float CS25DStarTwinkleHash13(float3 p)
{
    p = frac(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return frac((p.x + p.y) * p.z);
}

// Unit-variance temporal turbulence wave (Godot-RealisticEnvironments, MIT):
// Three harmonic sines in [1.5..7.0] Hz quantized to a 3600 s period so time wraps seamlessly.
float CS25DStarTwinkleWave(float3 seed, float animTime)
{
    float wrappedTime = fmod(max(animTime, 0.0), 3600.0);
    float sum = 0.0;
    [unroll]
    for (int i = 0; i < 3; ++i)
    {
        float3 s = seed + (float)i * 17.31;
        float freq = round(lerp(1.5, 7.0, CS25DStarTwinkleHash13(s)) * 3600.0) / 3600.0;
        sum += sin(6.2831853 * (freq * wrappedTime + CS25DStarTwinkleHash13(s.zxy + 4.7)));
    }
    return sum * 0.8164966;
}

// Energy-conserving log-normal scintillation with low-horizon atmospheric dispersion RGB split (Young 1967):
// Zenith stars twinkle gently in white; near the horizon (airMass > 2) dispersion separates R/G/B light paths.
float3 CS25DStarScintillationMod(float3 starSeed, float worldElevY, float animTime)
{
    float scint = max(_StarScintillation, 0.0);
    if (scint <= 0.001)
        return 1.0;
    float airMass = CS25DStarAirMass(worldElevY);
    float spread = min(scint * pow(airMass, 1.5), 0.78);
    float mono = CS25DStarTwinkleWave(starSeed, animTime);
    float chromaBlend = saturate((airMass - 2.0) / 10.0);
    float3 wave = mono.xxx;
    if (chromaBlend > 0.001)
    {
        float3 rgbWave = float3(
            CS25DStarTwinkleWave(starSeed + 1.1, animTime),
            CS25DStarTwinkleWave(starSeed + 2.3, animTime),
            CS25DStarTwinkleWave(starSeed + 3.7, animTime));
        wave = lerp(mono.xxx, rgbWave, chromaBlend);
    }
    return exp(spread * wave - 0.5 * spread * spread);
}

float3 CS25DStarsRadianceEx(float worldElevY, float3 rotDir, float3 eqDir, float rayFootprint, float animTime, float skyBackground)
{
    if (_StarsEnabled < 0.5 || _StarIntensity <= 0.0)
        return 0.0;

    // Optional real HYG catalog path (compatible with CloudSky's RealSky texture)
    if (_StarSource > 0.5 && _RealStarData_TexelSize.z >= 4.0)
    {
        float4 bucket = CS25DReadRealStar(CS25DRealStarBucket(eqDir));
        float size = clamp(_StarSize, 0.008, 0.08) * (CS25D_PI / 180.0);
        float pixelSig = min(max(rayFootprint, 1e-6) * 0.5, 0.005);
        float var = size * size + pixelSig * pixelSig;
        float3 rad = 0.0;
        int count = min((int)bucket.y, 512);
        [loop]
        for (int idx = 0; idx < 128; ++idx)
        {
            if (idx >= count) break;
            float4 star = CS25DReadRealStar(bucket.x + idx * 2.0);
            if (star.w > _StarLimitMagnitude) break;
            float3 diff = eqDir - star.xyz;
            float d2 = dot(diff, diff);
            if (d2 > 16.0 * var) continue;
            float3 col = CS25DReadRealStar(bucket.x + idx * 2.0 + 1.0).rgb
                       * CS25DStarScintillationMod(star.xyz * 1000.0, worldElevY, animTime);
            float flux = 0.000436332 * 0.000436332 * 24.0 * pow(10.0, -0.4 * star.w);
            // Per-star contrast control preserves bright stars before faint ones on a lit night sky.
            float visibleFlux = flux * max(_StarIntensity, 0.0);
            flux *= visibleFlux / max(visibleFlux + skyBackground * 6e-6, 1e-15);
            rad += col * exp(-0.5 * d2 / var) * flux / var;
        }
        return max(rad * _StarIntensity, 0.0);
    }

    // Fast procedural spherical-grid starfield (3x3x3 neighbor shell, 0 textures!)
    if (_StarDensity <= 0.0)
        return 0.0;
    const float shellR = 46.0;
    int3 center = (int3)floor(rotDir * shellR);
    uint seed = (uint)max(_StarSeed, 0.0);
    float prob = saturate(_StarDensity * 0.32);
    float size = clamp(_StarSize, 0.008, 0.08) * (CS25D_PI / 180.0);
    float pixVar = max(rayFootprint * rayFootprint, 1e-12) * 0.25;
    float maxSig = 0.2 / shellR;
    float maxVar = maxSig * maxSig;
    float3 sum = 0.0;

    [loop] for (int z = -1; z <= 1; ++z)
    [loop] for (int y = -1; y <= 1; ++y)
    [loop] for (int x = -1; x <= 1; ++x)
    {
        int3 cell = center + int3(x, y, z);
        uint3 uk = asuint(cell);
        uint key = CS25DStarHash(uk.x * 0x8DA6B343u ^ uk.y * 0xD8163841u ^ uk.z * 0xCB1AB31Fu ^ seed * 0x9E3779B9u);
        uint keyY = CS25DStarHash(key ^ 0xA341316Cu);
        uint keyZ = CS25DStarHash(key ^ 0xC8013EA4u);
        uint sel = CS25DStarHash(key ^ 0xAD90777Du);
        if (CS25DStarUnit(sel) >= prob)
            continue;
        float3 cand = (float3)cell + float3(
            CS25DStarUnit(key),
            CS25DStarUnit(keyY),
            CS25DStarUnit(keyZ));
        float r = length(cand);
        if (abs(r - shellR) > 0.5)
            continue;
        float3 sDir = cand / r;
        float3 diff = rotDir - sDir;
        float d2 = dot(diff, diff);
        float rank = CS25DStarUnit(CS25DStarHash(key ^ 0x7E95761Eu));
        float bright = (rank > 0.997) ? (0.9 + 5.0 * pow((rank - 0.997) / 0.003, 2.0))
                     : ((rank > 0.94) ? (0.08 + 0.72 * pow((rank - 0.94) / 0.057, 2.0))
                                      : (0.008 + 0.052 * rank * rank));
        // Per-star angular size spread: bright stars read slightly larger, none identical.
        float spread = lerp(0.8, 1.2, CS25DStarUnit(keyZ ^ sel)) * (rank > 0.997 ? 1.2 : 1.0);
        float intrinsicVar = size * size * spread * spread;
        float var = min(intrinsicVar + pixVar, maxVar);
        if (d2 > 16.0 * var)
            continue;
        // Broadening the Gaussian lowers its peak by the same area factor, retaining integrated flux.
        float gaussian = exp(-0.5 * d2 / max(var, 1e-12));
        float flux = 0.000436332 * 0.000436332 * bright;
        // Per-star contrast control preserves bright stars before faint ones on a lit night sky.
        float visibleFlux = flux * max(_StarIntensity, 0.0);
        flux *= visibleFlux / max(visibleFlux + skyBackground * 6e-6, 1e-15);
        float colorIdx = CS25DStarUnit(CS25DStarHash(key ^ 0x6C8E9CF5u));
        float3 tint = (colorIdx < 0.7)
            ? lerp(float3(0.72, 0.83, 1.0), float3(1.0, 0.98, 0.95), colorIdx / 0.7)
            : lerp(float3(1.0, 0.98, 0.95), float3(1.0, 0.81, 0.61), (colorIdx - 0.7) / 0.3);
        tint /= dot(tint, float3(0.2126, 0.7152, 0.0722));
        tint *= CS25DStarScintillationMod(sDir * 1000.0, worldElevY, animTime);
        sum += tint * (gaussian * flux / max(var, 1e-12));
    }

    // At very small output sizes the 27-cell footprint cannot retain isolated stars.
    // Fade to their expected unresolved radiance instead of clipping the neighbourhood
    // or allowing an unbounded sample count (removes VR / low-resolution star popping).
    float rawVar = size * size + pixVar;
    float resolvedWeight = min(1.0, maxVar * maxVar / max(rawVar * rawVar, 1e-12));
    float meanBrightness = 0.047856;
    float meanRadiance = shellR * shellR * prob
        * (2.0 * CS25D_PI) * 0.000436332 * 0.000436332 * meanBrightness;
    sum = lerp(meanRadiance * float3(0.986, 0.994, 1.097), sum, resolvedWeight);
    return max(sum * _StarIntensity, 0.0);
}

float3 CS25DStarsRadiance(float3 direction, float rayFootprint, float animTime, float skyBackground)
{
    float3 worldDir = normalize(direction);
    float3 rotDir = CS25DRotateCelestial(worldDir);
    float3 eqDir = normalize(float3(
        dot(rotDir, _WorldToEquatorial0.xyz),
        dot(rotDir, _WorldToEquatorial1.xyz),
        dot(rotDir, _WorldToEquatorial2.xyz)));
    return CS25DStarsRadianceEx(worldDir.y, rotDir, eqDir, rayFootprint, animTime, skyBackground);
}

// Filtered 3D value noise used for optional observed-panorama fine structure.
float CS25DGalaxyValueNoise(float3 position, uint nseed)
{
    int3 cell = (int3)floor(position);
    float3 weight = frac(position);
    weight = weight * weight * (3.0 - 2.0 * weight);
    uint3 c = asuint(cell);
    uint h000 = CS25DStarHash(c.x * 0x8DA6B343u ^ c.y * 0xD8163841u ^ c.z * 0xCB1AB31Fu ^ nseed);
    uint hx00 = CS25DStarHash((c.x + 1u) * 0x8DA6B343u ^ c.y * 0xD8163841u ^ c.z * 0xCB1AB31Fu ^ nseed);
    uint h0y0 = CS25DStarHash(c.x * 0x8DA6B343u ^ (c.y + 1u) * 0xD8163841u ^ c.z * 0xCB1AB31Fu ^ nseed);
    uint hxy0 = CS25DStarHash((c.x + 1u) * 0x8DA6B343u ^ (c.y + 1u) * 0xD8163841u ^ c.z * 0xCB1AB31Fu ^ nseed);
    uint h00z = CS25DStarHash(c.x * 0x8DA6B343u ^ c.y * 0xD8163841u ^ (c.z + 1u) * 0xCB1AB31Fu ^ nseed);
    uint hx0z = CS25DStarHash((c.x + 1u) * 0x8DA6B343u ^ c.y * 0xD8163841u ^ (c.z + 1u) * 0xCB1AB31Fu ^ nseed);
    uint h0yz = CS25DStarHash(c.x * 0x8DA6B343u ^ (c.y + 1u) * 0xD8163841u ^ (c.z + 1u) * 0xCB1AB31Fu ^ nseed);
    uint hxyz = CS25DStarHash((c.x + 1u) * 0x8DA6B343u ^ (c.y + 1u) * 0xD8163841u ^ (c.z + 1u) * 0xCB1AB31Fu ^ nseed);
    float x00 = lerp(CS25DStarUnit(h000), CS25DStarUnit(hx00), weight.x);
    float x10 = lerp(CS25DStarUnit(h0y0), CS25DStarUnit(hxy0), weight.x);
    float x01 = lerp(CS25DStarUnit(h00z), CS25DStarUnit(hx0z), weight.x);
    float x11 = lerp(CS25DStarUnit(h0yz), CS25DStarUnit(hxyz), weight.x);
    return lerp(lerp(x00, x10, weight.y), lerp(x01, x11, weight.y), weight.z);
}

float CS25DGalaxyFilteredNoise(float3 position, float footprint, uint nseed)
{
    float resolved = 1.0 - smoothstep(0.35, 1.0, footprint);
    return lerp(0.5, CS25DGalaxyValueNoise(position, nseed), resolved);
}

float3 CS25DGalaxyRadianceEx(float3 rotDir, float3 eqDir, float rayFootprint)
{
    if (_GalaxyEnabled < 0.5 || _GalaxyIntensity <= 0.0)
        return 0.0;

    float galMip = clamp(log2(max(rayFootprint * 325.0, 1.0)), 0.0, 8.0);

    if (_ObservedGalaxyTex_TexelSize.z > 4.0)
    {
        // Mode 1 & 2: Observed Milky Way panorama in J2000 Galactic coordinates (l, b).
        // (Both CloudLite_ESO_MilkyWay and CloudLite_NASA_MilkyWay are stored in Galactic
        // plate-carree so the Milky Way band sits on the equator with zero polar pinching.)
        float3 gal;
        gal.x = dot(eqDir, float3(-0.0548755604, -0.8734370902, -0.4838350155));
        gal.y = dot(eqDir, float3( 0.4941094279, -0.4448296300,  0.7469822445));
        gal.z = dot(eqDir, float3(-0.8676661490, -0.1980763734,  0.4559837762));
        float2 uv = float2(frac(0.5 - atan2(gal.y, gal.x) / (2.0 * CS25D_PI)),
                           0.5 + asin(clamp(gal.z, -1.0, 1.0)) / CS25D_PI);
        float3 observed = max(CS25D_SAMPLE_REPEAT(_ObservedGalaxyTex, uv, galMip).rgb, 0.0);
        float luma = dot(observed, float3(0.2126, 0.7152, 0.0722));
        observed = max(lerp(luma.xxx, observed, _GalaxySaturation), 0.0);
        [branch] if (_GalaxyFineDetail > 0.0)
        {
            float fine = CS25DGalaxyFilteredNoise(gal * 360.0, rayFootprint * 360.0, 821u)
                + 0.5 * CS25DGalaxyFilteredNoise(gal.yzx * 1100.0, rayFootprint * 1100.0, 907u)
                + 0.25 * CS25DGalaxyFilteredNoise(gal.zxy * 2700.0, rayFootprint * 2700.0, 523u);
            observed *= max(0.0, 1.0 + (fine - 0.875) * _GalaxyFineDetail * 0.35);
        }
        return pow(max(observed, 1e-6), max(_GalaxyContrast, 0.01)) * (0.40 * _GalaxyIntensity);
    }

    // Procedural fallback Milky Way band if no panorama texture is assigned
    float3 d = rotDir;
    float3 galAxis = normalize(float3(-0.55, 0.62, 0.56));
    float3 galRight = normalize(cross(float3(0.0, 1.0, 0.0), galAxis));
    float3 galUp = normalize(cross(galAxis, galRight));
    float lat = dot(d, galAxis);
    float lon = atan2(dot(d, galUp), dot(d, galRight));

    // Fast 3D trig-hash FBM for fine star-cloud wisps and dark dust rifts (0 texture taps)
    float3 p1 = d * 9.0;
    float n1 = sin(p1.x + cos(p1.y * 1.3 + p1.z)) * cos(p1.z * 1.1 - sin(p1.x * 1.7));
    float3 p2 = d * 21.0 + float3(1.7, 3.1, 2.3);
    float n2 = sin(p2.x * 1.2 + sin(p2.z * 1.4)) * cos(p2.y * 1.3 + cos(p2.x * 1.1));
    float3 p3 = d * 46.0 + float3(4.2, 1.9, 5.7);
    float n3 = sin(p3.y + cos(p3.x * 1.5)) * sin(p3.z - cos(p3.y * 1.3));
    float fbm = saturate(0.5 + 0.25 * n1 + 0.15 * n2 + 0.10 * n3);

    float band = exp(-lat * lat * (32.0 - 10.0 * fbm));
    float3 coreDir = normalize(galRight * 0.52 + galUp * 0.85);
    float coreDistSq = dot(d - coreDir, d - coreDir);
    float core = exp(-coreDistSq * 4.5);

    // Great Rift dark dust lane along the galactic equator
    float riftWave = 0.028 * sin(lon * 3.0 + n1 * 1.4);
    float riftLat = lat - riftWave;
    float dustRift = 1.0 - 0.82 * exp(-riftLat * riftLat * 180.0) * smoothstep(0.25, 0.78, fbm);

    float3 armCol = lerp(float3(0.20, 0.40, 0.95), float3(0.45, 0.68, 1.00), fbm);
    float3 coreCol = float3(1.00, 0.76, 0.48);
    float3 col = lerp(armCol, coreCol, saturate(core * 0.68));

    float galLuma = dot(col, float3(0.2126, 0.7152, 0.0722));
    col = max(lerp(galLuma.xxx, col, _GalaxySaturation), 0.0);
    col = pow(max(col, 1e-6), _GalaxyContrast);

    float density = band * (0.35 + 0.95 * fbm * fbm) * dustRift;
    return col * (density * (0.030 + 0.055 * core) * _GalaxyIntensity);
}

float3 CS25DGalaxyRadiance(float3 direction, float rayFootprint)
{
    float3 worldDir = normalize(direction);
    float3 rotDir = CS25DRotateCelestial(worldDir);
    float3 eqDir = normalize(float3(
        dot(rotDir, _WorldToEquatorial0.xyz),
        dot(rotDir, _WorldToEquatorial1.xyz),
        dot(rotDir, _WorldToEquatorial2.xyz)));
    return CS25DGalaxyRadianceEx(rotDir, eqDir, rayFootprint);
}
#endif

// ----------------------------------------------------------------------------
// Analytic Meteor Shower (0 textures, 0 loops on the sky: 22+3 bounded spheres)
//   Radiant-perspective hairlines matched to the star PSF so streaks stay a
//   uniform ~1 px needle at any FOV/resolution, plus a whisper-faint
//   post-burn ionization train on bright fireballs.
// ----------------------------------------------------------------------------
float CS25DMeteorRandom(float index, float mseed)
{
    return frac(sin(fmod(abs(index), 16381.0) * 31.416 + mseed * 12.9898) * 43758.5453);
}

float3 CS25DMeteorShowerOptics(float3 view, float3 sunDir, float heightKm, float rayFootprint, float time)
{
    if (_MeteorEnabled < 0.5 || _MeteorRate <= 0.0 || _MeteorBrightness <= 0.0 || sunDir.y >= -0.055 || view.y <= -0.01)
        return 0.0;

    float3 V = normalize(view);
    float2 address = radians(_MeteorRadiant.xy);
    float3 radiant = normalize(float3(cos(address.x) * sin(address.y), sin(address.x), cos(address.x) * cos(address.y)));
    float3 right = normalize(cross(abs(radiant.y) > 0.99 ? float3(1.0, 0.0, 0.0) : float3(0.0, 1.0, 0.0), radiant));
    float3 up = cross(radiant, right);

    float rate = max(_MeteorRate, 0.05);
    float fireballRatio = saturate(_MeteorFireballRatio);
    // Offset the clock so a static frame at t=0 already shows mid-flight meteors.
    float clock = max(time, 0.0) * rate + 19.35;

    const float starSigma = 0.00038;
    float pixelSigma = min(max(rayFootprint, 1e-5) * 0.52, 0.004);
    float variance = starSigma * starSigma + pixelSigma * pixelSigma;
    float psfNorm = (starSigma * starSigma) / variance;

    float3 total = 0.0;

    // Tier 1: 22 concurrent radiant-perspective hairline shower meteors (+3.0 .. -0.5 mag)
    [loop] for (int k = 0; k < 22; k++)
    {
        float id = floor(clock) - (float)k;
        float stagger = CS25DMeteorRandom(id, 1.0) * 0.92;
        float age = (clock - id - stagger) / rate;
        float life = lerp(0.48, 1.25, CS25DMeteorRandom(id, 2.0));
        if (age <= 0.0 || age >= life) continue;

        float ageNorm = saturate(age / life);
        float azimuth = CS25DMeteorRandom(id, 3.0) * 2.0 * UNITY_PI;
        float3 tangent = cos(azimuth) * right + sin(azimuth) * up;

        float thetaStart = lerp(0.15, 1.14, CS25DMeteorRandom(id, 4.0));
        float fore = clamp(sin(thetaStart), 0.26, 1.0);
        float omega = lerp(0.32, 0.64, CS25DMeteorRandom(id, 7.0)) * fore;
        float thetaHead = thetaStart + age * omega;
        if (thetaHead > 1.60) continue;

        float segLen = lerp(0.055, 0.19, CS25DMeteorRandom(id, 5.0)) * fore
            * smoothstep(0.0, 0.22, ageNorm) * (1.0 - 0.25 * smoothstep(0.76, 1.0, ageNorm));
        float thetaTail = max(thetaHead - max(segLen, 0.008), 0.02);

        float3 P0 = cos(thetaTail) * radiant + sin(thetaTail) * tangent;
        float3 P1 = cos(thetaHead) * radiant + sin(thetaHead) * tangent;
        float3 mid = normalize(P0 + P1);
        if (dot(V, mid) < cos(segLen * 0.60 + 0.025)) continue;

        float3 seg = P1 - P0;
        float uRaw = dot(V - P0, seg) / max(dot(seg, seg), 1e-8);
        if (uRaw < -0.02 || uRaw > 1.02) continue;
        float h = saturate(uRaw);
        float3 closest = normalize(P0 + seg * h);
        float3 diff = V - closest;
        float d2 = dot(diff, diff);
        if (d2 > 14.0 * variance) continue;

        // C1 needle-tapered spindle at both ends: zero blunt nose, zero cone.
        float spindle = pow(h, 2.1) * pow(1.0 - h, 1.35) * 4.85;
        float timeEnv = smoothstep(0.0, 0.15, ageNorm) * (1.0 - smoothstep(0.68, 1.0, ageNorm));
        float needle = exp(-0.5 * d2 / variance) * psfNorm;

        float rMag = CS25DMeteorRandom(id, 6.0);
        float peakFlux = lerp(0.28, 1.45, rMag * rMag);
        float3 col = lerp(float3(0.80, 0.88, 1.00), float3(1.00, 0.97, 0.92), smoothstep(0.30, 0.82, h));
        total += col * (needle * spindle * timeEnv * peakFlux);
    }

    // Tier 2: 3 bright Perseid / Geminid fireballs (-1.5 .. -3.0 mag)
    if (fireballRatio > 0.01)
    {
        float fRate = max(rate * 0.36, 0.05);
        float fClock = max(time, 0.0) * fRate + 11.58;
        float haloVar = variance * 9.0;
        [loop] for (int b = 0; b < 3; b++)
        {
            float bid = floor(fClock) - (float)b;
            if (CS25DMeteorRandom(bid + 503.0, 11.0) > saturate(fireballRatio * 1.45)) continue;

            float staggerB = CS25DMeteorRandom(bid + 503.0, 12.0) * 0.42;
            float ageB = (fClock - bid - staggerB) / fRate;
            float lifeB = lerp(0.62, 1.28, CS25DMeteorRandom(bid + 503.0, 13.0));
            if (ageB <= 0.0 || ageB >= lifeB * 1.60) continue;

            float azB = CS25DMeteorRandom(bid + 503.0, 14.0) * 2.0 * UNITY_PI;
            float3 tangB = cos(azB) * right + sin(azB) * up;
            float3 binormB = cross(radiant, tangB);

            float thetaStartB = lerp(0.24, 1.04, CS25DMeteorRandom(bid + 503.0, 15.0));
            float foreB = clamp(sin(thetaStartB), 0.28, 1.0);
            float activeAge = min(ageB, lifeB);
            float normB = saturate(ageB / lifeB);
            float thetaHeadB = thetaStartB + activeAge * 0.44 * foreB;
            if (thetaHeadB > 1.58) continue;

            float segLenB = lerp(0.12, 0.26, CS25DMeteorRandom(bid + 503.0, 16.0)) * foreB * smoothstep(0.0, 0.18, normB);
            float thetaTailB = max(thetaHeadB - max(segLenB, 0.012), 0.02);

            float3 Q0 = cos(thetaTailB) * radiant + sin(thetaTailB) * tangB;
            float3 Q1 = cos(thetaHeadB) * radiant + sin(thetaHeadB) * tangB;
            float3 midB = normalize(Q0 + Q1);
            if (dot(V, midB) < cos(segLenB * 0.60 + 0.035)) continue;

            float3 segB = Q1 - Q0;
            float uRawB = dot(V - Q0, segB) / max(dot(segB, segB), 1e-8);
            if (uRawB < -0.03 || uRawB > 1.03) continue;
            float hB = saturate(uRawB);
            float3 closestB = normalize(Q0 + segB * hB);
            float3 diffB = V - closestB;
            float d2B = dot(diffB, diffB);

            if (ageB < lifeB && d2B < 16.0 * haloVar)
            {
                float spindleCore = pow(hB, 1.95) * pow(1.0 - hB, 1.45) * 4.95;
                float interiorBell = pow(sin(UNITY_PI * hB), 3.2);
                float actEnv = smoothstep(0.0, 0.12, normB) * (1.0 - smoothstep(0.74, 1.0, normB));

                float coreNeedle = exp(-0.5 * d2B / variance) * psfNorm * spindleCore * 2.15;
                float airyGlow = exp(-0.5 * d2B / haloVar) * psfNorm * interiorBell * 0.014;

                float3 wakeTint = float3(0.68, 0.90, 0.86);
                float3 peakTint = float3(1.00, 0.96, 0.89);
                float3 colCore = lerp(float3(0.86, 0.94, 0.96), float3(1.00, 0.98, 0.93), smoothstep(0.25, 0.72, hB));
                float3 colGlow = lerp(wakeTint, peakTint, smoothstep(0.35, 0.78, hB));

                total += (colCore * coreNeedle + colGlow * airyGlow) * actEnv;
            }

            // Whisper-faint post-burn ionization train after the fireball extinguishes.
            float afterFade = smoothstep(lifeB * 0.78, lifeB * 1.04, ageB) * (1.0 - smoothstep(lifeB * 1.12, lifeB * 1.60, ageB));
            if (afterFade > 0.001)
            {
                float postTime = max(ageB - lifeB * 0.78, 0.0);
                float drift = sin(hB * 8.0 + bid * 2.7) * 0.0005 * postTime;
                float3 drifted = normalize(closestB + binormB * drift);
                float3 wDiff = V - drifted;
                float wd2 = dot(wDiff, wDiff);
                float trainVar = variance * lerp(2.5, 6.5, saturate(postTime));
                if (wd2 < 12.0 * trainVar)
                {
                    float trainShape = pow(sin(UNITY_PI * hB), 2.4);
                    float trainGlow = exp(-0.5 * wd2 / trainVar) * psfNorm * 0.045;
                    total += float3(0.68, 0.86, 0.84) * (trainGlow * trainShape * afterFade);
                }
            }
        }
    }

    return total * _MeteorBrightness
        * smoothstep(0.055, 0.145, -sunDir.y)
        * smoothstep(-0.01, 0.09, V.y)
        * CS25DSunTransmittance(heightKm, max(V.y, 0.001));
}


// ----------------------------------------------------------------------------
// Physical Double Rainbow (Primary 41.1 deg + Secondary 52.2 deg, 0 texture taps)
// ----------------------------------------------------------------------------
float3 CS25DBowSpectrum(float t)
{
    return lerp(float3(0.15, 0.02, 0.55), float3(0.02, 0.32, 1.0), smoothstep(0.0, 0.20, t))
           * (1.0 - smoothstep(0.22, 0.44, t))
         + lerp(float3(0.02, 0.80, 0.09), float3(1.0, 0.60, 0.025), smoothstep(0.47, 0.78, t))
           * smoothstep(0.20, 0.45, t) * (1.0 - smoothstep(0.78, 1.0, t))
         + float3(1.0, 0.10, 0.025) * smoothstep(0.65, 0.98, t);
}

float3 CS25DBowBand(float angle, float center, float span, float signDir, float footprint)
{
    span = max(span, 1e-4);
    float band = (angle - center) / span * signDir + 0.5;
    float aa = clamp(footprint / span, 0.03, 0.48);
    float edge = smoothstep(-aa, 0.17 + aa, band) * (1.0 - smoothstep(0.83 - aa, 1.0 + aa, band));
    return CS25DBowSpectrum(saturate(band)) * (edge * min(1.0, span / max(footprint, 1e-5)));
}

float3 CS25DRainbowOptics(float3 viewDir, float3 sunDir, float3 sunColor, float heightKm, float rayFootprint)
{
    if (_RainbowEnabled < 0.5 || sunDir.y <= 0.002 || viewDir.y <= -0.005)
        return 0.0;
    if (_RainbowIntensity <= 0.001 && _SecondaryRainbowIntensity <= 0.001)
        return 0.0;

    float3 axis = -sunDir;
    float4 pose = _RainbowPose;
    float arcMask = 1.0;

    if (abs(pose.x) > 0.001 || abs(pose.y) > 0.001 || pose.w < 359.5)
    {
        float az = atan2(axis.x, axis.z) + radians(pose.x);
        float el = clamp(asin(clamp(axis.y, -1.0, 1.0)) + radians(pose.y), radians(-89.5), radians(89.5));
        float sAz, cAz, sEl, cEl;
        sincos(az, sAz, cAz);
        sincos(el, sEl, cEl);
        axis = float3(sAz * cEl, sEl, cAz * cEl);
        if (pose.w < 359.5)
        {
            float3 r = float3(cAz, 0.0, -sAz);
            float3 u = cross(axis, r);
            float sRot, cRot;
            sincos(radians(pose.z), sRot, cRot);
            float2 rad = float2(dot(viewDir, r), dot(viewDir, u));
            float facing = dot(rad, float2(sRot, cRot)) / max(length(rad), 1e-4);
            float halfArc = radians(0.5 * clamp(pose.w, 10.0, 360.0));
            arcMask = smoothstep(cos(halfArc), cos(max(0.0, halfArc - radians(6.0))), facing);
        }
    }

    float angle = acos(clamp(dot(viewDir, axis), -1.0, 1.0));
    float wScale = clamp(_RainbowWidth, 0.35, 2.5);
    float3 bows = 0.0;
    if (_RainbowIntensity > 0.001)
        bows += _RainbowIntensity * CS25DBowBand(angle, radians(41.1), radians(2.2) * wScale, 1.0, rayFootprint);
    if (_SecondaryRainbowIntensity > 0.001)
        bows += _SecondaryRainbowIntensity * CS25DBowBand(angle, radians(52.2), radians(3.5) * wScale, -1.0, rayFootprint);

    float sunWindow = smoothstep(0.002, 0.045, sunDir.y);
    float horizFade = smoothstep(-0.005, 0.040, viewDir.y);
    return bows * sunColor * CS25DSunTransmittance(heightKm, sunDir.y) * (arcMask * sunWindow * horizFade * 0.11);
}

#endif
