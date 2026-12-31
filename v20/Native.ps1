# AUDIT: D-21 - one native helper class for WinTunePro 20, compiled once per process with
# Add-Type: power line state, active plan, power mode (D-17), GPU temperature (D3DKMT, D-04) and
# refresh rate per monitor (EnumDisplaySettings, D-06). Loaded inside Engine.psm1.

function Initialize-Wtp20Native {
    $type='WinTunePro20.Native' -as [type]
    if ($type) { return $type }
    # A worker and the sampler can ask for the type at the same time.
    $gate=[string]::Intern('WinTunePro20.NativeType.Initialization')
    [Threading.Monitor]::Enter($gate)
    try {
        $type='WinTunePro20.Native' -as [type]
        if ($type) { return $type }
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace WinTunePro20 {
    public static class Native {
        [StructLayout(LayoutKind.Sequential)]
        private struct SystemPowerStatus {
            public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag;
            public int BatteryLifeTime, BatteryFullLifeTime;
        }
        [DllImport("kernel32.dll")]
        private static extern bool GetSystemPowerStatus(out SystemPowerStatus status);
        public static int ReadAcLine() {
            SystemPowerStatus status;
            return GetSystemPowerStatus(out status) ? status.ACLineStatus : 255;
        }
        // "ac|percent|saver": AC 1/0/255, battery percent (255 unknown), battery saver 1/0.
        public static string ReadPowerStatus() {
            SystemPowerStatus status;
            if (!GetSystemPowerStatus(out status)) return null;
            return string.Format("{0}|{1}|{2}", status.ACLineStatus, status.BatteryLifePercent, status.SystemStatusFlag & 1);
        }

        // AUDIT: D-02 - fallback when formatted CIM counters are unavailable.
        [DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        private static readonly object CpuGate = new object();
        private static long lastIdle, lastKernel, lastUser;
        public static double CpuLoad() {
            lock (CpuGate) {
                long idle, kernel, user;
                if (!GetSystemTimes(out idle, out kernel, out user)) return -1;
                long totalDiff = kernel - lastKernel + user - lastUser;
                long idleDiff = idle - lastIdle;
                bool first = lastKernel == 0;
                lastIdle = idle;
                lastKernel = kernel;
                lastUser = user;
                if (first || totalDiff <= 0 || idleDiff < 0) return -1;
                return Math.Max(0, Math.Min(100, 100.0 * (totalDiff - idleDiff) / totalDiff));
            }
        }

        // AUDIT: Z-03 NF-04 - the active plan through the power API, no powercfg text to parse.
        [DllImport("powrprof.dll")] private static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr guid);
        [DllImport("powrprof.dll")] private static extern uint PowerReadFriendlyName(IntPtr root, ref Guid scheme, IntPtr subGroup, IntPtr setting, byte[] buffer, ref uint size);
        [DllImport("kernel32.dll")] private static extern IntPtr LocalFree(IntPtr memory);
        // "guid|name" of the active power plan.
        public static string ActivePlan() {
            IntPtr pointer;
            if (PowerGetActiveScheme(IntPtr.Zero, out pointer) != 0 || pointer == IntPtr.Zero) return null;
            Guid guid;
            try { guid = (Guid)Marshal.PtrToStructure(pointer, typeof(Guid)); } finally { LocalFree(pointer); }
            uint size = 0;
            string name = "";
            if (PowerReadFriendlyName(IntPtr.Zero, ref guid, IntPtr.Zero, IntPtr.Zero, null, ref size) == 0 && size > 1 && size < 4096) {
                byte[] buffer = new byte[size];
                if (PowerReadFriendlyName(IntPtr.Zero, ref guid, IntPtr.Zero, IntPtr.Zero, buffer, ref size) == 0) {
                    name = System.Text.Encoding.Unicode.GetString(buffer, 0, (int)size).TrimEnd('\0');
                }
            }
            return guid.ToString() + "|" + name;
        }

        // AUDIT: D-17 - Modern Standby (AoAc) and the Windows power mode (overlay scheme). The
        // overlay calls are not documented, so the caller always reads the mode back.
        [DllImport("powrprof.dll")] private static extern uint CallNtPowerInformation(int level, IntPtr input, uint inputLength, byte[] output, uint outputLength);
        [DllImport("powrprof.dll", EntryPoint = "PowerGetEffectiveOverlayScheme")] private static extern uint GetOverlayScheme(out Guid guid);
        [DllImport("powrprof.dll", EntryPoint = "PowerSetActiveOverlayScheme")] private static extern uint SetOverlayScheme(Guid guid);
        // "aoac|lid|batteries" from SYSTEM_POWER_CAPABILITIES (offsets 20, 2 and 30).
        public static string PowerCapabilities() {
            byte[] buffer = new byte[76];
            if (CallNtPowerInformation(4, IntPtr.Zero, 0, buffer, (uint)buffer.Length) != 0) return null;
            return string.Format("{0}|{1}|{2}", buffer[20] != 0 ? 1 : 0, buffer[2] != 0 ? 1 : 0, buffer[30] != 0 ? 1 : 0);
        }
        public static string PowerMode() {
            try { Guid guid; return GetOverlayScheme(out guid) == 0 ? guid.ToString() : null; }
            catch (EntryPointNotFoundException) { return null; }
        }
        public static uint SetPowerMode(string guid) {
            try { return SetOverlayScheme(new Guid(guid)); }
            catch (EntryPointNotFoundException) { return 127; }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Luid { public uint LowPart; public int HighPart; }
        [StructLayout(LayoutKind.Sequential)]
        private struct AdapterInfo { public uint Adapter; public Luid AdapterLuid; public uint NumOfSources; public int PrecisePresentRegionsPreferred; }
        [StructLayout(LayoutKind.Sequential)]
        private struct EnumAdapters2 { public uint NumAdapters; public IntPtr Adapters; }
        [StructLayout(LayoutKind.Sequential)]
        private struct QueryAdapterInfo { public uint Adapter; public int Type; public IntPtr PrivateDriverData; public uint PrivateDriverDataSize; }
        [StructLayout(LayoutKind.Sequential)]
        private struct AdapterPerfData {
            public uint PhysicalAdapterIndex;
            public ulong MemoryFrequency, MaxMemoryFrequency, MaxMemoryFrequencyOC, MemoryBandwidth, PCIEBandwidth;
            public uint FanRPM, Power, Temperature;
            public byte PowerStateOverride;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct CloseAdapter { public uint Adapter; }
        [DllImport("gdi32.dll")] private static extern int D3DKMTEnumAdapters2(ref EnumAdapters2 data);
        [DllImport("gdi32.dll")] private static extern int D3DKMTQueryAdapterInfo(ref QueryAdapterInfo data);
        [DllImport("gdi32.dll")] private static extern int D3DKMTCloseAdapter(ref CloseAdapter data);
        private const int AdapterPerfDataType = 62; // KMTQAITYPE_ADAPTERPERFDATA, WDDM 2.4 and later

        // "luid_0xHHHHHHHH_0xLLLLLLLL=deci-degrees Celsius" for each adapter whose driver reports it.
        public static string[] GpuTemperatures() {
            List<string> result = new List<string>();
            EnumAdapters2 list = new EnumAdapters2();
            if (D3DKMTEnumAdapters2(ref list) != 0 || list.NumAdapters == 0 || list.NumAdapters > 64) return result.ToArray();
            int size = Marshal.SizeOf(typeof(AdapterInfo));
            IntPtr buffer = Marshal.AllocHGlobal(size * (int)list.NumAdapters);
            try {
                list.Adapters = buffer;
                if (D3DKMTEnumAdapters2(ref list) != 0) return result.ToArray();
                int perfSize = Marshal.SizeOf(typeof(AdapterPerfData));
                for (int i = 0; i < list.NumAdapters; i++) {
                    AdapterInfo info = (AdapterInfo)Marshal.PtrToStructure(new IntPtr(buffer.ToInt64() + (long)i * size), typeof(AdapterInfo));
                    IntPtr perfPtr = Marshal.AllocHGlobal(perfSize);
                    try {
                        Marshal.StructureToPtr(new AdapterPerfData(), perfPtr, false);
                        QueryAdapterInfo query = new QueryAdapterInfo();
                        query.Adapter = info.Adapter;
                        query.Type = AdapterPerfDataType;
                        query.PrivateDriverData = perfPtr;
                        query.PrivateDriverDataSize = (uint)perfSize;
                        if (D3DKMTQueryAdapterInfo(ref query) == 0) {
                            AdapterPerfData perf = (AdapterPerfData)Marshal.PtrToStructure(perfPtr, typeof(AdapterPerfData));
                            if (perf.Temperature > 0 && perf.Temperature < 1500) {
                                result.Add(string.Format("luid_0x{0:X8}_0x{1:X8}={2}", info.AdapterLuid.HighPart, info.AdapterLuid.LowPart, perf.Temperature));
                            }
                        }
                    } finally {
                        Marshal.FreeHGlobal(perfPtr);
                        CloseAdapter close = new CloseAdapter();
                        close.Adapter = info.Adapter;
                        D3DKMTCloseAdapter(ref close);
                    }
                }
            } finally { Marshal.FreeHGlobal(buffer); }
            return result.ToArray();
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DisplayDevice {
            public int Size;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
            public int StateFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
        }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DevMode {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
            public ushort SpecVersion, DriverVersion, Size, DriverExtra;
            public uint Fields;
            public int PositionX, PositionY;
            public uint DisplayOrientation, DisplayFixedOutput;
            public short Color, Duplex, YResolution, TTOption, Collate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
            public ushort LogPixels;
            public uint BitsPerPel, PelsWidth, PelsHeight, DisplayFlags, DisplayFrequency;
            public uint ICMMethod, ICMIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight;
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplayDevicesW(string device, uint index, ref DisplayDevice data, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplaySettingsW(string device, int mode, ref DevMode data);

        // "device|widthxheight|hertz" for each monitor attached to the desktop.
        public static string[] RefreshRates() {
            List<string> result = new List<string>();
            for (uint i = 0; i < 32; i++) {
                DisplayDevice device = new DisplayDevice();
                device.Size = Marshal.SizeOf(typeof(DisplayDevice));
                if (!EnumDisplayDevicesW(null, i, ref device, 0)) break;
                if ((device.StateFlags & 1) == 0) continue; // DISPLAY_DEVICE_ATTACHED_TO_DESKTOP
                DevMode mode = new DevMode();
                mode.Size = (ushort)Marshal.SizeOf(typeof(DevMode));
                if (EnumDisplaySettingsW(device.DeviceName, -1, ref mode) && mode.DisplayFrequency > 1) {
                    result.Add(string.Format("{0}|{1}x{2}|{3}", device.DeviceName, mode.PelsWidth, mode.PelsHeight, mode.DisplayFrequency));
                }
            }
            return result.ToArray();
        }

        // AUDIT: NF-07 - domain membership through NetGetJoinInformation, a local call without WMI.
        [DllImport("netapi32.dll", CharSet = CharSet.Unicode)] private static extern int NetGetJoinInformation(string server, out IntPtr name, out int status);
        [DllImport("netapi32.dll")] private static extern int NetApiBufferFree(IntPtr buffer);
        // 3 domain, 2 workgroup, 1 not joined, 0 unknown; -1 when the call fails.
        public static int JoinStatus() {
            IntPtr name;
            int status;
            if (NetGetJoinInformation(null, out name, out status) != 0) return -1;
            if (name != IntPtr.Zero) NetApiBufferFree(name);
            return status;
        }

        // AUDIT: RC2-06 - dark title bar (attribute 20, Windows 10 2004+ and 11; 19 on older builds).
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        public static int DarkTitleBar(IntPtr hwnd, bool dark) {
            if (hwnd == IntPtr.Zero) return -1;
            int on = dark ? 1 : 0;
            int result = DwmSetWindowAttribute(hwnd, 20, ref on, 4);
            if (result != 0) result = DwmSetWindowAttribute(hwnd, 19, ref on, 4);
            return result;
        }
    }
}
'@
        $type='WinTunePro20.Native' -as [type]
        if (!$type) { throw 'native_helper_unavailable' }
        return $type
    } finally { [Threading.Monitor]::Exit($gate) }
}

function Set-Wtp20DarkTitleBar {
    # AUDIT: RC2-06 - cosmetic only: a failure leaves the system title bar as it was.
    param($Window,[bool]$Dark)
    if ([Windows.SystemParameters]::HighContrast) { return }
    try {
        $handle=[Windows.Interop.WindowInteropHelper]::new($Window).EnsureHandle()
        $type=Initialize-Wtp20Native
        [void]$type::DarkTitleBar($handle,$Dark)
    } catch { $null=$_ }
}
