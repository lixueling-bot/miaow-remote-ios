// 二维码：设置页“手机 / 平板遥控”那一行显示，手机 App 一扫就连上，不用手填地址。
// 自己写的最小编码器（不引第三方库）：只做字节模式、纠错等级 M、版本 1～10（最多 213 字节），够放几个地址 + 电脑名。
// 内容格式（App 那边 QRLink.swift 认）：miaow://connect?a=192.168.1.124:47880,10.0.0.5:47880&h=电脑名
//   a = 这台电脑所有局域网地址:端口（逗号隔开），h = 电脑名（App 用它认“还是原来那台”）
// 用 iPhone 自带相机扫也行：会提示“在 MIAOW 中打开”。
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ShuBo
{
    static class QrCode
    {
        /// 遥控二维码的内容；遥控没在听（Port == 0）或者一个局域网地址都没有时返回 null
        public static string RemoteLink()
        {
            if (RemoteApi.Port == 0) return null;
            var hosts = RemoteApi.Urls()
                .Select(u => { try { var x = new Uri(u); return x.Host + ":" + x.Port; } catch { return null; } })
                .Where(s => s != null).Distinct().ToList();
            if (hosts.Count == 0) return null;
            return "miaow://connect?a=" + string.Join(",", hosts) + "&h=" + Uri.EscapeDataString(Environment.MachineName);
        }

        /// 遥控二维码图片（黑块白底，四周留白 4 格）；没有内容时返回 null
        public static BitmapSource RemoteImage(int scale = 6)
        {
            var s = RemoteLink();
            return s == null ? null : Image(s, scale);
        }

        public static BitmapSource Image(string text, int scale = 6, int quiet = 4)
        {
            var m = Encode(text);
            int n = m.GetLength(0), w = (n + quiet * 2) * scale;
            var px = new byte[w * w];
            for (int i = 0; i < px.Length; i++) px[i] = 255;
            for (int y = 0; y < n; y++)
                for (int x = 0; x < n; x++)
                    if (m[y, x])
                        for (int dy = 0; dy < scale; dy++)
                            for (int dx = 0; dx < scale; dx++)
                                px[((y + quiet) * scale + dy) * w + (x + quiet) * scale + dx] = 0;
            var bmp = BitmapSource.Create(w, w, 96, 96, PixelFormats.Gray8, null, px, w);
            bmp.Freeze();
            return bmp;
        }

        // ---------- 编码 ----------
        static readonly int[] EcPerBlock = { 0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26 };   // 纠错等级 M
        static readonly int[] NumBlocks = { 0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5 };

        static int RawModules(int v)
        {
            int r = (16 * v + 128) * v + 64;
            if (v >= 2)
            {
                int k = v / 7 + 2;
                r -= (25 * k - 10) * k - 55;
                if (v >= 7) r -= 36;
            }
            return r;
        }
        static int DataCodewords(int v) { return RawModules(v) / 8 - EcPerBlock[v] * NumBlocks[v]; }

        static int GfMul(int x, int y)
        {
            int z = 0;
            for (int i = 7; i >= 0; i--)
            {
                z = ((z << 1) ^ ((z >> 7) * 0x11D)) & 0xFF;
                z ^= ((y >> i) & 1) * x;
            }
            return z;
        }

        static int[] RsDivisor(int deg)
        {
            var res = new int[deg];
            res[deg - 1] = 1;
            int root = 1;
            for (int i = 0; i < deg; i++)
            {
                for (int j = 0; j < deg; j++)
                {
                    res[j] = GfMul(res[j], root);
                    if (j + 1 < deg) res[j] ^= res[j + 1];
                }
                root = GfMul(root, 2);
            }
            return res;
        }

        static int[] RsRemainder(List<int> data, int[] div)
        {
            var res = new int[div.Length];
            foreach (int b in data)
            {
                int f = b ^ res[0];
                Array.Copy(res, 1, res, 0, res.Length - 1);
                res[res.Length - 1] = 0;
                for (int i = 0; i < res.Length; i++) res[i] ^= GfMul(div[i], f);
            }
            return res;
        }

        public static bool[,] Encode(string text)
        {
            byte[] data = Encoding.UTF8.GetBytes(text);
            int v = 1, cc = 8;
            for (; v <= 10; v++)
            {
                cc = v < 10 ? 8 : 16;
                if (4 + cc + 8 * data.Length <= DataCodewords(v) * 8) break;
            }
            if (v > 10) throw new ArgumentException("二维码内容太长");

            var bits = new List<bool>();
            Action<int, int> put = (val, cnt) => { for (int i = cnt - 1; i >= 0; i--) bits.Add(((val >> i) & 1) != 0); };
            put(4, 4);
            put(data.Length, cc);
            foreach (byte b in data) put(b, 8);
            int cap = DataCodewords(v) * 8;
            put(0, Math.Min(4, cap - bits.Count));
            put(0, (8 - bits.Count % 8) % 8);
            for (int pad = 0xEC; bits.Count < cap; pad ^= 0xEC ^ 0x11) put(pad, 8);
            var dcw = new List<int>();
            for (int i = 0; i < bits.Count; i += 8)
            {
                int b = 0;
                for (int j = 0; j < 8; j++) b = (b << 1) | (bits[i + j] ? 1 : 0);
                dcw.Add(b);
            }

            // 分块、加纠错码、交错
            int nb = NumBlocks[v], ecl = EcPerBlock[v], raw = RawModules(v) / 8;
            int nshort = nb - raw % nb, shortLen = raw / nb;
            var div = RsDivisor(ecl);
            var blocks = new List<List<int>>();
            int k = 0;
            for (int i = 0; i < nb; i++)
            {
                int dl = shortLen - ecl + (i < nshort ? 0 : 1);
                var d = dcw.GetRange(k, dl);
                k += dl;
                var ec = RsRemainder(d, div);
                if (i < nshort) d.Add(0);
                d.AddRange(ec);
                blocks.Add(d);
            }
            var cw = new List<int>();
            for (int i = 0; i < blocks[0].Count; i++)
                for (int j = 0; j < blocks.Count; j++)
                    if (i != shortLen - ecl || j >= nshort) cw.Add(blocks[j][i]);

            var q = new Matrix(v);
            q.DrawFunctionPatterns();
            q.DrawCodewords(cw);
            int best = 0, bestP = int.MaxValue;
            for (int m = 0; m < 8; m++)
            {
                q.ApplyMask(m);
                q.DrawFormat(m);
                int p = q.Penalty();
                if (p < bestP) { bestP = p; best = m; }
                q.ApplyMask(m);   // 异或两次 = 还原
            }
            q.ApplyMask(best);
            q.DrawFormat(best);
            return q.M;
        }

        sealed class Matrix
        {
            public readonly bool[,] M;
            readonly bool[,] F;   // 功能图形（定位、时序、格式信息），不放数据、不加掩码
            readonly int v, size;

            public Matrix(int ver) { v = ver; size = ver * 4 + 17; M = new bool[size, size]; F = new bool[size, size]; }

            void Set(int x, int y, bool on) { M[y, x] = on; F[y, x] = true; }

            public void DrawFunctionPatterns()
            {
                for (int i = 0; i < size; i++) { Set(6, i, i % 2 == 0); Set(i, 6, i % 2 == 0); }
                Finder(3, 3); Finder(size - 4, 3); Finder(3, size - 4);
                if (v >= 2)
                {
                    int n = v / 7 + 2, step = (v * 4 + n * 2 + 1) / (n * 2 - 2) * 2;
                    var pos = new int[n];
                    pos[0] = 6;
                    for (int i = n - 1, p = size - 7; i >= 1; i--, p -= step) pos[i] = p;
                    for (int i = 0; i < n; i++)
                        for (int j = 0; j < n; j++)
                        {
                            if ((i == 0 && j == 0) || (i == 0 && j == n - 1) || (i == n - 1 && j == 0)) continue;
                            for (int dy = -2; dy <= 2; dy++)
                                for (int dx = -2; dx <= 2; dx++)
                                    Set(pos[i] + dx, pos[j] + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
                        }
                }
                DrawFormat(0);   // 先占位，选好掩码再重写
                if (v >= 7)
                {
                    int r = v;
                    for (int i = 0; i < 12; i++) r = (r << 1) ^ ((r >> 11) * 0x1F25);
                    int b = (v << 12) | r;
                    for (int i = 0; i < 18; i++)
                    {
                        bool bit = ((b >> i) & 1) != 0;
                        int a = size - 11 + i % 3, c = i / 3;
                        Set(a, c, bit); Set(c, a, bit);
                    }
                }
            }

            void Finder(int cx, int cy)
            {
                for (int dy = -4; dy <= 4; dy++)
                    for (int dx = -4; dx <= 4; dx++)
                    {
                        int x = cx + dx, y = cy + dy;
                        if (x < 0 || x >= size || y < 0 || y >= size) continue;
                        int d = Math.Max(Math.Abs(dx), Math.Abs(dy));
                        Set(x, y, d != 2 && d != 4);
                    }
            }

            public void DrawFormat(int mask)
            {
                int d = mask;   // 纠错等级 M 的两位是 00
                int r = d;
                for (int i = 0; i < 10; i++) r = (r << 1) ^ ((r >> 9) * 0x537);
                int b = ((d << 10) | r) ^ 0x5412;
                Func<int, bool> bit = i => ((b >> i) & 1) != 0;
                for (int i = 0; i < 6; i++) Set(8, i, bit(i));
                Set(8, 7, bit(6)); Set(8, 8, bit(7)); Set(7, 8, bit(8));
                for (int i = 9; i < 15; i++) Set(14 - i, 8, bit(i));
                for (int i = 0; i < 8; i++) Set(size - 1 - i, 8, bit(i));
                for (int i = 8; i < 15; i++) Set(8, size - 15 + i, bit(i));
                Set(8, size - 8, true);
            }

            public void DrawCodewords(List<int> cw)
            {
                int i = 0;
                for (int right = size - 1; right >= 1; right -= 2)
                {
                    if (right == 6) right = 5;
                    for (int vert = 0; vert < size; vert++)
                        for (int j = 0; j < 2; j++)
                        {
                            int x = right - j;
                            bool up = ((right + 1) & 2) == 0;
                            int y = up ? size - 1 - vert : vert;
                            if (!F[y, x] && i < cw.Count * 8)
                            {
                                M[y, x] = ((cw[i >> 3] >> (7 - (i & 7))) & 1) != 0;
                                i++;
                            }
                        }
                }
            }

            public void ApplyMask(int m)
            {
                for (int y = 0; y < size; y++)
                    for (int x = 0; x < size; x++)
                    {
                        bool inv;
                        switch (m)
                        {
                            case 0: inv = (x + y) % 2 == 0; break;
                            case 1: inv = y % 2 == 0; break;
                            case 2: inv = x % 3 == 0; break;
                            case 3: inv = (x + y) % 3 == 0; break;
                            case 4: inv = (x / 3 + y / 2) % 2 == 0; break;
                            case 5: inv = x * y % 2 + x * y % 3 == 0; break;
                            case 6: inv = (x * y % 2 + x * y % 3) % 2 == 0; break;
                            default: inv = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
                        }
                        if (inv && !F[y, x]) M[y, x] = !M[y, x];
                    }
            }

            public int Penalty()
            {
                int p = 0;
                for (int pass = 0; pass < 2; pass++)
                    for (int a = 0; a < size; a++)
                    {
                        var line = new StringBuilder(size);
                        int run = 1;
                        for (int b = 0; b < size; b++)
                        {
                            bool c = pass == 0 ? M[a, b] : M[b, a];
                            line.Append(c ? '1' : '0');
                            if (b == 0) continue;
                            bool prev = pass == 0 ? M[a, b - 1] : M[b - 1, a];
                            if (c == prev) { run++; if (run == 5) p += 3; else if (run > 5) p += 1; }
                            else run = 1;
                        }
                        string s = line.ToString();
                        foreach (var pat in new[] { "10111010000", "00001011101" })
                            for (int st = s.IndexOf(pat, StringComparison.Ordinal); st != -1; st = s.IndexOf(pat, st + 1, StringComparison.Ordinal)) p += 40;
                    }
                for (int y = 0; y < size - 1; y++)
                    for (int x = 0; x < size - 1; x++)
                    {
                        bool c = M[y, x];
                        if (c == M[y, x + 1] && c == M[y + 1, x] && c == M[y + 1, x + 1]) p += 3;
                    }
                int dark = 0, total = size * size;
                foreach (bool c in M) if (c) dark++;
                int kk = (Math.Abs(dark * 20 - total * 10) + total - 1) / total - 1;
                return p + kk * 10;
            }
        }
    }
}
