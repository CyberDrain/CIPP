using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Threading;
using OfficeIMO.Drawing;
using OfficeIMO.Pdf;

namespace CIPP.Reporting
{
    /// <summary>What <see cref="ReportFont.Inspect"/> found in an uploaded font file.</summary>
    public sealed class ReportFontInfo
    {
        public required string Name { get; init; }
        public required int Weight { get; init; }
        public required bool Italic { get; init; }
        public required string ContentType { get; init; }
    }

    /// <summary>
    /// A branding typeface used in place of Helvetica: the regular face and an optional bold one. A report
    /// embeds it in the Helvetica slots, so every run, table cell and drawn label that names Helvetica draws
    /// in it, and the layout's width estimates (<see cref="ReportComponents.TextEm"/>) measure with it while
    /// that report renders. Without a bold face OfficeIMO emboldens the regular one.
    /// </summary>
    public sealed class ReportFont
    {
        public const int MaxBytes = 5 * 1024 * 1024;

        private static readonly AsyncLocal<ReportFont?> Active = new();
        internal static ReportFont? Current => Active.Value;

        // OfficeIMO draws an emboldened watermark as a form XObject, which LiftWatermark cannot move, so a
        // font without a bold face marks pages in its regular weight.
        internal static bool MarkIsBold => Current is null || Current._bold is not null;

        private readonly OfficeTrueTypeFont _regular;
        private readonly OfficeTrueTypeFont? _bold;
        private readonly Dictionary<char, double> _regularEm = new();
        private readonly Dictionary<char, double> _boldEm = new();
        private readonly HashSet<int> _covered;
        internal PdfEmbeddedFontFamily Family { get; }

        private ReportFont(string familyName, byte[] regular, OfficeTrueTypeFont regularFont, HashSet<int> covered, byte[]? bold, OfficeTrueTypeFont? boldFont)
        {
            _regular = regularFont;
            _bold = boldFont;
            _covered = covered;
            Family = new PdfEmbeddedFontFamily(familyName, regular, bold, null, null);
        }

        /// <summary>
        /// The font a branding names, from its data-URL faces. Null when there is none, or when the regular
        /// face cannot be used: a report then renders in Helvetica rather than failing. A bold face that
        /// cannot be used is dropped and the regular one is emboldened.
        /// </summary>
        internal static ReportFont? FromBranding(string? regularDataUrl, string? boldDataUrl)
        {
            var regular = DecodeDataUrl(regularDataUrl);
            if (regular is null || !TryRead(regular, out var regularFont, out var covered, out _)) return null;
            var bold = DecodeDataUrl(boldDataUrl);
            OfficeTrueTypeFont? boldFont = null;
            if (bold is not null && TryRead(bold, out boldFont, out var boldCovered, out _)) covered.IntersectWith(boldCovered);
            else bold = null;
            var name = FamilyName(regularFont!.DisplayName);
            return new ReportFont(name, regular, regularFont, covered, bold, boldFont);
        }

        /// <summary>Makes <paramref name="font"/> the one width estimates measure with until disposed.</summary>
        internal static IDisposable Use(ReportFont? font)
        {
            var previous = Active.Value;
            Active.Value = font;
            return new Restore(previous);
        }

        private sealed class Restore : IDisposable
        {
            private readonly ReportFont? _previous;
            public Restore(ReportFont? previous) => _previous = previous;
            public void Dispose() => Active.Value = _previous;
        }

        /// <summary>A run of text's advance in em, without kerning (the PDFs are written without it).</summary>
        internal double TextEm(string s, bool bold)
        {
            var face = bold && _bold is not null ? _bold : _regular;
            var cache = bold && _bold is not null ? _boldEm : _regularEm;
            var em = 0.0;
            foreach (var ch in s)
            {
                if (!cache.TryGetValue(ch, out var w))
                {
                    w = char.IsSurrogate(ch) ? 0.556 : face.Measure(ch.ToString(), 1);
                    cache[ch] = w;
                }
                em += w;
            }
            return em;
        }

