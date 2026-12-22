using System;
using System.Buffers;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Management.Automation;
using System.Text;
using System.Text.Json;
using Newtonsoft.Json;

namespace CIPP
{
    /// <summary>
    /// Fast JSON -> PowerShell converter for the CippReportingDB read path, replacing
    /// `ConvertFrom-Json` in New-CIPPDbRequest.
    ///
    /// COMPATIBILITY: reproduces ConvertFrom-Json's observable semantics, because every caller
    /// depends on them and any divergence fails *silently*:
    ///   - PSCustomObject records, so `$x[0]`, `$x.Count` and `$x.PSObject.Properties` all keep
    ///     the scalar semantics callers rely on. Dictionary records are cheaper but change those, so they
    ///     are a separate opt-in (ConvertFromJsonToDictionary), never the default.
    ///   - ISO-8601-looking strings become [DateTime] (tests compare these against [datetime]).
    ///   - Every integer becomes Int64 regardless of magnitude (never Int32).
    /// Matching these costs nothing measurable, so there is no reason to ship divergence.
    ///
    /// PERFORMANCE: without a field list this is modestly faster and allocates less than
    /// ConvertFrom-Json, but retains the SAME live bytes — the parser was never the memory cost.
    /// The memory win comes from <paramref name="fields"/>: not materializing unread fields.
    /// </summary>
    public static class CippJson
    {
        private static readonly JsonReaderOptions Opts = new JsonReaderOptions { MaxDepth = 1024 };

        // Throws on a lone surrogate instead of reading it as U+FFFD.
        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);

        /// <summary>Convert a JSON document, materializing every field.</summary>
        public static object? ConvertFromJson(string json) => ConvertFromJson(json, null);

        /// <summary>
        /// Convert a JSON document, keeping only <paramref name="fields"/> on each RECORD.
        ///
        /// Records are the root object, or each element of an array root. A plain field keeps its
        /// ENTIRE value. A dotted path keeps only that part of it: `assignedLicenses.skuId` keeps
        /// `assignedLicenses` with just `skuId` on each element, `manager.id` keeps `manager` with
        /// just `id`. Arrays are projected per element. A plain field wins over a path into it.
        /// Matching is case-insensitive. A segment starting with '@' is never split, so
        /// `@odata.type` and `members.@odata.type` work. Null/empty keeps everything.
        ///
        /// The saving scales with how much of the record is dropped.
        /// </summary>
        public static object? ConvertFromJson(string json, string[]? fields) => Parse(json, CachedFieldTree(fields), false);

        /// <summary>
        /// ConvertFromJson with each record and nested object as a case-insensitive Dictionary&lt;string, object&gt;
        /// instead of a PSCustomObject: the same field projection, values and dates, at a fraction of the memory.
        /// PowerShell reads `$row.field`, nested paths, `$rows.field`, foreach and Where on these as on records. It does
        /// NOT read them through `-Property` (Select-, Sort-, Group-, Measure-, Compare-Object, Format-Table read nothing:
        /// use a scriptblock or foreach), `$row.PSObject.Properties` (test a field with `$row.ContainsKey`), `$x[0]` on
        /// a single record, `-is [pscustomobject]` or `"$row"`. Fields named Count, Keys or Values hide the dictionary's own
        /// members, and a field added with Add-Member is not serialised (assign `$row['name']` instead).
        /// For readers that only read named fields.
        /// </summary>
        public static object? ConvertFromJsonToDictionary(string json, string[]? fields) => Parse(json, CachedFieldTree(fields), true);

        private static object? Parse(string json, FieldTree? keep, bool dict)
        {
            if (string.IsNullOrEmpty(json)) return null;
            var bytes = RentUtf8(json, out int length);
            try { return ReadRoot(bytes.AsSpan(0, length), keep, dict); }
            finally { ReturnUtf8(bytes, length); }
        }

