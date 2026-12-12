using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;
using Object = UnityEngine.Object;

namespace CloudSkyLite.Editor
{
    /// <summary>
    /// CloudSkyLite Real Sky asset pipeline.
    /// Builds the two optional night-sky data assets ported from chris0214/CloudSky:
    ///   * HYG v4.4 star catalog encoded into an RGBAFloat bucketed lookup texture
    ///     (6 cube faces x 32x32 cells, index + count header, direction/magnitude +
    ///     unit-luminance colour pairs), consumed by CS25DStarsRadiance real-star path.
    ///   * ESO/S. Brunier Milky Way panorama preprocessed through a local 5x5 median
    ///     luminance clip so compact photographed stars are suppressed, then imported
    ///     as an equirectangular galactic-coordinate diffuse panorama.
    /// Both assets are optional: without them the shader falls back to the procedural
    /// starfield and the procedural Milky Way band.
    /// </summary>
    [InitializeOnLoad]
    public static class CloudSkyLiteRealSky
    {
        public static readonly DateTime RefNewMoonUtc = new DateTime(2000, 1, 6, 18, 14, 0, DateTimeKind.Utc);
        public const double SynodicMonthDays = 29.530588853;

        static CloudSkyLiteRealSky()
        {
            SyncEditorUtcDays();
        }

        public static float SyncEditorUtcDays()
        {
            float days = (float)(DateTime.UtcNow - RefNewMoonUtc).TotalDays;
            Shader.SetGlobalFloat("_CloudSkyLiteEditorUtcDays", days);
            return days;
        }

        public static float ComputeOverrideDays(Vector4 dateVec)
        {
            int year = Mathf.Clamp(Mathf.RoundToInt(dateVec.x), 1900, 2100);
            int month = Mathf.Clamp(Mathf.RoundToInt(dateVec.y), 1, 12);
            int maxDay = DateTime.DaysInMonth(year, month);
            int day = Mathf.Clamp(Mathf.RoundToInt(dateVec.z), 1, maxDay);
            float hourF = Mathf.Repeat(dateVec.w, 24f);
            int hour = Mathf.Clamp(Mathf.FloorToInt(hourF), 0, 23);
            int minute = Mathf.Clamp(Mathf.RoundToInt((hourF - hour) * 60f), 0, 59);
            DateTime local = new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Local);
            return (float)(local.ToUniversalTime() - RefNewMoonUtc).TotalDays;
        }

        public static float ResolveMaterialLunarDays(Material mat)
        {
            if (mat != null && mat.HasProperty("_MoonUseOverrideDate") && mat.GetFloat("_MoonUseOverrideDate") > 0.5f)
            {
                if (mat.HasProperty("_MoonOverrideDays"))
                    return mat.GetFloat("_MoonOverrideDays");
            }
            return SyncEditorUtcDays();
        }

        public static string FormatLunarPhaseSummary(float daysSinceRef)
        {
            double cycle = (daysSinceRef / SynodicMonthDays) % 1.0;
            if (cycle < 0.0) cycle += 1.0;
            double age = cycle * SynodicMonthDays;
            double illum = 0.5 * (1.0 - Math.Cos(cycle * Math.PI * 2.0)) * 100.0;
            string name;
            if (cycle < 0.03 || cycle >= 0.97)      name = CloudSkyLiteLoc.Tr("新月", "新月", "New Moon");
            else if (cycle < 0.22)                 name = CloudSkyLiteLoc.Tr("蛾眉月", "三日月", "Waxing Crescent");
            else if (cycle < 0.28)                 name = CloudSkyLiteLoc.Tr("上弦月", "上弦の月", "First Quarter");
            else if (cycle < 0.47)                 name = CloudSkyLiteLoc.Tr("盈凸月", "十三夜月", "Waxing Gibbous");
            else if (cycle < 0.53)                 name = CloudSkyLiteLoc.Tr("满月", "満月", "Full Moon");
            else if (cycle < 0.72)                 name = CloudSkyLiteLoc.Tr("亏凸月", "更待月", "Waning Gibbous");
            else if (cycle < 0.78)                 name = CloudSkyLiteLoc.Tr("下弦月", "下弦の月", "Last Quarter");
            else                                   name = CloudSkyLiteLoc.Tr("残月", "有明月", "Waning Crescent");
            return $"{name} · {age:F1} / {SynodicMonthDays:F1} d · {illum:F0}%";
        }