        /// <summary>
        /// <paramref name="s"/> with every character the standard fonts would have drawn (Latin-1 and the
        /// CP1252 punctuation) but this font has no glyph for replaced by a plain stand-in: an unaccented
        /// letter, straight quotes, a hyphen, or '?'. OfficeIMO refuses to write text a font cannot draw.
        /// Emoji are left to the emoji fallback font.
        /// </summary>
        internal string Fit(string s)
        {
            var i = 0;
            while (i < s.Length && !Missing(s[i])) i++;
            if (i == s.Length) return s;
            var sb = new StringBuilder(s.Length + 8).Append(s, 0, i);
            for (; i < s.Length; i++)
                if (Missing(s[i])) sb.Append(StandIn(s[i]));
                else sb.Append(s[i]);
            return sb.ToString();
        }

        private bool Missing(char c) => c != '\n' && (c <= '\u00FF' || ReportMarkdown.IsWinAnsiSpecial(c)) && !_covered.Contains(c);

        private string StandIn(char c)
        {
            switch (c)
            {
                case '\u00A0': return " ";
                case '\u2018': case '\u2019': case '\u201A': case '\u2039': case '\u203A': return "'";
                case '\u201C': case '\u201D': case '\u201E': case '\u00AB': case '\u00BB': return "\"";
                case '\u2013': case '\u2014': case '\u2022': case '\u00B7': case '\u00AD': return "-";
                case '\u2026': return "...";
                case '\u20AC': return "EUR";
                case '\u2122': return "TM";
                case '\u00A9': return "(C)";
                case '\u00AE': return "(R)";
                case '\u00D7': return "x";
                case '\u00DF': return "ss";
                case '\u00C6': return "AE";
                case '\u00E6': return "ae";
                case '\u0152': return "OE";
                case '\u0153': return "oe";
                case '\u00D8': return "O";
                case '\u00F8': return "o";
            }
            var plain = new StringBuilder();
            foreach (var d in c.ToString().Normalize(NormalizationForm.FormD))
                if (CharUnicodeInfo.GetUnicodeCategory(d) != UnicodeCategory.NonSpacingMark) plain.Append(d);
            var stand = plain.ToString();
            foreach (var d in stand) if (Missing(d) || d == c) return "?";
            return stand.Length > 0 ? stand : "?";
        }

        /// <summary>
        /// Checks that an uploaded font file can be used for reports and returns its name and style. Throws
        /// <see cref="ArgumentException"/> with a message for the technician when it cannot.
        /// </summary>
        public static ReportFontInfo Inspect(byte[] data)
        {
            if (data is null || data.Length == 0) throw new ArgumentException("The font file is empty.");
            if (data.Length > MaxBytes) throw new ArgumentException("Font files must be smaller than 5MB.");
            if (!TryRead(data, out var font, out _, out var problem)) throw new ArgumentException(problem);
            var face = font!.FaceDescriptor;
            return new ReportFontInfo
            {
                Name = font.DisplayName ?? "Uploaded font",
                Weight = face.Weight,
                Italic = face.Slant != OfficeFontSlant.Normal,
                ContentType = "font/ttf",
            };
        }