        // The reader walks UTF-8: transcode into a pooled buffer, cleared on return.
        private static byte[] RentUtf8(string json, out int length)
        {
            var bytes = ArrayPool<byte>.Shared.Rent(Utf8.GetByteCount(json));
            length = Utf8.GetBytes(json, bytes);
            return bytes;
        }

        private static void ReturnUtf8(byte[] bytes, int length)
        {
            bytes.AsSpan(0, length).Clear();
            ArrayPool<byte>.Shared.Return(bytes);
        }

        // Callers parse row after row with the same field list: build its tree once per thread, not once per row.
        [ThreadStatic] private static string[]? _lastFields;
        [ThreadStatic] private static FieldTree? _lastTree;

        private static FieldTree? CachedFieldTree(string[]? fields)
        {
            if (fields == null || fields.Length == 0) return null;
            if (_lastFields != null && fields.AsSpan().SequenceEqual(_lastFields)) return _lastTree;
            _lastTree = BuildFieldTree(fields);
            _lastFields = (string[])fields.Clone();
            return _lastTree;
        }

        /// <summary>A projection level: each kept name maps to its sub-projection, or null to keep the value whole.</summary>
        private sealed class FieldTree : Dictionary<string, FieldTree?>
        {
            public FieldTree() : base(StringComparer.OrdinalIgnoreCase) { }
        }

        private static FieldTree? BuildFieldTree(string[]? fields)
        {
            if (fields == null || fields.Length == 0) return null;
            var root = new FieldTree();
            foreach (var field in fields)
            {
                if (string.IsNullOrEmpty(field)) continue;
                // The exact name stays a whole-value field, as before paths existed (a literal '@odata.type').
                root[field] = null;
                var parts = field.Split('.');
                if (parts.Length < 2 || parts[0].StartsWith('@')) continue;
                var node = root;
                for (int i = 0; i < parts.Length; i++)
                {
                    var at = parts[i].StartsWith('@');
                    var last = at || i == parts.Length - 1;
                    var name = at ? string.Join('.', parts, i, parts.Length - i) : parts[i];
                    if (last) { node[name] = null; break; }
                    if (node.TryGetValue(name, out var child))
                    {
                        if (child == null) break;  // already kept whole
                        node = child;
                    }
                    else
                    {
                        var next = new FieldTree();
                        node[name] = next;
                        node = next;
                    }
                }
            }
            return root;
        }

        /// <summary>
        /// A CIPPRestClient response body, parsed straight from its UTF-8 bytes: the same result as
        /// ConvertFromJson(response.Content) without decoding the body into a string first.
        /// </summary>
        public static object? ConvertFromResponse(HttpResult response)
        {
            var json = response.ContentBytes is { } bytes ? HttpBody.Utf8(bytes) : null;
            if (json is null) return ConvertFromJson(response.Content);
            if (json.Value.Length == 0) return null;
            return ReadRoot(json.Value.Span, null, false);
        }

        // Records live at the root, or one level down if the root is an array.
        private static object? ReadRoot(ReadOnlySpan<byte> utf8, FieldTree? keep, bool dict)
        {
            var r = new Utf8JsonReader(utf8, Opts);
            r.Read();
            var result = r.TokenType == JsonTokenType.StartArray ? ReadArray(ref r, keep, dict, false) : ReadRecord(ref r, keep, dict);
            r.Read();  // throws on anything after the root value
            return result;
        }

        /// <summary>A record, or an object inside one that a dotted path reaches into.</summary>
        private static object? ReadRecord(ref Utf8JsonReader r, FieldTree? keep, bool dict)
        {
            if (r.TokenType != JsonTokenType.StartObject) return ReadValue(ref r, dict);

