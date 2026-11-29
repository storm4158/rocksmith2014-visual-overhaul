// Song grade table core (VENUE_PLAN.md section 9, distribution version 2026-11-29). C# 5 for the compiler that comes
// with .NET Framework 4.x (Windows PowerShell 5.1 Add-Type); no other library. Reads song files only, never writes them.
//   Psarc     the RS2014 archive: header, table of contents (AES-256-CFB, the format's published key), zlib blocks
//   Sng       the arrangement's binary chart (AES-256-CTR, the PC key, then zlib): beats, sections, note times
//   Grades    the automatic grade of tools/song_energy.py (manifest json)
//   Lasers    the laser steps of tools/song_lights_gen.py (opt1: laser_2 = first beat, laser_6 = first chorus)
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Xml;

namespace RsSongTable
{
    public sealed class PsarcEntry
    {
        public string Name;
        public int ZIndex;
        public long Length;
        public long Offset;
    }

    public sealed class Psarc : IDisposable
    {
        static readonly byte[] TocKey = Hex("C53DB23870A1A2F71CAE64061FDD0E1157309DC85204D4C5BFDF25090DF2572C");
        readonly FileStream fs;
        readonly uint blockSize;
        readonly uint[] zlens;
        public readonly List<PsarcEntry> Entries = new List<PsarcEntry>();

        public static byte[] Hex(string h)
        {
            var b = new byte[h.Length / 2];
            for (int i = 0; i < b.Length; i++) b[i] = Convert.ToByte(h.Substring(i * 2, 2), 16);
            return b;
        }

        static uint BE(byte[] b, int o, int n)
        {
            uint v = 0;
            for (int i = 0; i < n; i++) v = (v << 8) | b[o + i];
            return v;
        }

        static long BE40(byte[] b, int o)
        {
            long v = 0;
            for (int i = 0; i < 5; i++) v = (v << 8) | b[o + i];
            return v;
        }

        internal static ICryptoTransform Ecb(byte[] key)
        {
            var aes = new AesManaged();
            aes.Mode = CipherMode.ECB; aes.Padding = PaddingMode.None; aes.Key = key;
            return aes.CreateEncryptor();
        }

        public Psarc(string path)
        {
            fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
            try
            {
                var h = ReadExact(32);
                if (h[0] != 'P' || h[1] != 'S' || h[2] != 'A' || h[3] != 'R') throw new InvalidDataException("not a PSARC");
                uint tocLen = BE(h, 12, 4), entSize = BE(h, 16, 4), count = BE(h, 20, 4), flags = BE(h, 28, 4);
                blockSize = BE(h, 24, 4);
                if (tocLen < 32 || tocLen > 64u * 1024 * 1024 || entSize < 30 || count == 0) throw new InvalidDataException("bad PSARC header");
                var toc = ReadExact((int)tocLen - 32);
                if ((flags & 4) != 0)
                {   // AES-256-CFB-128, zero IV
                    var enc = Ecb(TocKey);
                    var prev = new byte[16]; var ks = new byte[16];
                    for (int o = 0; o < toc.Length; o += 16)
                    {
                        enc.TransformBlock(prev, 0, 16, ks, 0);
                        int n = Math.Min(16, toc.Length - o);
                        var c = new byte[16];
                        Buffer.BlockCopy(toc, o, c, 0, n);
                        for (int i = 0; i < n; i++) toc[o + i] ^= ks[i];
                        prev = c;
                    }
                }
                if ((long)count * entSize > toc.Length) throw new InvalidDataException("bad PSARC table");
                for (int i = 0; i < count; i++)
                {
                    int o = (int)(i * entSize);
                    Entries.Add(new PsarcEntry { ZIndex = (int)BE(toc, o + 16, 4), Length = BE40(toc, o + 20), Offset = BE40(toc, o + 25) });
                }
                int zb = blockSize <= 0x10000 ? 2 : blockSize <= 0x1000000 ? 3 : 4;
                int zstart = (int)(count * entSize);
                zlens = new uint[(toc.Length - zstart) / zb];
                for (int i = 0; i < zlens.Length; i++) zlens[i] = BE(toc, zstart + i * zb, zb);
                var names = Encoding.UTF8.GetString(Read(Entries[0])).Split('\n');
                Entries[0].Name = "";
                for (int i = 1; i < Entries.Count && i - 1 < names.Length; i++) Entries[i].Name = names[i - 1].Replace('\\', '/').TrimEnd('\r');
            }
            catch { fs.Dispose(); throw; }
        }

