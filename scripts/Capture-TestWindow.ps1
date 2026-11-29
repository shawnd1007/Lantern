param(
    [Parameter(Mandatory)] [long] $WindowHandle,
    [Parameter(Mandatory)] [string] $OutputPath
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class TestWindowCapture
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Bounds { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct Point { public int X, Y; }
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr hwnd, uint kind);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Bounds rectangle);

    public static void Save(IntPtr hwnd, string output)
    {
        SetThreadDpiAwarenessContext(new IntPtr(-4));
        Bounds rect;
        if (!GetWindowRect(hwnd, out rect)) throw new InvalidOperationException("The test window is unavailable.");
        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        foreach (int x in new int[] { width / 12, width / 2, width * 11 / 12 }) {
            foreach (int y in new int[] { height / 10, height / 2, height * 9 / 10 }) {
                var point = new Point { X = rect.Left + x, Y = rect.Top + y };
                if (GetAncestor(WindowFromPoint(point), 2) != hwnd)
                    throw new InvalidOperationException("The test window is obscured.");
            }
        }
        using (var image = new Bitmap(width - 16, height - 8))
        {
            using (var graphics = Graphics.FromImage(image))
                graphics.CopyFromScreen(rect.Left + 8, rect.Top, 0, 0, image.Size);
            int colors = 0;
            for (int column = 2; column <= 8; column++) {
                Color pixel = image.GetPixel(image.Width * column / 10, image.Height / 2);
                int min = Math.Min(pixel.R, Math.Min(pixel.G, pixel.B));
                int max = Math.Max(pixel.R, Math.Max(pixel.G, pixel.B));
                if (max > 130 && max - min > 90) colors++;
            }
            if (colors < 4) throw new InvalidOperationException("A decoded frame is missing from the composed app window.");
            image.Save(output, ImageFormat.Png);
        }
    }
}
"@
[TestWindowCapture]::Save([IntPtr]::new($WindowHandle), $OutputPath)