        // "Sources~" is ignored by Unity's asset pipeline, so the raw 10 MB of
        // catalogue + JPEG sources never enter the editor database or the build.
        public const string CelestialFolder = "Assets/CloudSkyLite/Sources~/Celestial";
        public const string GeneratedFolder = "Assets/CloudSkyLite/Generated/RealSky";
        public const string CatalogPath = CelestialFolder + "/hyg_v44_mag75.json";
        public const string DataPath = GeneratedFolder + "/CloudLite_HygStarData.asset";
        public const string GalaxySourcePath = CelestialFolder + "/eso0932a.jpg";
        public const string GalaxyPath = GeneratedFolder + "/CloudLite_ESO_MilkyWay.png";
        public const string NasaGalaxyPath = CelestialFolder + "/NASA-SVS2020-MilkyWay.exr";
        public const string NasaOutputPath = GeneratedFolder + "/CloudLite_NASA_MilkyWay.png";
        public const string NasaHdrOutputPath = GeneratedFolder + "/CloudLite_NASA_MilkyWay.exr";
        private const string NasaOutputHdrPrefKey = "CloudSkyLite.RealSky.NasaOutputHdr";
        private const string NasaOutputWidthPrefKey = "CloudSkyLite.RealSky.NasaOutputWidth";
        public const string MoonAlbedoPath = GeneratedFolder + "/CloudLite_MoonAlbedo.jpg";

        public static bool NasaOutputHdr
        {
            get => EditorPrefs.GetBool(NasaOutputHdrPrefKey, false);
            set => EditorPrefs.SetBool(NasaOutputHdrPrefKey, value);
        }

        public static int NasaOutputWidth
        {
            get
            {
                int w = EditorPrefs.GetInt(NasaOutputWidthPrefKey, GalaxyDefaultWidth);
                if (w != 1024 && w != 2048 && w != 4096)
                    return GalaxyDefaultWidth;
                return w;
            }
            set
            {
                int clamped = value <= 1024 ? 1024 : (value >= 4096 ? 4096 : 2048);
                EditorPrefs.SetInt(NasaOutputWidthPrefKey, clamped);
            }
        }

        public static string ActiveNasaOutputPath => NasaOutputHdr ? NasaHdrOutputPath : NasaOutputPath;
        public const int Cells = 32;
        public const int DataWidth = 1024;
        public const float SearchMargin = 0.025f;

        [Serializable] public sealed class Star
        {
            public int id, hip;
            public string name;
            public float ra, dec, mag, bv;
            public Vector3 Direction { get { return EquatorialDirection(ra, dec); } }
        }

        [Serializable] public sealed class Catalog
        {
            public string version, epoch, license, source, sourceSha256;
            public float limitingMagnitude;
            public Star[] stars;
        }

        // J2000 RA (hours) / Dec (degrees) to a unit vector in equatorial space.
        public static Vector3 EquatorialDirection(double raHours, double declinationDegrees)
        {
            double alpha = raHours * Math.PI / 12.0;
            double delta = declinationDegrees * Math.PI / 180.0;
            return new Vector3((float)(Math.Cos(delta) * Math.Cos(alpha)),
                (float)(Math.Cos(delta) * Math.Sin(alpha)), (float)Math.Sin(delta));
        }

        public static Catalog ReadCatalog()
        {
            if (!File.Exists(CatalogPath))
                throw new FileNotFoundException("HYG v4.4 catalog JSON is missing.", CatalogPath);
            Catalog catalog = JsonUtility.FromJson<Catalog>(File.ReadAllText(CatalogPath));
            if (catalog == null || catalog.stars == null || catalog.stars.Length < 5000)
                throw new InvalidDataException("The HYG catalog is missing or incomplete.");
            return catalog;
        }