        byte[] ReadExact(int n)
        {
            var b = new byte[n];
            int got = 0;
            while (got < n) { int r = fs.Read(b, got, n - got); if (r <= 0) throw new EndOfStreamException("PSARC cut short"); got += r; }
            return b;
        }

        public byte[] Read(PsarcEntry e)
        {
            if (e.Length > int.MaxValue / 2) throw new InvalidDataException("member too large");
            var outb = new byte[e.Length];
            long done = 0;
            int z = e.ZIndex;
            fs.Position = e.Offset;
            while (done < e.Length)
            {
                if (z >= zlens.Length) throw new InvalidDataException("block index out of range");
                uint zl = zlens[z++];
                long want = Math.Min(blockSize, e.Length - done);
                if (zl == 0)
                {   // a full block stored as it is
                    var raw = ReadExact((int)blockSize);
                    Buffer.BlockCopy(raw, 0, outb, (int)done, (int)want);
                    done += want;
                    continue;
                }
                var blk = ReadExact((int)zl);
                if (zl < want && blk.Length > 2 && blk[0] == 0x78)
                {
                    int n = Inflate(blk, 2, outb, (int)done, (int)want);
                    if (n == want) { done += n; continue; }
                }
                // stored block (same size as its data)
                int m = (int)Math.Min(zl, want);
                Buffer.BlockCopy(blk, 0, outb, (int)done, m);
                done += m;
            }
            return outb;
        }

        internal static int Inflate(byte[] src, int off, byte[] dst, int dstOff, int want)
        {
            try
            {
                using (var ds = new DeflateStream(new MemoryStream(src, off, src.Length - off), CompressionMode.Decompress))
                {
                    int got = 0;
                    while (got < want) { int r = ds.Read(dst, dstOff + got, want - got); if (r <= 0) break; got += r; }
                    return got;
                }
            }
            catch (InvalidDataException) { return -1; }
        }

        public void Dispose() { fs.Dispose(); }
    }

    public static class SngFile
    {
        public static byte[] PcKey = Psarc.Hex("CB648DF3D12A16BF71701414E69619EC171CCA5D2A142E3E59DE7ADDA18A3A30");

        // magic 0x4A, flags, IV (16), AES-256-CTR payload: uint32 plain length, zlib data (the tail signature is ignored)
        public static byte[] Decrypt(byte[] sng)
        {
            if (sng.Length < 32 || BitConverter.ToUInt32(sng, 0) != 0x4A) throw new InvalidDataException("not an SNG");
            var ctr = new byte[16];
            Buffer.BlockCopy(sng, 8, ctr, 0, 16);
            var enc = Psarc.Ecb(PcKey);
            var plain = new byte[sng.Length - 24];
            var ks = new byte[16];
            for (int o = 0; o < plain.Length; o += 16)
            {
                enc.TransformBlock(ctr, 0, 16, ks, 0);
                int n = Math.Min(16, plain.Length - o);
                for (int i = 0; i < n; i++) plain[o + i] = (byte)(sng[24 + o + i] ^ ks[i]);
                for (int j = 15; j >= 0; j--) { if (++ctr[j] != 0) break; }
            }
            int len = BitConverter.ToInt32(plain, 0);
            if (len <= 0 || len > 256 * 1024 * 1024 || plain[4] != 0x78) throw new InvalidDataException("SNG did not decrypt (other platform?)");
            var outb = new byte[len];
            if (Psarc.Inflate(plain, 6, outb, 0, len) != len) throw new InvalidDataException("SNG data cut short");
            return outb;
        }

