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
        private static readonly JsonDocumentOptions Opts = new JsonDocumentOptions { MaxDepth = 1024 };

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
        public static object? ConvertFromJson(string json, string[]? fields)
        {
            if (string.IsNullOrEmpty(json)) return null;
            using var doc = JsonDocument.Parse(json, Opts);
            return ReadRoot(doc.RootElement, CachedFieldTree(fields), false);
        }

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
        public static object? ConvertFromJsonToDictionary(string json, string[]? fields)
        {
            if (string.IsNullOrEmpty(json)) return null;
            using var doc = JsonDocument.Parse(json, Opts);
            return ReadRoot(doc.RootElement, CachedFieldTree(fields), true);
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
            using var doc = JsonDocument.Parse(json.Value, Opts);
            return ReadRoot(doc.RootElement, null, false);
        }

        // Records live at the root, or one level down if the root is an array.
        private static object? ReadRoot(JsonElement root, FieldTree? keep, bool dict)
        {
            if (root.ValueKind == JsonValueKind.Array)
            {
                var rows = new object?[root.GetArrayLength()];
                int r = 0;
                foreach (var item in root.EnumerateArray()) rows[r++] = ReadRecord(item, keep, dict);
                return rows;
            }

            return ReadRecord(root, keep, dict);
        }

        /// <summary>A record, or an object inside one that a dotted path reaches into.</summary>
        private static object? ReadRecord(JsonElement el, FieldTree? keep, bool dict)
        {
            if (el.ValueKind != JsonValueKind.Object) return ReadValue(el, dict);

            if (dict)
            {
                var d = new Dictionary<string, object?>(keep?.Count ?? 0, StringComparer.OrdinalIgnoreCase);
                foreach (var p in el.EnumerateObject())
                {
                    FieldTree? sub = null;
                    if (keep != null && !keep.TryGetValue(p.Name, out sub)) continue;
                    var value = sub == null ? ReadValue(p.Value, true) : ReadProjected(p.Value, sub, true);
                    // Keys differing only in case: the last wins with its own casing, as on the PSObject path.
                    if (!d.TryAdd(p.Name, value)) { d.Remove(p.Name); d[p.Name] = value; }
                }
                return d;
            }

            var pso = new PSObject();
            foreach (var p in el.EnumerateObject())
            {
                // Skipped fields are never materialized — this is the whole point of projection.
                FieldTree? sub = null;
                if (keep != null && !keep.TryGetValue(p.Name, out sub)) continue;
                PSMembers.AddNoteProperty(pso, p.Name, sub == null ? ReadValue(p.Value, false) : ReadProjected(p.Value, sub, false));
            }
            return pso;
        }

        /// <summary>A value a dotted path continues into: objects are projected, arrays per element, scalars kept.</summary>
        private static object? ReadProjected(JsonElement el, FieldTree keep, bool dict)
        {
            if (el.ValueKind == JsonValueKind.Object) return ReadRecord(el, keep, dict);
            if (el.ValueKind != JsonValueKind.Array) return ReadValue(el, dict);
            var list = new object?[el.GetArrayLength()];
            int i = 0;
            foreach (var item in el.EnumerateArray()) list[i++] = ReadProjected(item, keep, dict);
            return list;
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
            using var doc = JsonDocument.Parse(json, Opts);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Array)
                return TryReadStringField(root, field, out var one) ? new[] { one } : null;

            var values = new string?[root.GetArrayLength()];
            int i = 0;
            foreach (var item in root.EnumerateArray())
                if (!TryReadStringField(item, field, out values[i++])) return null;
            return values;
        }

        private static bool TryReadStringField(JsonElement record, string field, out string? value)
        {
            value = null;
            if (record.ValueKind != JsonValueKind.Object) return false;
            bool found = false;
            foreach (var p in record.EnumerateObject())
            {
                if (!string.Equals(p.Name, field, StringComparison.OrdinalIgnoreCase)) continue;
                if (found) return false;
                found = true;
                if (p.Value.ValueKind == JsonValueKind.Null) continue;
                if (p.Value.ValueKind != JsonValueKind.String || ReadString(p.Value) is not string s) return false;
                value = s;
            }
            return true;
        }

        /// <summary>
        /// A JSON string as ConvertFrom-Json reads it: ISO-8601 and "/Date(ms)/" values become DateTime. Newtonsoft
        /// only tries strings of 19-40 chars with a 'T' at index 10, so date-only and minute-precision values stay strings.
        /// </summary>
        private static object ReadString(JsonElement el)
        {
            var s = el.GetString()!;
            if (s.Length >= 19 && s.Length <= 40 && char.IsDigit(s[0]) && s[10] == 'T' && el.TryGetDateTime(out var dt)) return dt;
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
        private static object? ReadValue(JsonElement el, bool dict)
        {
            switch (el.ValueKind)
            {
                case JsonValueKind.Object:
                    if (dict) return ReadRecord(el, null, true);
                    var pso = new PSObject();
                    foreach (var p in el.EnumerateObject())
                        PSMembers.AddNoteProperty(pso, p.Name, ReadValue(p.Value, false));
                    return pso;

                case JsonValueKind.Array:
                    var list = new object?[el.GetArrayLength()];
                    int i = 0;
                    foreach (var item in el.EnumerateArray()) list[i++] = ReadValue(item, dict);
                    return list;

                case JsonValueKind.String:
                    return ReadString(el);

                case JsonValueKind.True:  return true;
                case JsonValueKind.False: return false;
                case JsonValueKind.Null:  return null;

                case JsonValueKind.Number:
                    // ConvertFrom-Json yields Int64 for all integers — never narrow to Int32.
                    if (el.TryGetInt64(out long l)) return l;
                    return el.GetDouble();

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