            // Projected names are compared in place: skipped fields never become strings or values.
            Span<char> nameBuffer = keep == null ? default : stackalloc char[128];
            var d = dict ? new Dictionary<string, object?>(keep?.Count ?? 0, StringComparer.OrdinalIgnoreCase) : null;
            var pso = dict ? null : new PSObject();
            while (r.Read() && r.TokenType == JsonTokenType.PropertyName)
            {
                string name;
                FieldTree? sub = null;
                if (keep == null) name = r.GetString()!;
                else
                {
                    var chars = r.ValueSpan.Length <= nameBuffer.Length ? nameBuffer : new char[r.ValueSpan.Length];
                    chars = chars.Slice(0, r.CopyString(chars));
                    bool kept = false;
                    foreach (var field in keep)
                    {
                        if (!chars.Equals(field.Key, StringComparison.OrdinalIgnoreCase)) continue;
                        sub = field.Value;
                        kept = true;
                        break;
                    }
                    if (!kept) { r.Skip(); continue; }
                    name = new string(chars);
                }
                r.Read();
                var value = sub == null ? ReadValue(ref r, dict) : ReadProjected(ref r, sub, dict);
                if (d == null) PSMembers.AddNoteProperty(pso!, name, value);
                // Keys differing only in case: the last wins with its own casing, as on the PSObject path.
                else if (!d.TryAdd(name, value)) { d.Remove(name); d[name] = value; }
            }
            return (object?)d ?? pso;
        }

        /// <summary>A value a dotted path continues into: objects are projected, arrays per element, scalars kept.</summary>
        private static object? ReadProjected(ref Utf8JsonReader r, FieldTree keep, bool dict)
        {
            if (r.TokenType == JsonTokenType.StartObject) return ReadRecord(ref r, keep, dict);
            if (r.TokenType == JsonTokenType.StartArray) return ReadArray(ref r, keep, dict, true);
            return ReadValue(ref r, dict);
        }

        // Elements are whole values, records of an array root, or projected values (nested) when a path continues into the array.
        private static object?[] ReadArray(ref Utf8JsonReader r, FieldTree? keep, bool dict, bool nested)
        {
            var buffer = ArrayPool<object?>.Shared.Rent(16);
            int n = 0;
            try
            {
                while (r.Read() && r.TokenType != JsonTokenType.EndArray)
                {
                    if (n == buffer.Length)
                    {
                        var grown = ArrayPool<object?>.Shared.Rent(n * 2);
                        Array.Copy(buffer, grown, n);
                        Array.Clear(buffer, 0, n);
                        ArrayPool<object?>.Shared.Return(buffer);
                        buffer = grown;
                    }
                    buffer[n++] = keep == null ? ReadValue(ref r, dict) : nested ? ReadProjected(ref r, keep, dict) : ReadRecord(ref r, keep, dict);
                }
                if (n == 0) return new object?[0];
                var list = new object?[n];
                Array.Copy(buffer, list, n);
                return list;
            }
            finally
            {
                Array.Clear(buffer, 0, n);
                ArrayPool<object?>.Shared.Return(buffer);
            }
        }

        /// <summary>
        /// One string field of each record (array root) or of the record (object root), without building
        /// the records: what `@((ConvertFromJson $json).field)` gives when every value is a plain string.
        /// A missing or null value is null. Returns null when that is not exact (a value that is not a string,
        /// a string ConvertFrom-Json reads as a date, a non-object record or a repeated field), so the caller
        /// can fall back to ConvertFromJson.
        /// </summary>
        public static string?[]? ReadStringField(string json, string field)
        {
            if (string.IsNullOrEmpty(json)) return null;
            var bytes = RentUtf8(json, out int length);
            try
            {
                var r = new Utf8JsonReader(bytes.AsSpan(0, length), Opts);
                r.Read();
                string?[]? values;
                if (r.TokenType != JsonTokenType.StartArray) values = TryReadStringField(ref r, field, out var one) ? new[] { one } : null;
                else
                {
                    var list = new List<string?>();
                    while (r.Read() && r.TokenType != JsonTokenType.EndArray)
                    {
                        if (!TryReadStringField(ref r, field, out var value)) return null;
                        list.Add(value);
                    }
                    values = list.ToArray();
                }
                if (values != null) r.Read();  // throws on anything after the root value
                return values;
            }
            finally { ReturnUtf8(bytes, length); }
        }