        // The parts of the decrypted chart the laser steps need (what the toolkit's sng -> xml step would put in the
        // arrangement xml): beats (time, measure start), sections (name, start), every note / chord time of every level.
        public static Chart Parse(byte[] d)
        {
            var r = new BinaryReader(new MemoryStream(d));
            var c = new Chart();
            int n = Count(r, d, 16);
            for (int i = 0; i < n; i++)
            {
                float t = r.ReadSingle(); short measure = r.ReadInt16(); r.ReadInt16(); r.ReadInt32(); int mask = r.ReadInt32();
                c.Beats.Add(new Beat { Time = Num.F(t), Measure = (mask & 1) != 0 });
            }
            Skip(r, d, 44);            // phrases
            Skip(r, d, 72);            // chord templates
            Skip(r, d, 2376);          // chord notes
            int vocals = Count(r, d, 60); r.BaseStream.Position += 60L * vocals;
            if (vocals > 0) { Skip(r, d, 32); Skip(r, d, 144); Skip(r, d, 44); }
            Skip(r, d, 24);            // phrase iterations
            Skip(r, d, 16);            // phrase extra info
            n = Count(r, d, 8);        // linked difficulties
            for (int i = 0; i < n; i++) { r.ReadInt32(); int k = r.ReadInt32(); Need(r, d, 4L * k); r.BaseStream.Position += 4L * k; }
            Skip(r, d, 260);           // actions
            Skip(r, d, 260);           // events
            Skip(r, d, 8);             // tones
            Skip(r, d, 8);             // dna
            n = Count(r, d, 88);
            for (int i = 0; i < n; i++)
            {
                var name = Text(r.ReadBytes(32)); r.ReadInt32(); float st = r.ReadSingle();
                r.BaseStream.Position += 4 + 4 + 4 + 36;
                c.Sections.Add(new Section { Name = name, Start = Num.F(st) });
            }
            int levels = Count(r, d, 4);
            for (int l = 0; l < levels; l++)
            {
                r.ReadInt32();           // difficulty
                Skip(r, d, 28);          // anchors
                Skip(r, d, 12);          // anchor extensions
                Skip(r, d, 20);          // fingerprints 1
                Skip(r, d, 20);          // fingerprints 2
                int notes = Count(r, d, 67);
                for (int i = 0; i < notes; i++)
                {
                    r.BaseStream.Position += 12; float t = r.ReadSingle();
                    r.BaseStream.Position += 63 - 16;
                    int bends = Count(r, d, 12); r.BaseStream.Position += 12L * bends;
                    c.NoteTimes.Add(Num.F(t));
                }
                int k = Count(r, d, 4); r.BaseStream.Position += 4L * k;
                k = Count(r, d, 4); r.BaseStream.Position += 4L * k;
                k = Count(r, d, 4); r.BaseStream.Position += 4L * k;
            }
            r.BaseStream.Position += 8 * 4 + 4 + 4 + 1 + 32 + 2;   // metadata up to the song length
            Need(r, d, 4);
            c.Length = Num.F(r.ReadSingle());
            return c;
        }

        static int Count(BinaryReader r, byte[] d, int size)
        {
            Need(r, d, 4);
            int n = r.ReadInt32();
            if (n < 0 || (long)n * size > d.Length - r.BaseStream.Position) throw new InvalidDataException("SNG layout not understood");
            return n;
        }

        static void Skip(BinaryReader r, byte[] d, int size) { int n = Count(r, d, size); r.BaseStream.Position += (long)n * size; }
        static void Need(BinaryReader r, byte[] d, long n) { if (r.BaseStream.Position + n > d.Length) throw new InvalidDataException("SNG layout not understood"); }
        static string Text(byte[] b) { int n = Array.IndexOf(b, (byte)0); return Encoding.UTF8.GetString(b, 0, n < 0 ? b.Length : n); }
    }

    public struct Beat { public double Time; public bool Measure; }
    public struct Section { public string Name; public double Start; }

    public sealed class Chart
    {
        public List<Beat> Beats = new List<Beat>();
        public List<Section> Sections = new List<Section>();
        public List<double> NoteTimes = new List<double>();
        public double Length;

