using System;
using System.Drawing;
using System.Threading;
using System.Windows.Forms;

// The message pump owns all Forms objects. PowerShell alone controls the devices.
public sealed class YmccTray : IDisposable
{
    private readonly ManualResetEvent ready = new ManualResetEvent(false);
    private readonly Thread thread;
    private readonly string iconFile;
    private volatile Control pump;
    private Exception error;
    private int pending;
    private readonly string sensorSession;
    private volatile string summary = "双击打开";
    public void SetSummary(string text) { summary = text; }
    public YmccTray(string path) : this(path, "") { }
    private readonly bool monitorOnly;
    public YmccTray(string path, string session) : this(path, session, false) { }
    private readonly string mobileEvent, fanEvent;
    private readonly object mobileLock = new object();
    private readonly System.Diagnostics.Stopwatch mobileLaunch = new System.Diagnostics.Stopwatch();
    public YmccTray(string path, string session, bool limited) : this(path, session, limited, session) { }
    public YmccTray(string path, string session, bool limited, string instance)
    {
        mobileEvent = @"Local\YMCC-Mobile-Show-" + instance;
        fanEvent = @"Local\YMCC-Fan-Show-" + instance;
        monitorOnly = limited;
        sensorSession = session;
        iconFile = path;
        thread = new Thread(Run) { IsBackground = true, Name = "YMCC Tray" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        if (!ready.WaitOne(4000)) throw new TimeoutException("托盘启动超时");
        if (error != null) throw new InvalidOperationException("无法创建托盘", error);
    }
    // One local window per Studio instance. Only its own UI can start pairing.
    private string MobileFile {
        get { return System.IO.Path.Combine(System.IO.Path.GetDirectoryName(iconFile), "mobile", "Start-Remote.ps1"); }
    }
    public string OpenMobile() { return OpenWindow(false); }
    public string OpenFans() {
        if (monitorOnly) throw new InvalidOperationException();
        return OpenWindow(true);
    }
    private string OpenWindow(bool fans)
    {
        lock (mobileLock) {
            EventWaitHandle show;
            if (EventWaitHandle.TryOpenExisting(fans ? fanEvent : mobileEvent, out show)) {
                using (show) { if (show.Set()) return "restore"; }
            }
            if (mobileLaunch.IsRunning && mobileLaunch.ElapsedMilliseconds < 3000) return "starting";
            if (!System.IO.File.Exists(MobileFile)) throw new System.IO.FileNotFoundException();
            using (System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo {
                FileName = System.IO.Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                UseShellExecute = false, CreateNoWindow = true,
                WorkingDirectory = System.IO.Path.GetDirectoryName(MobileFile),
                Arguments = "-NoProfile -WindowStyle Hidden -File \"" + MobileFile + "\"" + (fans ? " -Fans" : "")
            })) { mobileLaunch.Restart(); }
            return "starting";
        }
    }
    // Called only from native button / tray handlers. No elevated HTTP endpoints.
    public static System.Diagnostics.Process StartSensorReader(string iconFile, string sensorSession, int parentId) {
        if (!System.Text.RegularExpressions.Regex.IsMatch(sensorSession, @"\A[a-f0-9]{32}\z") || parentId <= 0)
            throw new ArgumentException();
        Mutex active;
        if (Mutex.TryOpenExisting(@"Local\YMCC-Reader-" + sensorSession, out active)) {
            active.Dispose();
            return null;
        }
        string file = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(iconFile),"YMCC-Sensors.ps1");
        string host = System.IO.Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        return System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo {
            FileName = host, UseShellExecute = true, Verb = "runas",
            WorkingDirectory = Environment.SystemDirectory,
            WindowStyle = System.Diagnostics.ProcessWindowStyle.Hidden,
            Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -File \"" + file + "\" -Session "
                + sensorSession + " -ParentId " + parentId
        });
    }
    private void Run()
    {
        try
        {
            using (var owner = new Control())
            using (var icon = new Icon(iconFile, SystemInformation.SmallIconSize))
            using (var menu = new ContextMenuStrip())
            using (var tray = new NotifyIcon())
            {
                var handle = owner.Handle;
                pump = owner;
                EventHandler open = delegate { Interlocked.CompareExchange(ref pending, 1, 0); };
                menu.Items.Add("打开 YMCC 2.0", null, open);
                menu.Items.Add(new ToolStripSeparator());
                // Only a native user selection can request sensor access. Never elevate the HTTP server.
                if (!string.IsNullOrEmpty(sensorSession))
                {
                    System.Diagnostics.Process reader = null;
                    var sensors = new ToolStripMenuItem("读取温度与转速");
                    menu.Items.Add(sensors);
                    menu.Opening += delegate {
                        sensors.Enabled = reader == null || reader.HasExited;
                        sensors.Text = sensors.Enabled ? "读取温度与转速" : "温度与转速 · 读取中";
                    };
                    sensors.Click += delegate {
                        if (reader != null && !reader.HasExited) return;
                        if (reader != null) { reader.Dispose(); reader = null; }
                        try {
                            reader = StartSensorReader(iconFile, sensorSession, System.Diagnostics.Process.GetCurrentProcess().Id);
                        } catch (System.ComponentModel.Win32Exception ex) {
                            if (ex.NativeErrorCode != 1223)
                                MessageBox.Show("无法启动传感器读取。请检查权限后重试。", "YMCC");
                        }
                    };
                    menu.Disposed += delegate { if (reader != null) reader.Dispose(); };
                }
                string fans = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(iconFile), "mobile", "FanPanel.ps1");
                if (!monitorOnly && System.IO.File.Exists(fans))
                    menu.Items.Add("风扇控制", null, delegate {
                        try { OpenFans(); }
                        catch { MessageBox.Show("无法打开风扇控制，请检查安装文件。", "YMCC"); }
                    });
                if (System.IO.File.Exists(MobileFile))
                    menu.Items.Add(monitorOnly ? "手机监测" : "手机遥控", null, delegate {
                        try { OpenMobile(); }
                        catch { MessageBox.Show("无法启动手机遥控，请检查安装文件。", "YMCC"); }
                    });
                menu.Items.Add("一键退出", null, delegate { Interlocked.Exchange(ref pending, 2); });
                menu.Opening += delegate { menu.Items[0].Text = "打开 YMCC 2.0  ·  " + summary; };
                tray.Icon = icon;
                tray.ContextMenuStrip = menu;
                tray.Text = "YMCC 2.0 测试版 · 双击打开";
                tray.DoubleClick += open;
                tray.Visible = true;
                ready.Set();
                try { Application.Run(); }
                finally { tray.Visible = false; pump = null; }
            }
        }
        catch (Exception ex) { error = ex; ready.Set(); }
    }
    public int Take() { return Interlocked.Exchange(ref pending, 0); }
    public void Dispose()
    {
        var c = pump;
        try { if (c != null) c.BeginInvoke(new Action(Application.ExitThread)); }
        catch (InvalidOperationException) { }
        if (thread.Join(2000)) ready.Dispose();
    }
}