        private static bool TryReadStringField(ref Utf8JsonReader r, string field, out string? value)
        {
            value = null;
            if (r.TokenType != JsonTokenType.StartObject) return false;
            bool found = false;
            Span<char> nameBuffer = stackalloc char[128];
            while (r.Read() && r.TokenType == JsonTokenType.PropertyName)
            {
                var name = r.ValueSpan.Length <= nameBuffer.Length ? nameBuffer : new char[r.ValueSpan.Length];
                if (!name.Slice(0, r.CopyString(name)).Equals(field, StringComparison.OrdinalIgnoreCase)) { r.Skip(); continue; }
                if (found) return false;
                found = true;
                r.Read();
                if (r.TokenType == JsonTokenType.Null) continue;
                if (r.TokenType != JsonTokenType.String || ReadString(ref r) is not string s) return false;
                value = s;
            }
            return true;
        }

        /// <summary>
        /// A JSON string as ConvertFrom-Json reads it: ISO-8601 and "/Date(ms)/" values become DateTime. Newtonsoft
        /// only tries strings of 19-40 chars with a 'T' at index 10, so date-only and minute-precision values stay strings.
        /// </summary>
        private static object ReadString(ref Utf8JsonReader r)
        {
            var s = r.GetString()!;
            if (s.Length >= 19 && s.Length <= 40 && char.IsDigit(s[0]) && s[10] == 'T' && r.TryGetDateTime(out var dt)) return dt;
            return TryParseMicrosoftDate(s, out var msDate) ? msDate : s;
        }

        /// <summary>Newtonsoft's "/Date(ms[+-hhmm])/": UTC, or local time when an offset is present.</summary>
        private static bool TryParseMicrosoftDate(string s, out DateTime value)
        {
            value = default;
            if (s.Length < 9 || !s.StartsWith("/Date(", StringComparison.Ordinal) || !s.EndsWith(")/", StringComparison.Ordinal)) return false;
            var inner = s.AsSpan(6, s.Length - 8);
            int sign = inner.Length > 1 ? inner.Slice(1).IndexOfAny('+', '-') : -1;
            var ms = sign >= 0 ? inner.Slice(0, sign + 1) : inner;
            if (!long.TryParse(ms, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out long millis)) return false;
            if (sign >= 0)
            {
                var offset = inner.Slice(sign + 1);
                if (offset.Length != 5 || !int.TryParse(offset.Slice(1), NumberStyles.None, CultureInfo.InvariantCulture, out _)) return false;
            }
            DateTime utc;
            try { utc = DateTime.UnixEpoch.AddMilliseconds(millis); } catch (ArgumentOutOfRangeException) { return false; }
            value = sign >= 0 ? utc.ToLocalTime() : utc;
            return true;
        }

        /// <summary>Everything below the record level: materialized in full.</summary>
        private static object? ReadValue(ref Utf8JsonReader r, bool dict)
        {
            switch (r.TokenType)
            {
                case JsonTokenType.StartObject: return ReadRecord(ref r, null, dict);
                case JsonTokenType.StartArray:  return ReadArray(ref r, null, dict, false);
                case JsonTokenType.String:      return ReadString(ref r);
                case JsonTokenType.True:        return true;
                case JsonTokenType.False:       return false;
                case JsonTokenType.Null:        return null;

                case JsonTokenType.Number:
                    // ConvertFrom-Json yields Int64 for all integers — never narrow to Int32.
                    if (r.TryGetInt64(out long l)) return l;
                    return r.GetDouble();

                default: return null;
            }
        }