        // An arrangement xml (CDLC keep theirs in songs/arr): ebeats, sections, notes and chords of every level.
        public static Chart FromXml(byte[] xml)
        {
            var doc = new XmlDocument();
            doc.XmlResolver = null;
            using (var ms = new MemoryStream(xml))
            using (var xr = XmlReader.Create(ms, new XmlReaderSettings { DtdProcessing = DtdProcessing.Ignore, XmlResolver = null }))
                doc.Load(xr);
            var root = doc.DocumentElement;
            var c = new Chart();
            var sl = Child(root, "songLength");
            c.Length = sl != null && sl.InnerText.Trim().Length > 0 ? Num.P(sl.InnerText) : 0.0;
            var eb = Child(root, "ebeats");
            if (eb == null) throw new InvalidDataException("arrangement xml without ebeats");
            foreach (XmlNode b in eb.ChildNodes)
            {
                if (b.NodeType != XmlNodeType.Element) continue;
                var m = ((XmlElement)b).GetAttribute("measure");
                c.Beats.Add(new Beat { Time = Num.P(((XmlElement)b).GetAttribute("time")), Measure = m != "-1" });
            }
            var secs = Child(root, "sections");
            if (secs != null)
                foreach (XmlNode s in secs.ChildNodes)
                    if (s.NodeType == XmlNodeType.Element)
                        c.Sections.Add(new Section { Name = ((XmlElement)s).GetAttribute("name"), Start = Num.P(((XmlElement)s).GetAttribute("startTime")) });
            var lv = Child(root, "levels");
            if (lv != null)
                foreach (XmlNode level in lv.ChildNodes)
                {
                    if (level.NodeType != XmlNodeType.Element) continue;
                    foreach (var tag in new[] { "notes", "chords" })
                    {
                        var list = Child(level, tag);
                        if (list == null) continue;
                        foreach (XmlNode n in list.ChildNodes)
                            if (n.NodeType == XmlNodeType.Element) c.NoteTimes.Add(Num.P(((XmlElement)n).GetAttribute("time")));
                    }
                }
            return c;
        }

        static XmlNode Child(XmlNode p, string name)
        {
            foreach (XmlNode n in p.ChildNodes) if (n.NodeType == XmlNodeType.Element && n.Name == name) return n;
            return null;
        }
    }

    public static class Num
    {
        // a float32 as the toolkit's xml writes it (shortest round trip text), read back as a double like Python float()
        public static double F(float f) { return double.Parse(f.ToString("R", CultureInfo.InvariantCulture), CultureInfo.InvariantCulture); }
        public static double P(string s) { return double.Parse(s.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture); }

        // Python f'{x:.3f}': the exact binary value rounded half to even (the .NET formatter rounds a 15-digit copy)
        public static string Fmt3(double x)
        {
            if (double.IsNaN(x) || double.IsInfinity(x)) throw new ArgumentException("not a number");
            bool neg = x < 0; if (neg) x = -x;
            long bits = BitConverter.DoubleToInt64Bits(x);
            int exp = (int)((bits >> 52) & 0x7FF);
            long man = bits & 0xFFFFFFFFFFFFFL;
            if (exp == 0) exp = 1; else man |= 1L << 52;
            exp -= 1075;                                   // x = man * 2^exp
            System.Numerics.BigInteger num = new System.Numerics.BigInteger(man) * 1000, q;
            if (exp >= 0) q = num << exp;
            else
            {
                var den = System.Numerics.BigInteger.One << (-exp);
                System.Numerics.BigInteger rem;
                q = System.Numerics.BigInteger.DivRem(num, den, out rem);
                int cmp = (rem * 2).CompareTo(den);
                if (cmp > 0 || (cmp == 0 && !q.IsEven)) q += 1;
            }
            var s = q.ToString().PadLeft(4, '0');
            var txt = s.Substring(0, s.Length - 3) + "." + s.Substring(s.Length - 3);
            return (neg && !q.IsZero ? "-" : "") + txt;
        }
    }

    // tools/song_lights_gen.py: load (several arrangements), classes, laser_steps with STEPS = 'opt1'
    public static class Lasers
    {
        static readonly HashSet<string> High = new HashSet<string> { "chorus", "solo", "breakdown", "hook", "postchorus", "modchorus", "tapping" };
        static readonly HashSet<string> Mid = new HashSet<string> { "riff", "bridge", "prechorus", "buildup", "melody", "interlude", "variation", "transition", "outro", "vamp" };
        static readonly Regex TrailDigits = new Regex(@"\d+$");