        public static Vector3 CellDirection(int face, float u, float v)
        {
            switch (face)
            {
                case 0: return new Vector3(1, v, u).normalized;
                case 1: return new Vector3(-1, v, u).normalized;
                case 2: return new Vector3(u, 1, v).normalized;
                case 3: return new Vector3(u, -1, v).normalized;
                case 4: return new Vector3(u, v, 1).normalized;
                default: return new Vector3(u, v, -1).normalized;
            }
        }

        private static Color StarColor(float bv)
        {
            // Restrained B-V colour approximation with unit photopic luminance.
            Color color = bv < 0.35f
                ? Color.Lerp(new Color(0.68f, 0.80f, 1f), new Color(1f, 0.97f, 0.9f),
                    Mathf.InverseLerp(-0.3f, 0.35f, bv))
                : Color.Lerp(new Color(1f, 0.97f, 0.9f), new Color(1f, 0.60f, 0.35f),
                    Mathf.InverseLerp(0.35f, 1.8f, bv));
            float luminance = color.r * 0.2126f + color.g * 0.7152f + color.b * 0.0722f;
            return color / luminance;
        }

        [MenuItem("Tools/CloudSkyLite/Build Real Sky Assets (HYG Stars + Milky Way)", priority = -12)]
        public static void BuildAll()
        {
            try
            {
                EditorUtility.DisplayProgressBar("CloudSkyLite Real Sky", "Encoding HYG v4.4 star buckets...", 0.35f);
                Texture2D stars = BuildCatalogData(true);
                EditorUtility.DisplayProgressBar("CloudSkyLite Real Sky", "Preprocessing ESO Milky Way panorama...", 0.70f);
                Texture2D galaxy = BuildGalaxy(true, GalaxyDefaultWidth);
                Debug.Log("[CloudSkyLite] Real sky assets ready. HYG: "
                    + (stars != null ? stars.width + "x" + stars.height : "unavailable")
                    + ", galaxy: " + (galaxy != null ? galaxy.width + "x" + galaxy.height : "unavailable"));
            }
            finally
            {
                EditorUtility.ClearProgressBar();
                AssetDatabase.SaveAssets();
                AssetDatabase.Refresh();
            }
        }

        public static Texture2D BuildCatalogData(bool rebuild = false)
        {
            Texture2D existing = AssetDatabase.LoadAssetAtPath<Texture2D>(DataPath);
            if (existing != null && !rebuild)
                return existing;

            Catalog catalog = ReadCatalog();
            int headers = 6 * Cells * Cells;
            var pixels = new List<Color>(new Color[headers]);
            var directions = new Vector3[catalog.stars.Length];
            for (int i = 0; i < directions.Length; ++i)
                directions[i] = catalog.stars[i].Direction;

            int maxCount = 0;
            for (int face = 0; face < 6; ++face)
                for (int y = 0; y < Cells; ++y)
                    for (int x = 0; x < Cells; ++x)
                    {
                        float u = (x + 0.5f) * 2f / Cells - 1f;
                        float v = (y + 0.5f) * 2f / Cells - 1f;
                        Vector3 center = CellDirection(face, u, v);
                        float minDot = 1f;
                        for (int dy = -1; dy <= 1; dy += 2)
                            for (int dx = -1; dx <= 1; dx += 2)
                                minDot = Mathf.Min(minDot, Vector3.Dot(center,
                                    CellDirection(face, u + dx / (float)Cells, v + dy / (float)Cells)));
                        float threshold = Mathf.Cos(Mathf.Acos(minDot) + SearchMargin);
                        int offset = pixels.Count;
                        int count = 0;
                        for (int index = 0; index < directions.Length; ++index)
                        {
                            if (Vector3.Dot(center, directions[index]) < threshold)
                                continue;
                            Star star = catalog.stars[index];
                            Vector3 direction = directions[index];
                            pixels.Add(new Color(direction.x, direction.y, direction.z, star.mag));
                            Color color = StarColor(star.bv);
                            pixels.Add(new Color(color.r, color.g, color.b, star.id));
                            count++;
                        }
                        if (count > 512)
                            throw new InvalidDataException("A HYG search bucket exceeded the shader bound.");
                        pixels[face * Cells * Cells + y * Cells + x] = new Color(offset, count, 0f, 0f);
                        maxCount = Mathf.Max(maxCount, count);
                    }

            int height = Mathf.NextPowerOfTwo((pixels.Count + DataWidth - 1) / DataWidth);
            pixels.AddRange(new Color[DataWidth * height - pixels.Count]);
            var texture = new Texture2D(DataWidth, height, TextureFormat.RGBAFloat, false, true)
            {
                name = "CloudSkyLite HYG v4.4 Star Buckets",
                filterMode = FilterMode.Point,
                wrapMode = TextureWrapMode.Clamp
            };
            texture.SetPixels(pixels.ToArray());
            texture.Apply(false, false);

            CloudSkyLiteBaker.EnsureFolder(GeneratedFolder);
            if (AssetDatabase.LoadAssetAtPath<Texture2D>(DataPath) != null)
                AssetDatabase.DeleteAsset(DataPath);
            AssetDatabase.CreateAsset(texture, DataPath);
            Debug.Log("[CloudSkyLite] HYG: " + catalog.stars.Length + " stars, max bucket " + maxCount
                + ", data " + DataWidth + "x" + height);
            return texture;
        }