        /// <summary>
        /// Serializes like `ConvertTo-Json -InputObject $value -Depth $depth -Compress`, for the values
        /// ConvertFrom-Json and PowerShell-built rows hold: PSCustomObject, IDictionary, IList, string,
        /// bool, numbers, DateTime, Guid, enums and null. Returns null for anything else, or anything
        /// nested deeper than depth, so the caller can fall back to ConvertTo-Json.
        /// </summary>
        public static string? ToJson(object? value, int depth = 100)
        {
            // One builder per thread, taken while in use so a re-entrant call (a script property) gets its own
            var sb = t_builder ?? new StringBuilder(1024);
            t_builder = null;
            try
            {
                using (var w = new JsonTextWriter(new StringWriter(sb, CultureInfo.InvariantCulture)) { Formatting = Formatting.None, ArrayPool = CharPool.Instance })
                {
                    if (!TryWrite(w, value, depth)) return null;
                }
                return sb.ToString();
            }
            finally
            {
                sb.Clear();
                if (sb.Capacity <= MaxPooledBuilderChars) t_builder = sb;
            }
        }

        [ThreadStatic] private static StringBuilder? t_builder;
        private const int MaxPooledBuilderChars = 256 * 1024;

        private sealed class CharPool : IArrayPool<char>
        {
            public static readonly CharPool Instance = new();
            public char[] Rent(int minimumLength) => ArrayPool<char>.Shared.Rent(minimumLength);
            public void Return(char[]? array) { if (array != null) ArrayPool<char>.Shared.Return(array); }
        }

        private static bool TryWrite(JsonTextWriter w, object? v, int depth)
        {
            // An empty pipeline assigned to a variable holds AutomationNull, which ConvertTo-Json writes as null
            if (ReferenceEquals(v, System.Management.Automation.Internal.AutomationNull.Value)) { w.WriteNull(); return true; }
            if (v is PSObject pso)
            {
                if (pso.BaseObject is PSCustomObject)
                {
                    if (depth < 0) return false;
                    w.WriteStartObject();
                    foreach (var p in PSMembers.Available ? PSMembers.InstanceProperties(pso) : pso.Properties)
                    {
                        object? pv;
                        try { pv = p.Value; } catch { return false; }
                        w.WritePropertyName(p.Name);
                        if (!TryWrite(w, pv, depth - 1)) return false;
                    }
                    w.WriteEndObject();
                    return true;
                }
                // ConvertTo-Json ignores note properties on strings and dates only; anything else with
                // them is written as {"value":...}.
                var baseObject = pso.BaseObject;
                if (!(baseObject is string || baseObject is DateTime)
                    && (PSMembers.Available ? PSMembers.HasNoteProperty(pso) : pso.Properties.Match("*", PSMemberTypes.NoteProperty).Count > 0)) return false;
                v = baseObject;
            }

            switch (v)
            {
                case null: w.WriteNull(); return true;
                case string s: w.WriteValue(s); return true;
                case bool b: w.WriteValue(b); return true;
                case long l: w.WriteValue(l); return true;
                case int i: w.WriteValue(i); return true;
                case double d: w.WriteValue(d); return true;
                case decimal m: w.WriteValue(m); return true;
                case DateTime dt: w.WriteValue(dt); return true;
                case Guid g: w.WriteValue(g.ToString()); return true;
                case Enum e: w.WriteValue(Convert.ToInt64(e, CultureInfo.InvariantCulture)); return true;
                case IDictionary dict:
                    if (depth < 0) return false;
                    w.WriteStartObject();
                    foreach (DictionaryEntry e in dict)
                    {
                        w.WritePropertyName(e.Key.ToString() ?? string.Empty);
                        if (!TryWrite(w, e.Value, depth - 1)) return false;
                    }
                    w.WriteEndObject();
                    return true;
                case IList list:
                    if (depth < 0) return false;
                    w.WriteStartArray();
                    foreach (var x in list)
                        if (!TryWrite(w, x, depth - 1)) return false;
                    w.WriteEndArray();
                    return true;
                default:
                    return false;
            }
        }
    }
}