        public static string Norm(string name) { return TrailDigits.Replace(name.Trim().ToLowerInvariant(), "").Trim(); }

        // laser_2, laser_4, laser_6 (null = blank) of one song from its arrangements in file name order
        public static double?[] Steps(IList<Chart> arrs)
        {
            List<Beat> beats = null;
            var sections = new List<KeyValuePair<string, double>>();
            var notes = new SortedSet<double>();
            foreach (var a in arrs)
            {
                if (beats == null || a.Beats.Count > beats.Count) beats = a.Beats;
                if (a.Sections.Count > sections.Count) sections = a.Sections.Select(s => new KeyValuePair<string, double>(Norm(s.Name), s.Start)).ToList();
                foreach (var t in a.NoteTimes) notes.Add(t);
            }
            if (beats == null || beats.Count == 0) throw new InvalidDataException("no beats");
            var cls = Classes(beats, sections, notes.ToList());
            double? firstChorus = null, firstHigh = null;
            string prev = null;
            for (int i = 0; i < beats.Count; i++)
            {
                string key = cls[i].Key + "|" + cls[i].Value;
                if (key == prev) continue;
                prev = key;
                if (firstChorus == null && cls[i].Value == "chorus") firstChorus = beats[i].Time;
                if (firstHigh == null && cls[i].Key == "high") firstHigh = beats[i].Time;
            }
            return new double?[] { beats[0].Time, null, firstChorus ?? firstHigh };
        }

        // (class, name) per beat, constant over each measure
        static List<KeyValuePair<string, string>> Classes(List<Beat> beats, List<KeyValuePair<string, double>> sections, List<double> notes)
        {
            var named = new HashSet<string>(sections.Select(s => s.Key).Where(n => n != "noguitar" && n != ""));
            var outl = new List<KeyValuePair<string, string>>();
            if (named.Count >= 3)
            {
                foreach (var b in beats)
                {
                    string name = "intro";
                    for (int i = sections.Count - 1; i >= 0; i--) if (sections[i].Value <= b.Time + 0.05) { name = sections[i].Key; break; }
                    string c = High.Contains(name) ? "high" : Mid.Contains(name) ? "mid" : "low";
                    outl.Add(new KeyValuePair<string, string>(c, name));
                }
            }
            else
            {
                var starts = new List<int>();
                for (int i = 0; i < beats.Count; i++) if (beats[i].Measure) starts.Add(i);
                if (starts.Count == 0) starts.Add(0);
                var blocks = new List<int[]>();
                for (int k = 0; k < starts.Count; k += 8) blocks.Add(new[] { starts[k], k + 8 < starts.Count ? starts[k + 8] : beats.Count });
                var dens = new List<double>();
                foreach (var bl in blocks)
                {
                    int a = bl[0], b = bl[1];
                    double t0 = beats[a].Time, t1 = b - 1 > a ? beats[b - 1].Time : beats[a].Time + 1;
                    int cnt = 0; foreach (var t in notes) if (t0 <= t && t < t1) cnt++;
                    dens.Add(cnt / Math.Max(t1 - t0, 1e-3));
                }
                var order = dens.OrderBy(x => x).ToList();
                double hi = order.Count > 0 ? order[(int)(order.Count * 2.0 / 3)] : 0, lo = order.Count > 0 ? order[(int)(order.Count / 3.0)] : 0;
                for (int j = 0; j < blocks.Count; j++)
                {
                    double d = dens[j];
                    string c = d >= hi && d > 0 ? "high" : d >= lo && d > 0 ? "mid" : "low";
                    for (int i = blocks[j][0]; i < blocks[j][1]; i++) outl.Add(new KeyValuePair<string, string>(c, "block"));
                }
                // song_lights_gen.py fails on a song whose first beat is not a measure start here (the class list is
                // shorter than the beats); the song gets the default steps instead
                if (outl.Count != beats.Count) throw new InvalidDataException("first beat is not a measure start");
            }
            var cur = outl.Count > 0 ? outl[0] : new KeyValuePair<string, string>("low", "intro");
            for (int i = 0; i < beats.Count; i++)
            {
                if (beats[i].Measure || i == 0) cur = outl[i];
                outl[i] = cur;
            }
            return outl;
        }
    }

