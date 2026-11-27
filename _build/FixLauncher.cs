// fix.exe - runs fix.ps1, self-updating from GitHub.
// Script source order:
//   1. latest fix.ps1 from GitHub (FixConfig.UpdateUrl)  -> also saved next to fix.exe as cache
//   2. fix.ps1 next to fix.exe (last downloaded / copied)
//   3. copy embedded in fix.exe at build time
// asInvoker like PeeraTools: user right-clicks > Run as administrator; the script checks admin itself.
// Script is piped through stdin (not subject to execution policy).
using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;

class FixLauncher
{
    const string Marker = "# FIX_ROUTINE_SCRIPT";

    static string ExeDir()
    {
        string d = AppDomain.CurrentDomain.BaseDirectory;
        return d.EndsWith("\\") ? d : d + "\\";
    }

    static void LauncherLog(string msg)
    {
        string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] [" + Environment.MachineName + "] fix.exe " + msg + Environment.NewLine;
        try
        {
            string d = @"C:\ProgramData\fix_routine";
            Directory.CreateDirectory(d);
            File.AppendAllText(Path.Combine(d, "launcher.txt"), line);
        }
        catch { }
        try
        {
            string u = Path.Combine(ExeDir(), "logs");
            Directory.CreateDirectory(u);
            File.AppendAllText(Path.Combine(u, "_LAUNCHER.txt"), line);
        }
        catch { }
    }

    static bool IsValid(string s)
    {
        if (string.IsNullOrEmpty(s) || s.Length < 2000) return false;
        if (s.IndexOf(Marker, StringComparison.Ordinal) < 0) return false;
        foreach (char c in s) if (c > 127 && c != '\uFEFF') return false;   // stdin is ASCII-safe only
        return true;
    }

    static string ShortHash(string s)
    {
        using (SHA256 h = SHA256.Create())
        {
            byte[] b = h.ComputeHash(Encoding.UTF8.GetBytes(s.TrimStart('\uFEFF').Replace("\r\n", "\n")));
            return BitConverter.ToString(b, 0, 4).Replace("-", "").ToLowerInvariant();
        }
    }

    static string TryDownload(out string err)
    {
        err = "";
        if (string.IsNullOrEmpty(FixConfig.UpdateUrl)) { err = "no update url"; return null; }
        try
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(FixConfig.UpdateUrl + "?t=" + DateTime.UtcNow.Ticks);
            req.Timeout = 8000;
            req.ReadWriteTimeout = 8000;
            req.UserAgent = "fix-routine";
            req.Proxy = WebRequest.GetSystemWebProxy();
            req.Proxy.Credentials = CredentialCache.DefaultCredentials;
            using (HttpWebResponse res = (HttpWebResponse)req.GetResponse())
            using (StreamReader r = new StreamReader(res.GetResponseStream(), Encoding.UTF8))
                return r.ReadToEnd();
        }
        catch (Exception e) { err = e.Message; return null; }
    }

    static int Main()
    {
        int code = 1;
        Console.Title = "fix_DOL";
        try
        {
            string dir = ExeDir();
            LauncherLog("start user=" + Environment.UserName + " dir=" + dir);

            string script = null, source = null;
            string cache = Path.Combine(dir, "fix.ps1");

            // 1. GitHub
            Console.WriteLine("Checking for update...");
            string dlErr;
            string dl = TryDownload(out dlErr);
            if (IsValid(dl))
            {
                script = dl; source = "github";
                try
                {
                    string old = File.Exists(cache) ? File.ReadAllText(cache, Encoding.UTF8) : null;
                    if (old == null || ShortHash(old) != ShortHash(dl))
                    {
                        File.WriteAllText(cache, dl.TrimStart('\uFEFF'), new UTF8Encoding(true));
                        LauncherLog("updated fix.ps1 from GitHub -> " + ShortHash(dl));
                    }
                }
                catch (Exception e) { LauncherLog("cache write failed: " + e.Message); }
            }
            else
            {
                LauncherLog("update skipped: " + (dl == null ? dlErr : "downloaded file invalid"));
            }

            // 2. cached copy next to fix.exe
            if (script == null && File.Exists(cache))
            {
                string c = File.ReadAllText(cache, Encoding.UTF8);
                if (IsValid(c)) { script = c; source = "cache"; }
            }

            // 3. embedded copy
            if (script == null)
            {
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("fix.ps1"))
                using (StreamReader r = new StreamReader(s, Encoding.UTF8))
                    script = r.ReadToEnd();
                source = "embedded";
            }
            script = script.TrimStart('\uFEFF');
            string ver = source + ":" + ShortHash(script);
            LauncherLog("script " + ver);
            Console.WriteLine("Script: " + ver);

            string boot = "$__s = [Console]::In.ReadToEnd(); Invoke-Expression $__s";
            string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(boot));
            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                                     @"WindowsPowerShell\v1.0\powershell.exe");

            ProcessStartInfo psi = new ProcessStartInfo(ps,
                "-NoProfile -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand " + enc);
            psi.UseShellExecute = false;
            psi.RedirectStandardInput = true;
            psi.EnvironmentVariables["BATDIR"] = dir;
            psi.EnvironmentVariables["FIX_NOPAUSE"] = "1";
            psi.EnvironmentVariables["FIX_SOURCE"] = ver;

            using (Process p = Process.Start(psi))
            {
                p.StandardInput.Write(script);
                p.StandardInput.Close();
                p.WaitForExit();
                code = p.ExitCode;
            }
            LauncherLog("powershell exit=" + code);
        }
        catch (Exception e)
        {
            LauncherLog("ERROR " + e.Message);
            Console.ForegroundColor = ConsoleColor.Red;
            Console.WriteLine("fix.exe ERROR: " + e.Message);
            Console.ResetColor();
        }
        Console.WriteLine();
        if (!Console.IsInputRedirected)
        {
            Console.WriteLine("Done. Press any key to close.");
            Console.ReadKey(true);
        }
        return code;
    }
}