        // VRChat-friendly output sizes; the shader samples mips so a small panorama still reads well.
        public const int GalaxyDefaultWidth = 2048;
        public const int GalaxyHighWidth = 4096;

        public static Texture2D BuildGalaxy(bool rebuild = false, int targetWidth = GalaxyDefaultWidth)
        {
            var existing = AssetDatabase.LoadAssetAtPath<Texture2D>(GalaxyPath);
            if (existing != null && !rebuild)
                return existing;
            if (!File.Exists(GalaxySourcePath))
            {
                Debug.LogWarning("[CloudSkyLite] ESO galaxy source missing at " + GalaxySourcePath
                    + "; catalogue: https://www.eso.org/public/images/eso0932a/ (ESO/S. Brunier, CC BY 4.0)");
                return null;
            }

            Texture2D source = null, saved = null;
            RenderTexture first = null, second = null;
            Material processor = null;
            RenderTexture previous = RenderTexture.active;
            bool previousSrgb = GL.sRGBWrite;
            try
            {
                source = new Texture2D(2, 2, TextureFormat.RGBA32, false, false);
                if (!ImageConversion.LoadImage(source, File.ReadAllBytes(GalaxySourcePath)))
                    throw new InvalidDataException("ESO panorama decoding failed.");
                source.wrapModeU = TextureWrapMode.Repeat;
                source.wrapModeV = TextureWrapMode.Clamp;
                source.filterMode = FilterMode.Bilinear;

                int width = Mathf.Clamp(targetWidth, 1024, 4096);
                int height = width / 2;
                if (source.width < width)
                {
                    width = Mathf.ClosestPowerOfTwo(source.width);
                    height = width / 2;
                }

                Shader processorShader = Shader.Find("Hidden/CloudSkyLite/PrepareGalaxy");
                if (processorShader == null)
                    throw new InvalidOperationException("Hidden/CloudSkyLite/PrepareGalaxy shader not found.");
                processor = new Material(processorShader);
                ShaderUtil.CompilePass(processor, 0, true);
                if (ShaderUtil.ShaderHasError(processor.shader))
                    throw new InvalidOperationException("Galaxy preprocessing shader failed to compile.");

                first = RenderTexture.GetTemporary(width, height, 0, RenderTextureFormat.ARGB32,
                    RenderTextureReadWrite.sRGB);
                second = RenderTexture.GetTemporary(width, height, 0, RenderTextureFormat.ARGB32,
                    RenderTextureReadWrite.sRGB);
                GL.sRGBWrite = true;
                Graphics.Blit(source, first);

                // One median pass strips compact photographed stars, then one separable
                // Gaussian pass (H + V) reconstructs a clean diffuse star-cloud field
                // matching upstream CloudSkyRealSkyAssets.
                int[] blurPasses = { 0, 1, 1 };
                for (int pass = 0; pass < blurPasses.Length; ++pass)
                {
                    bool horizontal = (pass % 2) == 1;
                    processor.SetFloat("_Blur", blurPasses[pass]);
                    processor.SetVector("_Axis", horizontal
                        ? new Vector4(1f / width, 0f, 0f, 0f)
                        : new Vector4(0f, 1f / height, 0f, 0f));
                    Graphics.Blit(first, second, processor);
                    RenderTexture swap = first; first = second; second = swap;
                }

                RenderTexture.active = first;
                saved = new Texture2D(width, height, TextureFormat.RGB24, false, false);
                saved.ReadPixels(new Rect(0, 0, width, height), 0, 0);
                saved.Apply(false, false);

                Color32[] check = saved.GetPixels32();
                byte minimum = 255, maximum = 0;
                foreach (Color32 pixel in check)
                {
                    minimum = Math.Min(minimum, pixel.r);
                    maximum = Math.Max(maximum, pixel.r);
                }
                if (maximum - minimum < 30)
                    throw new InvalidDataException("Galaxy preprocessing lost the image content.");

                CloudSkyLiteBaker.EnsureFolder(GeneratedFolder);
                File.WriteAllBytes(GalaxyPath, saved.EncodeToPNG());
                AssetDatabase.ImportAsset(GalaxyPath, ImportAssetOptions.ForceSynchronousImport);
                var importer = (TextureImporter)AssetImporter.GetAtPath(GalaxyPath);
                importer.sRGBTexture = true;
                importer.mipmapEnabled = true;
                importer.maxTextureSize = width;
                importer.npotScale = TextureImporterNPOTScale.None;
                // BC7 keeps the diffuse star-cloud gradient clean at a VRChat-friendly size.
                importer.textureCompression = TextureImporterCompression.CompressedHQ;
                importer.wrapModeU = TextureWrapMode.Repeat;
                importer.wrapModeV = TextureWrapMode.Clamp;
                importer.SaveAndReimport();
                return AssetDatabase.LoadAssetAtPath<Texture2D>(GalaxyPath);
            }
            finally
            {
                GL.sRGBWrite = previousSrgb;
                RenderTexture.active = previous;
                if (first != null) RenderTexture.ReleaseTemporary(first);
                if (second != null) RenderTexture.ReleaseTemporary(second);
                if (source != null) Object.DestroyImmediate(source);
                if (saved != null) Object.DestroyImmediate(saved);
                if (processor != null) Object.DestroyImmediate(processor);
            }
        }