    // One song's manifest values for tools/song_energy.py (load)
    public sealed class SongRec
    {
        public string Key, SongKey, Pack, Artist, Song;
        public List<double> Tempo = new List<double>(), Density = new List<double>();
        public List<string> ToneOrder = new List<string>();
        public Dictionary<string, bool[]> Tones = new Dictionary<string, bool[]>();
        public bool Heavy, Finger;
    }

    public static class Grades
    {
        public const double CalmNps = 1.5, BandNps = 2.5, BandBpm = 95;
        static readonly Regex DrivePedal = new Regex("Drive|Distortion|Fuzz|Fuzzle|Muff|Buzz|Boost|Screamer|Swole|Metal|Grind", RegexOptions.IgnoreCase);

        // Python truthiness of a json value
        public static bool Truthy(object v)
        {
            if (v == null) return false;
            if (v is bool) return (bool)v;
            if (v is string) return ((string)v).Length > 0;
            if (v is int || v is long || v is decimal || v is double) return Convert.ToDouble(v, CultureInfo.InvariantCulture) != 0;
            if (v is IDictionary<string, object>) return ((IDictionary<string, object>)v).Count > 0;
            if (v is object[]) return ((object[])v).Length > 0;
            if (v is System.Collections.ICollection) return ((System.Collections.ICollection)v).Count > 0;
            return true;
        }

        public static double Dbl(object v)
        {
            if (v is string) return double.Parse((string)v, NumberStyles.Float, CultureInfo.InvariantCulture);
            if (v is decimal) return double.Parse(((decimal)v).ToString(CultureInfo.InvariantCulture), CultureInfo.InvariantCulture);
            return Convert.ToDouble(v, CultureInfo.InvariantCulture);
        }

        static object Get(IDictionary<string, object> d, string k) { object v; return d != null && d.TryGetValue(k, out v) ? v : null; }
        static string Str(object v) { return v == null ? "" : Convert.ToString(v, CultureInfo.InvariantCulture); }

        static IEnumerable<IDictionary<string, object>> Gear(IDictionary<string, object> tone)
        {
            var gl = Get(tone, "GearList") as IDictionary<string, object>;
            if (gl == null) yield break;
            foreach (var g in gl.Values) { var gd = g as IDictionary<string, object>; if (gd != null && gd.Count > 0) yield return gd; }
        }

        static bool Driven(IDictionary<string, object> tone)
        {
            foreach (var g in Gear(tone))
            {
                if (Str(Get(g, "Type")) == "Amps")
                {
                    var kv = Get(g, "KnobValues") as IDictionary<string, object>;
                    if (kv != null) foreach (var p in kv) if (p.Key.EndsWith("_Gain", StringComparison.Ordinal) && Dbl(p.Value) >= 50) return true;
                }
                var key = Str(Get(g, "Key"));
                if (Str(Get(g, "Type")) == "Pedals" && DrivePedal.IsMatch(key) && !key.StartsWith("Bass_", StringComparison.Ordinal)) return true;
            }
            return false;
        }

        static bool Acoustic(IDictionary<string, object> tone)
        {
            foreach (var g in Gear(tone)) if (Str(Get(g, "Key")).Contains("Acoustic")) return true;
            return false;
        }