        private static bool TryRead(byte[] data, out OfficeTrueTypeFont? font, out HashSet<int> covered, out string problem)
        {
            font = null;
            covered = new HashSet<int>();
            switch (Tag(data, 0))
            {
                case "\0\u0001\0\0":
                case "true":
                    break;
                case "OTTO":
                    problem = "This font uses PostScript (CFF) outlines, which reports cannot embed. Upload the TrueType (.ttf) version of the font.";
                    return false;
                case "ttcf":
                    problem = "This is a font collection (.ttc). Upload a single font file (.ttf) instead.";
                    return false;
                case "wOFF":
                case "wOF2":
                    problem = "Web fonts (.woff, .woff2) cannot be embedded. Upload the TrueType (.ttf) version of the font.";
                    return false;
                default:
                    problem = "This is not a TrueType font file. Upload a .ttf file.";
                    return false;
            }

            var tables = ReadTables(data);
            if (tables.ContainsKey("fvar"))
            {
                problem = "This is a variable font, which reports cannot embed. Upload a static font file instead, for example the Regular .ttf from the font's static folder.";
                return false;
            }
            // OS/2 fsType: bit 1 is Restricted License embedding, bit 9 bitmap-only embedding. A font licensed
            // that way may not be put into a PDF.
            if (tables.TryGetValue("OS/2", out var os2) && os2.offset + 10 <= data.Length)
            {
                var fsType = (data[os2.offset + 8] << 8) | data[os2.offset + 9];
                if ((fsType & 0x0002) != 0 && (fsType & 0x000C) == 0 || (fsType & 0x0200) != 0)
                {
                    problem = "This font's licence does not allow it to be embedded in documents.";
                    return false;
                }
            }

            font = OfficeTrueTypeFont.TryLoad(data);
            if (font is null)
            {
                problem = "The font file could not be read. It may be damaged; try downloading it again.";
                return false;
            }

            covered.UnionWith(FontCmap.ReadCodepoints(data));
            var missing = new StringBuilder();
            for (var cp = 0x21; cp <= 0x7E; cp++)
                if (!covered.Contains(cp)) missing.Append((char)cp);
            if (missing.Length > 0)
            {
                font = null;
                var shown = missing.Length > 12 ? missing.ToString(0, 12) + "..." : missing.ToString();
                problem = $"This font has no characters for {shown}, which reports need. Upload a font that covers the basic Latin alphabet, digits and punctuation.";
                return false;
            }

            problem = string.Empty;
            return true;
        }

        // The family part of a face's name ("Poppins" from "Poppins Regular"), which names the embedded faces.
        private static string FamilyName(string? displayName)
        {
            var name = (displayName ?? string.Empty).Trim();
            foreach (var style in new[] { " Regular", " Book", " Normal", " Roman" })
                if (name.EndsWith(style, StringComparison.OrdinalIgnoreCase)) return name[..^style.Length].Trim();
            return name.Length > 0 ? name : "BrandFont";
        }

        private static byte[]? DecodeDataUrl(string? dataUrl)
        {
            if (string.IsNullOrWhiteSpace(dataUrl)) return null;
            var comma = dataUrl.IndexOf(',');
            if (!dataUrl.StartsWith("data:", StringComparison.OrdinalIgnoreCase) || comma < 0
                || !dataUrl.AsSpan(0, comma).EndsWith(";base64", StringComparison.OrdinalIgnoreCase)) return null;
            try { return Convert.FromBase64String(dataUrl[(comma + 1)..]); }
            catch (FormatException) { return null; }
        }

        private static string Tag(byte[] f, int at) => at + 4 <= f.Length ? Encoding.Latin1.GetString(f, at, 4) : string.Empty;

        // The sfnt table directory: tag -> (offset, length).
        private static Dictionary<string, (int offset, int length)> ReadTables(byte[] f)
        {
            var tables = new Dictionary<string, (int, int)>(StringComparer.Ordinal);
            if (f.Length < 12) return tables;
            var count = (f[4] << 8) | f[5];
            for (var i = 0; i < count; i++)
            {
                var rec = 12 + i * 16;
                if (rec + 16 > f.Length) break;
                var offset = (int)((uint)(f[rec + 8] << 24) | (uint)(f[rec + 9] << 16) | (uint)(f[rec + 10] << 8) | f[rec + 11]);
                var length = (int)((uint)(f[rec + 12] << 24) | (uint)(f[rec + 13] << 16) | (uint)(f[rec + 14] << 8) | f[rec + 15]);
                tables[Tag(f, rec)] = (offset, length);
            }
            return tables;
        }
    }
}