        /// <summary>
        /// NASA SVS "Deep Star Maps 2020" Milky-Way-only layer (public domain, NASA/Goddard
        /// SVS; Gaia DR2 ESA/Gaia/DPAC) reprojected into J2000 Galactic plate-carree
        /// coordinates matching the ESO panorama.
        /// Can emit either a normalized 8-bit sRGB PNG (BC7) or a linear 16-bit half-float
        /// HDR EXR (BC6H) preserving >1.0 galactic-core highlights.
        /// </summary>
        public static Texture2D BuildNasaGalaxy(bool rebuild = false, int targetWidth = -1, bool? outputHdr = null)
        {
            int resolvedWidth = Mathf.Clamp(Mathf.ClosestPowerOfTwo(targetWidth > 0 ? targetWidth : NasaOutputWidth), 1024, 4096);
            bool useHdr = outputHdr ?? NasaOutputHdr;
            string outPath = useHdr ? NasaHdrOutputPath : NasaOutputPath;

            var existing = AssetDatabase.LoadAssetAtPath<Texture2D>(outPath);
            if (existing != null && !rebuild && existing.width == resolvedWidth)
                return existing;
            if (!File.Exists(NasaGalaxyPath))
            {
                Debug.LogWarning("[CloudSkyLite] NASA SVS 2020 Milky Way EXR not found at " + NasaGalaxyPath
                    + "; download milkyway_2020_4k.exr from https://svs.gsfc.nasa.gov/4851 (public domain).");
                return null;
            }

            const string TempPath = "Assets/CloudSkyLite/Generated/RealSky/_NasaGalaxyTemp.exr";
            Texture2D source = null, output = null;
            try
            {
                CloudSkyLiteBaker.EnsureFolder(GeneratedFolder);
                File.Copy(NasaGalaxyPath, TempPath, true);
                AssetDatabase.ImportAsset(TempPath, ImportAssetOptions.ForceSynchronousImport);

                var importer = (TextureImporter)AssetImporter.GetAtPath(TempPath);
                if (importer != null)
                {
                    importer.textureType = TextureImporterType.Default;
                    importer.sRGBTexture = false;
                    importer.mipmapEnabled = false;
                    importer.isReadable = true;
                    importer.npotScale = TextureImporterNPOTScale.None;
                    importer.textureCompression = TextureImporterCompression.Uncompressed;
                    importer.maxTextureSize = resolvedWidth;
                    importer.SaveAndReimport();
                }
                AssetDatabase.ImportAsset(TempPath, ImportAssetOptions.ForceSynchronousImport);

                source = AssetDatabase.LoadAssetAtPath<Texture2D>(TempPath);
                if (source == null)
                {
                    AssetDatabase.Refresh(ImportAssetOptions.ForceSynchronousImport);
                    source = AssetDatabase.LoadAssetAtPath<Texture2D>(TempPath);
                }
                if (source == null)
                    throw new InvalidDataException("NASA EXR import failed: " + TempPath);

                int width = source.width;
                int height = source.height;
                Color[] pixels = source.GetPixels();

                // Robust luminance statistics on a strided subsample.
                int stride = Mathf.Max(1, pixels.Length / 400000);
                var luma = new float[pixels.Length];
                var sample = new List<float>(pixels.Length / stride + 1);
                for (int i = 0; i < pixels.Length; ++i)
                {
                    float l = pixels[i].r * 0.2126f + pixels[i].g * 0.7152f + pixels[i].b * 0.0722f;
                    luma[i] = l;
                    if ((i % stride) == 0)
                        sample.Add(l);
                }
                sample.Sort();
                float Percentile(float q) =>
                    sample[Mathf.Clamp(Mathf.RoundToInt(sample.Count * q), 0, sample.Count - 1)];

                // Subtract empty-space bias.
                // LDR mode maps into 0..1 sRGB via a filmic Reinhard curve; HDR mode keeps pure
                // linear radiance scaled to p99.8 = 1.0 without Reinhard compression or Clamp01.
                float floorValue = Percentile(useHdr ? 0.15f : 0.25f);
                float whiteRef = Mathf.Max(Percentile(0.998f) - floorValue, 1e-6f);

                for (int i = 0; i < pixels.Length; ++i)
                {
                    float l = luma[i];
                    float shifted = Mathf.Max(l - floorValue, 0f);
                    float mapped;
                    if (useHdr)
                    {
                        mapped = shifted / whiteRef;
                    }
                    else
                    {
                        float x = (shifted / whiteRef) * 1.6f;
                        mapped = x / (1f + 0.6f * x);
                    }
                    float gain = l > 1e-9f ? mapped / l : 0f;
                    Color c = pixels[i];
                    if (useHdr)
                    {
                        pixels[i] = new Color(
                            Mathf.Max(c.r * gain, 0f),
                            Mathf.Max(c.g * gain, 0f),
                            Mathf.Max(c.b * gain, 0f), 1f);
                    }
                    else
                    {
                        pixels[i] = new Color(
                            Mathf.LinearToGammaSpace(Mathf.Clamp01(c.r * gain)),
                            Mathf.LinearToGammaSpace(Mathf.Clamp01(c.g * gain)),
                            Mathf.LinearToGammaSpace(Mathf.Clamp01(c.b * gain)), 1f);
                    }
                }

                // Reproject from J2000 Equatorial (NASA SVS 4851: u = frac(0.5 - RA/2pi), v = 0.5 + Dec/pi)
                // into J2000 Galactic plate-carree (l, b) matching CloudLite_ESO_MilkyWay, so the Milky Way
                // band sits along the equator (b = 0) with 1:1 aspect ratio and zero polar pinching.
                var rawTex = new Texture2D(width, height,
                    useHdr ? TextureFormat.RGBAHalf : TextureFormat.RGBA32, false, useHdr);
                rawTex.wrapModeU = TextureWrapMode.Repeat;
                rawTex.wrapModeV = TextureWrapMode.Clamp;
                rawTex.filterMode = FilterMode.Bilinear;
                rawTex.SetPixels(pixels);
                rawTex.Apply(false, false);

                var galPixels = new Color[width * height];
                const double TwoPi = Math.PI * 2.0;
                for (int y = 0; y < height; ++y)
                {
                    double b = ((y + 0.5) / height - 0.5) * Math.PI;
                    double cb = Math.Cos(b), sb = Math.Sin(b);
                    for (int x = 0; x < width; ++x)
                    {
                        double l = (0.5 - (x + 0.5) / width) * TwoPi;
                        double gx = cb * Math.Cos(l);
                        double gy = cb * Math.Sin(l);
                        double gz = sb;

                        double ex = gx * (-0.0548755604) + gy * (0.4941094279) + gz * (-0.8676661490);
                        double ey = gx * (-0.8734370902) + gy * (-0.4448296300) + gz * (-0.1980763734);
                        double ez = gx * (-0.4838350155) + gy * (0.7469822445) + gz * (0.4559837762);

                        double uEq = 0.5 - Math.Atan2(ey, ex) / TwoPi;
                        uEq = uEq - Math.Floor(uEq);
                        double vEq = 0.5 + Math.Asin(Math.Max(-1.0, Math.Min(1.0, ez))) / Math.PI;

                        galPixels[y * width + x] = rawTex.GetPixelBilinear((float)uEq, (float)vEq);
                    }
                }
                Object.DestroyImmediate(rawTex);

                output = new Texture2D(width, height,
                    useHdr ? TextureFormat.RGBAHalf : TextureFormat.RGB24, false, useHdr);
                output.SetPixels(galPixels);
                output.Apply(false, false);

                // Suppress high-latitude Gaia star-subtraction shot-noise with the same
                // 5x5 median + 1x separable Gaussian reconstruction used for the ESO panorama.
                Shader procShader = Shader.Find("Hidden/CloudSkyLite/PrepareGalaxy");
                if (procShader != null)
                {
                    var procMat = new Material(procShader);
                    var rtFormat = useHdr ? RenderTextureFormat.ARGBHalf : RenderTextureFormat.ARGB32;
                    var rtReadWrite = useHdr ? RenderTextureReadWrite.Linear : RenderTextureReadWrite.sRGB;
                    var rt1 = RenderTexture.GetTemporary(width, height, 0, rtFormat, rtReadWrite);
                    var rt2 = RenderTexture.GetTemporary(width, height, 0, rtFormat, rtReadWrite);
                    var prevRt = RenderTexture.active;
                    bool prevSrgb = GL.sRGBWrite;
                    try
                    {
                        output.wrapModeU = TextureWrapMode.Repeat;
                        output.wrapModeV = TextureWrapMode.Clamp;
                        GL.sRGBWrite = !useHdr;
                        Graphics.Blit(output, rt1);
                        int[] passes = { 0, 0, 1, 1 };
                        for (int p = 0; p < passes.Length; ++p)
                        {
                            procMat.SetFloat("_Blur", passes[p]);
                            procMat.SetVector("_Axis", (p % 2) == 1
                                ? new Vector4(1f / width, 0f, 0f, 0f)
                                : new Vector4(0f, 1f / height, 0f, 0f));
                            Graphics.Blit(rt1, rt2, procMat);
                            var swap = rt1; rt1 = rt2; rt2 = swap;
                        }
                        RenderTexture.active = rt1;
                        output.ReadPixels(new Rect(0, 0, width, height), 0, 0);
                        output.Apply(false, false);
                    }
                    finally
                    {
                        GL.sRGBWrite = prevSrgb;
                        RenderTexture.active = prevRt;
                        RenderTexture.ReleaseTemporary(rt1);
                        RenderTexture.ReleaseTemporary(rt2);
                        Object.DestroyImmediate(procMat);
                    }
                }

                byte[] encoded = useHdr
                    ? output.EncodeToEXR(Texture2D.EXRFlags.CompressZIP)
                    : output.EncodeToPNG();
                File.WriteAllBytes(outPath, encoded);
                AssetDatabase.ImportAsset(outPath, ImportAssetOptions.ForceSynchronousImport);

                var outImporter = (TextureImporter)AssetImporter.GetAtPath(outPath);
                if (outImporter != null)
                {
                    outImporter.sRGBTexture = !useHdr;
                    outImporter.mipmapEnabled = true;
                    outImporter.maxTextureSize = width;
                    outImporter.npotScale = TextureImporterNPOTScale.None;
                    outImporter.textureCompression = TextureImporterCompression.CompressedHQ;
                    outImporter.wrapModeU = TextureWrapMode.Repeat;
                    outImporter.wrapModeV = TextureWrapMode.Clamp;
                    outImporter.SaveAndReimport();
                }
                Debug.Log("[CloudSkyLite] NASA SVS 2020 Milky Way (" + (useHdr ? "HDR EXR" : "LDR PNG") + "): "
                    + width + "x" + height + " -> " + outPath
                    + " floor=" + floorValue.ToString("G4") + " whiteRef=" + whiteRef.ToString("G4"));
                return AssetDatabase.LoadAssetAtPath<Texture2D>(outPath);
            }
            finally
            {
                // "source" is an imported asset (deleting the temp file disposes it); only the
                // in-memory output texture may be destroyed here.
                if (output != null) Object.DestroyImmediate(output);
                if (File.Exists(TempPath))
                {
                    AssetDatabase.DeleteAsset(TempPath);
                    AssetDatabase.Refresh();
                }
            }
        }