        // one manifest file (member name <...>/<key>_<arrangement>.json) into the songs / bass dictionaries
        public static void AddManifest(string memberName, byte[] json, string pack, Dictionary<string, SongRec> songs, Dictionary<string, SongRec> bass, List<string> order, List<string> bassOrder)
        {
            if (json.Length >= 3 && json[0] == 0xEF && json[1] == 0xBB && json[2] == 0xBF) throw new InvalidDataException("json with a BOM (skipped like song_energy.py)");
            var ser = new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 1000 };
            var d = ser.DeserializeObject(Encoding.UTF8.GetString(json)) as IDictionary<string, object>;
            if (d == null) return;
            var entries = Get(d, "Entries") as IDictionary<string, object>;
            if (entries == null) return;
            string baseName = memberName.Substring(memberName.LastIndexOf('/') + 1);
            string key = baseName.Substring(0, baseName.Length - 5).ToLowerInvariant();
            int us = key.LastIndexOf('_');
            if (us >= 0) key = key.Substring(0, us);
            if (key.Length == 0) return;
            foreach (var ev in entries.Values)
            {
                var a = Get(ev as IDictionary<string, object>, "Attributes") as IDictionary<string, object> ?? new Dictionary<string, object>();
                var ap = Get(a, "ArrangementProperties") as IDictionary<string, object> ?? new Dictionary<string, object>();
                object at = Get(a, "ArrangementType");
                bool isBass = (at != null && !(at is bool) && !(at is string) && Dbl(at) == 3) || Truthy(Get(ap, "pathBass")) || Str(Get(a, "ArrangementName")).Contains("Bass");
                var dict = isBass ? bass : songs;
                SongRec s;
                if (!dict.TryGetValue(key, out s))
                {
                    s = new SongRec { Key = key, SongKey = Truthy(Get(a, "SongKey")) ? Str(Get(a, "SongKey")) : "", Pack = pack, Artist = Str(Get(a, "ArtistName")), Song = Str(Get(a, "SongName")) };
                    dict[key] = s; (isBass ? bassOrder : order).Add(key);
                }
                if (Truthy(Get(a, "SongAverageTempo"))) s.Tempo.Add(Dbl(Get(a, "SongAverageTempo")));
                if (Truthy(Get(a, "SongLength")))
                {
                    object nh = Get(a, "NotesHard");
                    s.Density.Add((Truthy(nh) ? Dbl(nh) : 0.0) / Dbl(Get(a, "SongLength")));
                }
                var tones = Get(a, "Tones") as object[];
                if (tones != null)
                    foreach (var to in tones)
                    {
                        var t = to as IDictionary<string, object> ?? new Dictionary<string, object>();
                        string name = Truthy(Get(t, "Name")) ? Str(Get(t, "Name")) : Truthy(Get(t, "Key")) ? Str(Get(t, "Key")) : s.Tones.Count.ToString(CultureInfo.InvariantCulture);
                        if (!s.Tones.ContainsKey(name)) s.ToneOrder.Add(name);
                        s.Tones[name] = new[] { Driven(t), Acoustic(t) };
                    }
                s.Heavy |= Truthy(Get(ap, "palmMutes")) || Truthy(Get(ap, "powerChords")) || Truthy(Get(ap, "dropDPower"));
                s.Finger |= Truthy(Get(ap, "fingerPicking")) || Truthy(Get(ap, "twoFingerPicking"));
            }
        }

        public static double Median(List<double> v)
        {
            var o = v.OrderBy(x => x).ToList();
            int n = o.Count;
            return n % 2 == 1 ? o[n / 2] : (o[n / 2 - 1] + o[n / 2]) / 2.0;
        }

        // 0 = no tempo or notes in the manifests (song_energy.py leaves such a song out of the table)
        public static int Grade(SongRec s, out double tempo, out double density, out double drive, out bool acoustic)
        {
            tempo = density = drive = 0; acoustic = false;
            if (s.Tempo.Count == 0 || s.Density.Count == 0) return 0;
            tempo = Median(s.Tempo);
            density = s.Density.Max();
            int n = s.Tones.Count, dn = s.Tones.Values.Count(t => t[0]), an = s.Tones.Values.Count(t => t[1]);
            double share = n > 0 ? (double)dn / n : 0.0;
            drive = 0.6 * (share > 0 ? 1 : 0) + 0.4 * share;
            acoustic = (n > 0 && (double)an / n >= 0.5) || (s.Finger && drive == 0);
            bool driven = drive > 0;
            if (acoustic || density < CalmNps || (!driven && density < 3)) return 1;
            if (driven && density >= BandNps && tempo >= BandBpm) return 3;
            return 2;
        }
    }
}
