using System;
using System.Collections.Concurrent;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

internal sealed class VideoSurface : NativeWindow
{
    private const int WorkMessage = 0x8001;
    private const int SystemCommand = 0x0112;
    private const int MonitorPower = 0xF170;
    private const int MonitorOff = 2;
    private const int ChildWindow = 0x40000000;
    private const int Disabled = 0x08000000;
    private const int ClipSiblings = 0x04000000;
    private const int ClipChildren = 0x02000000;
    private const int BlackRectangle = 0x00000004;
    private const int NoActivate = 0x0010;
    private readonly IntPtr parent;
    private readonly ConcurrentQueue<string> work = new ConcurrentQueue<string>();

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect
    {
        public int Left, Top, Right, Bottom;
    }

    private delegate bool ChildVisitor(IntPtr window, IntPtr state);

    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] private static extern IntPtr GetWindowDpiAwarenessContext(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, ChildVisitor visitor, IntPtr state);

    private VideoSurface(IntPtr parent)
    {
        this.parent = parent;
        CreateHandle(new CreateParams {
            ClassName = "STATIC",
            Parent = parent,
            Style = ChildWindow | Disabled | ClipSiblings | ClipChildren | BlackRectangle,
            Width = 1,
            Height = 1
        });
    }

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--sleep-displays") {
            var window = new NativeWindow();
            window.CreateHandle(new CreateParams());
            try {
                // The default window procedure powers down the session's displays. Windows handles wake on input.
                SendMessage(window.Handle, SystemCommand, new IntPtr(MonitorPower), new IntPtr(MonitorOff));
            } finally {
                window.DestroyHandle();
            }
            return 0;
        }

        uint owner;
        uint actualOwner;
        long handle;
        if (args.Length != 2 || !long.TryParse(args[0], NumberStyles.None, CultureInfo.InvariantCulture, out handle) ||
            !uint.TryParse(args[1], out owner)) return 1;
        IntPtr parent = new IntPtr(handle);
        if (!IsWindow(parent) || GetWindowThreadProcessId(parent, out actualOwner) == 0 || actualOwner != owner) return 1;
        IntPtr dpi = GetWindowDpiAwarenessContext(parent);
        if (dpi != IntPtr.Zero) SetThreadDpiAwarenessContext(dpi);

        var surface = new VideoSurface(parent);
        IntPtr child = surface.Handle;
        Console.WriteLine("ready " + unchecked((uint)child.ToInt64()).ToString(CultureInfo.InvariantCulture));
        var input = new Thread(delegate() {
            for (;;) {
                string line = Console.ReadLine();
                surface.work.Enqueue(line ?? "quit");
                if (!PostMessage(child, WorkMessage, IntPtr.Zero, IntPtr.Zero) || line == null || line == "quit") return;
            }
        });
        input.IsBackground = true;
        input.Start();
        using (var health = new System.Windows.Forms.Timer { Interval = 1000 }) {
            health.Tick += delegate { if (!IsWindow(parent) || !IsWindow(child)) Application.ExitThread(); };
            health.Start();
            Application.Run();
        }
        surface.DestroyHandle();
        return 0;
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg != WorkMessage) {
            base.WndProc(ref message);
            return;
        }

        string command;
        while (work.TryDequeue(out command)) {
            string[] fields = command.Split(' ');
            switch (fields[0]) {
                case "position":
                    Position(fields);
                    break;
                case "show":
                    ShowWindow(Handle, 8);
                    break;
                case "hide":
                    ShowWindow(Handle, 0);
                    break;
                case "inspect":
                    Inspect(fields);
                    break;
                case "quit":
                    Application.ExitThread();
                    return;
            }
        }
    }

    private void Position(string[] fields)
    {
        int x, y, width, height;
        Rect client;
        if (fields.Length != 5 || !int.TryParse(fields[1], out x) || !int.TryParse(fields[2], out y) ||
            !int.TryParse(fields[3], out width) || !int.TryParse(fields[4], out height) ||
            !GetClientRect(parent, out client)) return;
        x = Math.Max(0, Math.Min(x, client.Right));
        y = Math.Max(0, Math.Min(y, client.Bottom));
        width = Math.Max(1, Math.Min(width, client.Right - x));
        height = Math.Max(1, Math.Min(height, client.Bottom - y));
        SetWindowPos(Handle, IntPtr.Zero, x, y, width, height, NoActivate);
    }

    // Reports the renderer's actual child window to the local playback smoke test.
    private void Inspect(string[] fields)
    {
        uint wanted;
        if (fields.Length != 2 || !uint.TryParse(fields[1], out wanted)) return;
        Rect surface;
        GetWindowRect(Handle, out surface);
        string result = "none";
        EnumChildWindows(Handle, delegate(IntPtr child, IntPtr state) {
            uint owner;
            Rect video;
            if (GetWindowThreadProcessId(child, out owner) == 0 || owner != wanted ||
                !GetWindowRect(child, out video)) return true;
            result = string.Join(" ", new string[] {
                IsWindowVisible(child) ? "visible" : "hidden",
                (surface.Right - surface.Left).ToString(CultureInfo.InvariantCulture),
                (surface.Bottom - surface.Top).ToString(CultureInfo.InvariantCulture),
                (video.Right - video.Left).ToString(CultureInfo.InvariantCulture),
                (video.Bottom - video.Top).ToString(CultureInfo.InvariantCulture)
            });
            return false;
        }, IntPtr.Zero);
        Console.WriteLine("video " + result);
    }
}
