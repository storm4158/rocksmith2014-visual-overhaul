// Song grade table: one song file at a time (read only) and the table rows. See song_table_core.cs.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace RsSongTable
{
    public sealed class ScanResult
    {
        public Dictionary<string, SongRec> Songs = new Dictionary<string, SongRec>(), Bass = new Dictionary<string, SongRec>();
        public List<string> Order = new List<string>(), BassOrder = new List<string>();
        public Dictionary<string, double?[]> Lasers = new Dictionary<string, double?[]>();
        public Dictionary<string, string> LaserSource = new Dictionary<string, string>();   // key -> xml / sng / why none
        public List<string> LaserOrder = new List<string>();
        public List<string> Problems = new List<string>();
        public int Files, FilesRead, FilesSkipped, Manifests, ManifestErrors, ShowlightKeys;
        // keys already in the table (update mode): a file whose every song key is in here is not read past its list
        public HashSet<string> Known;
    }

    public sealed class Row
    {
        public string Key, SongKey, Grade, L2, L4, L6, Src, Artist, Song, Pack;
        public double Tempo, Density, Drive;
        public bool Acoustic;
    }

    public static class Scanner
    {
        static readonly Regex ManifestRx = new Regex(@"^manifests/[^/]+/[^/]+\.json$", RegexOptions.IgnoreCase);
        static readonly Regex VocalsRx = new Regex("_vocals", RegexOptions.IgnoreCase);
        static readonly Regex ShowRx = new Regex(@"^songs/arr/(.+)_showlights\.xml$", RegexOptions.IgnoreCase);

        // the order NTFS lists names in (what the personal tools' glob saw)
        public static int NtfsCompare(string a, string b) { return string.CompareOrdinal(a.ToUpperInvariant(), b.ToUpperInvariant()); }

        sealed class NtfsComparer : IComparer<string> { public int Compare(string a, string b) { return NtfsCompare(a, b); } }

        // one song file; a problem is noted and the file's other songs still count
        public static void ScanFile(string path, ScanResult res)
        {
            res.Files++;
            Psarc p;
            try { p = new Psarc(path); }
            catch (Exception ex) { res.Problems.Add(path + "\t\tunreadable archive: " + ex.Message); return; }
            using (p)
            {
                res.FilesRead++;
                string pack = Path.GetFileNameWithoutExtension(path);
                var named = p.Entries.Where(e => !string.IsNullOrEmpty(e.Name)).ToList();
                var mf = named.Where(e => ManifestRx.IsMatch(e.Name) && !VocalsRx.IsMatch(e.Name)).ToList();
                mf.Sort((a, b) => NtfsCompare(a.Name, b.Name));
                if (res.Known != null)
                {
                    var fileKeys = new List<string>();
                    foreach (var e in mf)
                    {
                        string b = e.Name.Substring(e.Name.LastIndexOf('/') + 1);
                        string k = b.Substring(0, b.Length - 5).ToLowerInvariant();
                        int us = k.LastIndexOf('_');
                        fileKeys.Add(us >= 0 ? k.Substring(0, us) : k);
                    }
                    foreach (var e in named) { var m = ShowRx.Match(e.Name); if (m.Success) fileKeys.Add(m.Groups[1].Value.ToLowerInvariant()); }
                    if (fileKeys.All(k => k.Length == 0 || res.Known.Contains(k))) { res.FilesSkipped++; return; }
                }
                foreach (var e in mf)
                {
                    try { Grades.AddManifest(e.Name, p.Read(e), pack, res.Songs, res.Bass, res.Order, res.BassOrder); res.Manifests++; }
                    catch (Exception ex) { res.ManifestErrors++; res.Problems.Add(path + "\t" + e.Name + "\tmanifest skipped: " + ex.Message); }
                }
                var keys = new List<string>();
                foreach (var e in named) { var m = ShowRx.Match(e.Name); if (m.Success) keys.Add(m.Groups[1].Value); }
                var cmp = new NtfsComparer();
                foreach (var k in keys)
                {
                    res.ShowlightKeys++;
                    string lk = k.ToLowerInvariant();
                    var xrx = new Regex("^songs/arr/" + Regex.Escape(k) + "_(.+)\\.xml$", RegexOptions.IgnoreCase);
                    var srx = new Regex("^songs/bin/generic/" + Regex.Escape(k) + "_(.+)\\.sng$", RegexOptions.IgnoreCase);
                    var xs = named.Where(e => { var m = xrx.Match(e.Name); return m.Success && !Regex.IsMatch(m.Groups[1].Value, "^(showlights|j?vocals)$", RegexOptions.IgnoreCase); })
                                  .OrderBy(e => Path.GetFileName(e.Name), cmp).ToList();
                    var ss = named.Where(e => { var m = srx.Match(e.Name); return m.Success && !Regex.IsMatch(m.Groups[1].Value, "^j?vocals$", RegexOptions.IgnoreCase); })
                                  .OrderBy(e => Path.GetFileName(e.Name), cmp).ToList();
                    double?[] steps = null;
                    string src = null, err = null;
                    if (xs.Count > 0)
                    {
                        try { steps = Lasers.Steps(xs.Select(e => Chart.FromXml(p.Read(e))).ToList()); src = "xml"; }
                        catch (Exception ex) { err = "xml: " + ex.Message; }
                    }
                    if (steps == null && ss.Count > 0)
                    {   // the charts that decrypt and parse (song_lights_update.ps1 drops a failing one the same way)
                        var charts = new List<Chart>();
                        string serr = null;
                        foreach (var e in ss) { try { charts.Add(SngFile.Parse(SngFile.Decrypt(p.Read(e)))); } catch (Exception ex) { serr = ex.Message; } }
                        if (charts.Count > 0)
                        {
                            try { steps = Lasers.Steps(charts); src = "sng"; }
                            catch (Exception ex) { err = (err == null ? "" : err + "; ") + "sng: " + ex.Message; }
                        }
                        else err = (err == null ? "" : err + "; ") + "sng: " + (serr ?? "none");
                    }
                    if (steps == null && err == null) err = "no arrangement";
                    if (!res.LaserOrder.Contains(lk)) res.LaserOrder.Add(lk);
                    if (steps != null) { res.Lasers[lk] = steps; res.LaserSource[lk] = src; }
                    else
                    {
                        if (!res.Lasers.ContainsKey(lk)) res.LaserSource[lk] = err;
                        res.Problems.Add(path + "\t" + k + "\tlaser steps not made: " + err);
                    }
                }
            }
        }

        // the rows song_energy.py + song_tables_update.py (tables) write: grade from the manifests, laser steps from
        // the charts; laser_2 = 0 and the others blank where a song has none (the crowd DLL's own laser rule)
        public static List<Row> Rows(ScanResult res, out int noTempo)
        {
            noTempo = 0;
            var rows = new Dictionary<string, Row>();
            var all = new List<SongRec>();
            foreach (var k in res.Order) all.Add(res.Songs[k]);
            foreach (var k in res.BassOrder) if (!res.Songs.ContainsKey(k)) all.Add(res.Bass[k]);
            foreach (var s in all)
            {
                double t, d, dr; bool ac;
                int g = Grades.Grade(s, out t, out d, out dr, out ac);
                if (g == 0) { noTempo++; continue; }
                rows[s.Key] = new Row { Key = s.Key, SongKey = s.SongKey.ToLowerInvariant(), Grade = g.ToString(CultureInfo.InvariantCulture), L2 = "0.000", L4 = "", L6 = "",
                                        Src = "default", Artist = s.Artist, Song = s.Song, Pack = s.Pack, Tempo = t, Density = d, Drive = dr, Acoustic = ac };
            }
            foreach (var lk in res.LaserOrder)
            {
                double?[] st;
                if (!res.Lasers.TryGetValue(lk, out st)) continue;
                Row r;
                if (!rows.TryGetValue(lk, out r)) { r = new Row { Key = lk, SongKey = lk, Grade = "2", Pack = "" }; rows[lk] = r; }
                r.L2 = st[0].HasValue ? Num.Fmt3(st[0].Value) : "";
                r.L4 = st[1].HasValue ? Num.Fmt3(st[1].Value) : "";
                r.L6 = st[2].HasValue ? Num.Fmt3(st[2].Value) : "";
                r.Src = res.LaserSource[lk];
            }
            var list = rows.Values.ToList();
            list.Sort((a, b) => string.CompareOrdinal(a.Key, b.Key));
            return list;
        }
    }
}