        /// <summary>Resolves (building on demand) the panorama texture for a galaxy map source.</summary>
        public static Texture2D GalaxyTextureFor(int source)
        {
            if (source >= 2)
            {
                string nasaPath = ActiveNasaOutputPath;
                Texture2D nasa = AssetDatabase.LoadAssetAtPath<Texture2D>(nasaPath);
                if (nasa == null && File.Exists(NasaGalaxyPath))
                    nasa = BuildNasaGalaxy(false, NasaOutputWidth, NasaOutputHdr);
                return nasa;
            }
            if (source >= 1)
            {
                Texture2D eso = AssetDatabase.LoadAssetAtPath<Texture2D>(GalaxyPath);
                if (eso == null && File.Exists(GalaxySourcePath))
                    eso = BuildGalaxy();
                return eso;
            }
            return null;
        }

        /// <summary>
        /// Applies a galaxy map source to a material. Each source needs its own panorama
        /// (galactic-parameterized ESO photo vs equatorial-parameterized NASA layer), so the
        /// texture and the _GalaxySource switch are always updated together.
        /// </summary>
        public static bool ApplyGalaxySource(Material mat, int source)
        {
            if (mat == null || !mat.HasProperty("_GalaxySource"))
                return false;
            Texture2D tex = GalaxyTextureFor(source);
            if (source > 0 && tex == null)
                source = 0; // texture unavailable -> graceful procedural fallback
            if (source > 0)
                mat.SetTexture("_ObservedGalaxyTex", tex);
            mat.SetFloat("_GalaxySource", source);
            EditorUtility.SetDirty(mat);
            return source > 0;
        }

        /// <summary>Binds the built night-sky assets onto a published sky material.</summary>
        public static void ApplyToMaterial(Material mat, bool useRealStars = true, int galaxySource = 1)
        {
            if (mat == null)
                return;
            if (useRealStars)
            {
                Texture2D data = AssetDatabase.LoadAssetAtPath<Texture2D>(DataPath);
                if (data == null && File.Exists(CatalogPath))
                    data = BuildCatalogData();
                if (data != null)
                {
                    mat.SetTexture("_RealStarData", data);
                    mat.SetFloat("_StarSource", 1f);
                }
            }
            if (galaxySource > 0)
                ApplyGalaxySource(mat, galaxySource);
            EditorUtility.SetDirty(mat);
        }
    }
}
