# Watches the HyperX Cloud III S Wireless USB dongle (VID_03F0&PID_06BE) via Windows HID API.
# - Queries the headset wireless link state every 15 seconds (read-only GET 0x02 on UsagePage 0x01C0).
# - Starts NGENUITY3.exe only when the headset itself is powered ON and linked to the dongle.
# - Closes NGENUITY3 and all 3 helper services when the headset turns OFF or the dongle disconnects.
# - Cleans up orphaned ngenuity3-srv-* helpers if NGENUITY3.exe exits or crashes while the headset stays ON.
# - Refreshes the Windows notification tray after closing NGENUITY3 to remove ghost icons.
# - Removes the need to manually launch NGENUITY 3 BETA on headset connect or kill leftover CPU-/power-hungry services on disconnect.
#   (Built specifically for NGENUITY 3 BETA: in my experience, you must click "Switch to Cloud III S" each time you power on the headset so it connects to the dongle.)

$ErrorActionPreference = "SilentlyContinue"

# Set this to your local NGENUITY3.exe path before running
$AppPath = "C:\Path\To\NGENUITY3.exe"
$PollIntervalSeconds = 15
$HeadsetConnectDelaySeconds = 3
$OffCheckThreshold = 2
$OrphanCheckThreshold = 2

$ProcessNames = @(
    "NGENUITY3",
    "ngenuity3-srv-audio-engine",
    "ngenuity3-srv-communication-hub",
    "ngenuity3-srv-light-engine"
)
$ServiceProcessNames = @(
    "ngenuity3-srv-audio-engine",
    "ngenuity3-srv-communication-hub",
    "ngenuity3-srv-light-engine"
)

if (-not ([System.Management.Automation.PSTypeName]'HyperXCloud3SHid').Type) {
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public enum HeadsetLinkState
{
    DongleAbsent = 0,
    HeadsetOff = 1,
    HeadsetOn = 2,
    ReadError = 3
}

public static class HyperXCloud3SHid
{
    private const uint GENERIC_READ = 0x80000000;
    private const uint GENERIC_WRITE = 0x40000000;
    private const uint FILE_SHARE_READ = 0x00000001;
    private const uint FILE_SHARE_WRITE = 0x00000002;
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_FLAG_OVERLAPPED = 0x40000000;
    private const uint WAIT_OBJECT_0 = 0;
    private const int ERROR_IO_PENDING = 997;

    private const uint DIGCF_PRESENT = 0x00000002;
    private const uint DIGCF_DEVICEINTERFACE = 0x00000010;

    // Hardware identifiers for the HyperX Cloud III S Wireless 2.4 GHz USB dongle
    // (shared across all units of this model — not a personal serial number):
    //   - VID 0x03F0 = HP Inc. (HyperX parent company)
    //   - PID 0x06BE = Cloud III S Wireless USB receiver (MI_03, Col05)
    //   - UsagePage 0x01C0 / Usage 0x0001 = vendor-specific HID control collection
    //   - ReportLength 64 = fixed 64-byte HID input/output reports
    // Protocol reference (reverse-engineered, open source):
    //   - https://github.com/Tomlacko/cloud3s-web-control
    //   - https://github.com/Sapd/HeadsetControl/issues/486
    //   - Verified directly via read-only GET probes on Windows with Cloud III S Wireless.
    private const string TargetVidPid = "vid_03f0&pid_06be";
    private const ushort TargetUsagePage = 0x01C0;
    private const ushort TargetUsage = 0x0001;
    private const int ReportLength = 64;

    private static readonly IntPtr InvalidHandle = new IntPtr(-1);

    [StructLayout(LayoutKind.Sequential)]
    private struct SP_DEVICE_INTERFACE_DATA
    {
        public uint cbSize;
        public Guid InterfaceClassGuid;
        public uint Flags;
        public IntPtr Reserved;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HIDP_CAPS
    {
        public ushort Usage;
        public ushort UsagePage;
        public ushort InputReportByteLength;
        public ushort OutputReportByteLength;
        public ushort FeatureReportByteLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)]
        public ushort[] Reserved;
        public ushort NumberLinkCollectionNodes;
        public ushort NumberInputButtonCaps;
        public ushort NumberInputValueCaps;
        public ushort NumberInputDataIndices;
        public ushort NumberOutputButtonCaps;
        public ushort NumberOutputValueCaps;
        public ushort NumberOutputDataIndices;
        public ushort NumberFeatureButtonCaps;
        public ushort NumberFeatureValueCaps;
        public ushort NumberFeatureDataIndices;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OVERLAPPED
    {
        public IntPtr Internal;
        public IntPtr InternalHigh;
        public uint Offset;
        public uint OffsetHigh;
        public IntPtr hEvent;
    }

    [DllImport("hid.dll")]
    private static extern void HidD_GetHidGuid(out Guid hidGuid);

    [DllImport("hid.dll", SetLastError = true)]
    private static extern bool HidD_GetPreparsedData(IntPtr hidDeviceObject, out IntPtr preparsedData);

    [DllImport("hid.dll", SetLastError = true)]
    private static extern bool HidD_FreePreparsedData(IntPtr preparsedData);

    [DllImport("hid.dll")]
    private static extern int HidP_GetCaps(IntPtr preparsedData, out HIDP_CAPS capabilities);

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SetupDiGetClassDevs(ref Guid classGuid, string enumerator, IntPtr hwndParent, uint flags);

    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiEnumDeviceInterfaces(IntPtr deviceInfoSet, IntPtr deviceInfoData, ref Guid interfaceClassGuid, uint memberIndex, ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData);

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr deviceInfoSet, ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData, IntPtr deviceInterfaceDetailData, uint deviceInterfaceDetailDataSize, out uint requiredSize, IntPtr deviceInfoData);

    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiDestroyDeviceInfoList(IntPtr deviceInfoSet);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateFile(string fileName, uint desiredAccess, uint shareMode, IntPtr securityAttributes, uint creationDisposition, uint flagsAndAttributes, IntPtr templateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateEvent(IntPtr eventAttributes, bool manualReset, bool initialState, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool WriteFile(IntPtr handle, byte[] buffer, uint bytesToWrite, out uint bytesWritten, ref OVERLAPPED overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadFile(IntPtr handle, byte[] buffer, uint bytesToRead, out uint bytesRead, ref OVERLAPPED overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetOverlappedResult(IntPtr handle, ref OVERLAPPED overlapped, out uint bytesTransferred, bool wait);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CancelIoEx(IntPtr handle, ref OVERLAPPED overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

    private static string FindTargetDevicePath()
    {
        Guid hidGuid;
        HidD_GetHidGuid(out hidGuid);

        IntPtr devInfo = SetupDiGetClassDevs(ref hidGuid, null, IntPtr.Zero, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (devInfo == InvalidHandle || devInfo == IntPtr.Zero)
            return null;

        try
        {
            uint index = 0;
            SP_DEVICE_INTERFACE_DATA ifaceData = new SP_DEVICE_INTERFACE_DATA();
            ifaceData.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));

            while (SetupDiEnumDeviceInterfaces(devInfo, IntPtr.Zero, ref hidGuid, index, ref ifaceData))
            {
                index++;
                uint requiredSize = 0;
                SetupDiGetDeviceInterfaceDetail(devInfo, ref ifaceData, IntPtr.Zero, 0, out requiredSize, IntPtr.Zero);
                if (requiredSize == 0)
                    continue;

                IntPtr detailBuf = Marshal.AllocHGlobal((int)requiredSize);
                try
                {
                    int cbSize = (IntPtr.Size == 8) ? 8 : 6; // Unicode struct size
                    Marshal.WriteInt32(detailBuf, cbSize);

                    uint unused;
                    if (!SetupDiGetDeviceInterfaceDetail(devInfo, ref ifaceData, detailBuf, requiredSize, out unused, IntPtr.Zero))
                        continue;

                    IntPtr pathPtr = new IntPtr(detailBuf.ToInt64() + 4);
                    string path = Marshal.PtrToStringUni(pathPtr);
                    if (string.IsNullOrEmpty(path))
                        continue;

                    if (path.IndexOf(TargetVidPid, StringComparison.OrdinalIgnoreCase) < 0)
                        continue;

                    IntPtr probe = CreateFile(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, IntPtr.Zero);
                    if (probe == InvalidHandle || probe == IntPtr.Zero)
                        continue;

                    try
                    {
                        IntPtr preparsed;
                        if (HidD_GetPreparsedData(probe, out preparsed))
                        {
                            try
                            {
                                HIDP_CAPS caps;
                                HidP_GetCaps(preparsed, out caps);
                                if (caps.UsagePage == TargetUsagePage &&
                                    caps.Usage == TargetUsage &&
                                    caps.InputReportByteLength == ReportLength &&
                                    caps.OutputReportByteLength == ReportLength)
                                {
                                    return path;
                                }
                            }
                            finally
                            {
                                HidD_FreePreparsedData(preparsed);
                            }
                        }
                    }
                    finally
                    {
                        CloseHandle(probe);
                    }
                }
                finally
                {
                    Marshal.FreeHGlobal(detailBuf);
                }
            }
        }
        finally
        {
            SetupDiDestroyDeviceInfoList(devInfo);
        }

        return null;
    }

    private static bool WriteReport(IntPtr handle, byte[] payload, int timeoutMs)
    {
        IntPtr ev = CreateEvent(IntPtr.Zero, true, false, null);
        if (ev == IntPtr.Zero)
            return false;

        try
        {
            OVERLAPPED ov = new OVERLAPPED();
            ov.hEvent = ev;
            uint written;
            bool ok = WriteFile(handle, payload, (uint)payload.Length, out written, ref ov);
            if (!ok)
            {
                int err = Marshal.GetLastWin32Error();
                if (err != ERROR_IO_PENDING)
                    return false;

                uint wait = WaitForSingleObject(ev, (uint)timeoutMs);
                if (wait != WAIT_OBJECT_0)
                {
                    CancelIoEx(handle, ref ov);
                    WaitForSingleObject(ev, 100);
                    return false;
                }

                if (!GetOverlappedResult(handle, ref ov, out written, false))
                    return false;
            }

            return written == payload.Length;
        }
        finally
        {
            CloseHandle(ev);
        }
    }

    private static byte[] ReadReport(IntPtr handle, int timeoutMs)
    {
        IntPtr ev = CreateEvent(IntPtr.Zero, true, false, null);
        if (ev == IntPtr.Zero)
            return null;

        try
        {
            byte[] buf = new byte[ReportLength];
            OVERLAPPED ov = new OVERLAPPED();
            ov.hEvent = ev;
            uint read;
            bool ok = ReadFile(handle, buf, (uint)buf.Length, out read, ref ov);
            if (!ok)
            {
                int err = Marshal.GetLastWin32Error();
                if (err != ERROR_IO_PENDING)
                    return null;

                uint wait = WaitForSingleObject(ev, (uint)timeoutMs);
                if (wait != WAIT_OBJECT_0)
                {
                    CancelIoEx(handle, ref ov);
                    WaitForSingleObject(ev, 100);
                    return null;
                }

                if (!GetOverlappedResult(handle, ref ov, out read, false))
                    return null;
            }

            if (read < 7)
                return null;

            return buf;
        }
        finally
        {
            CloseHandle(ev);
        }
    }

    public static HeadsetLinkState QueryLinkState()
    {
        string path = FindTargetDevicePath();
        if (string.IsNullOrEmpty(path))
            return HeadsetLinkState.DongleAbsent;

        IntPtr handle = CreateFile(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, IntPtr.Zero);
        if (handle == InvalidHandle || handle == IntPtr.Zero)
            return HeadsetLinkState.ReadError;

        try
        {
            // Read-only GET request for wireless link/connection state (64-byte report):
            //   [0] 0x0C = HID Report ID used for command/status exchange
            //   [1] 0x02, [2] 0x03 = HyperX Cloud III S command frame header
            //   [3] 0x01 = GET / read mode (0x00 would be SET / write — never used here)
            //   [4] 0x00 = reserved
            //   [5] 0x02 = sub-command ID for headset-to-dongle link status
            // (Other known read-only sub-IDs on this protocol: 0x04 = mic/state, 0x06 = battery mV.)
            byte[] query = new byte[ReportLength];
            query[0] = 0x0C;
            query[1] = 0x02;
            query[2] = 0x03;
            query[3] = 0x01;
            query[4] = 0x00;
            query[5] = 0x02;

            if (!WriteReport(handle, query, 500))
                return HeadsetLinkState.ReadError;

            Stopwatch sw = Stopwatch.StartNew();
            const int totalTimeoutMs = 600;
            while (sw.ElapsedMilliseconds < totalTimeoutMs)
            {
                int remaining = totalTimeoutMs - (int)sw.ElapsedMilliseconds;
                if (remaining < 50)
                    remaining = 50;

                byte[] resp = ReadReport(handle, remaining);
                if (resp == null)
                    break;

                // Match our exact GET 0x02 reply (skip unsolicited 0x0D button/mute events
                // or unrelated responses from NGENUITY3 sharing the same HID interface).
                // Observed byte[6] values on Cloud III S Wireless:
                //   0x02 = headset powered ON and linked to the 2.4 GHz dongle
                //   0x00 = headset powered OFF / not linked
                //   0xFF = telemetry unavailable / headset sleeping or disconnected
                if (resp[0] == 0x0C &&
                    resp[1] == 0x02 &&
                    resp[2] == 0x03 &&
                    resp[3] == 0x01 &&
                    resp[4] == 0x00 &&
                    resp[5] == 0x02)
                {
                    byte link = resp[6];
                    if (link == 0x00 || link == 0xFF)
                        return HeadsetLinkState.HeadsetOff;
                    return HeadsetLinkState.HeadsetOn;
                }
            }

            return HeadsetLinkState.ReadError;
        }
        finally
        {
            CloseHandle(handle);
        }
    }
}
'@
}

if (-not ([System.Management.Automation.PSTypeName]'HyperXTrayRefresher').Type) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class HyperXTrayRefresher
{
    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr FindWindowEx(IntPtr parentHandle, IntPtr childAfter, string className, string windowTitle);

    [DllImport("user32.dll")]
    private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    private const uint WM_MOUSEMOVE = 0x0200;
    private const uint WM_MOUSELEAVE = 0x02A3;
    private const uint TB_BUTTONCOUNT = 0x0418;
    private const uint SMTO_ABORTIFHUNG = 0x0002;

    public static int RefreshTray()
    {
        int removedTotal = 0;
        try
        {
            IntPtr hTray = FindWindow("Shell_TrayWnd", null);
            if (hTray != IntPtr.Zero)
                removedTotal += RefreshTrayParent(hTray);

            IntPtr hSecTray = IntPtr.Zero;
            while ((hSecTray = FindWindowEx(IntPtr.Zero, hSecTray, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero)
                removedTotal += RefreshTrayParent(hSecTray);

            IntPtr hOverflow = FindWindow("NotifyIconOverflowWindow", null);
            if (hOverflow != IntPtr.Zero)
                removedTotal += RefreshChildToolbars(hOverflow);
        }
        catch {}
        return removedTotal;
    }

    private static int RefreshTrayParent(IntPtr hTray)
    {
        int removed = 0;
        IntPtr hNotify = FindWindowEx(hTray, IntPtr.Zero, "TrayNotifyWnd", null);
        if (hNotify != IntPtr.Zero)
        {
            IntPtr hSysPager = FindWindowEx(hNotify, IntPtr.Zero, "SysPager", null);
            if (hSysPager != IntPtr.Zero)
                removed += RefreshChildToolbars(hSysPager);
            removed += RefreshChildToolbars(hNotify);
        }
        return removed;
    }

    private static int RefreshChildToolbars(IntPtr hParent)
    {
        int removed = 0;
        IntPtr hTool = IntPtr.Zero;
        while ((hTool = FindWindowEx(hParent, hTool, "ToolbarWindow32", null)) != IntPtr.Zero)
            removed += RefreshToolbar(hTool);
        return removed;
    }

    private static int GetButtonCount(IntPtr hTool)
    {
        IntPtr res;
        if (SendMessageTimeout(hTool, TB_BUTTONCOUNT, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, 100, out res) != IntPtr.Zero)
            return res.ToInt32();
        return -1;
    }

    private static int RefreshToolbar(IntPtr hTool)
    {
        int totalRemoved = 0;
        if (GetButtonCount(hTool) <= 0)
            return 0;

        RECT rect;
        if (!GetClientRect(hTool, out rect))
            return 0;

        int width = rect.Right > 0 ? rect.Right : 320;
        int height = rect.Bottom > 0 ? rect.Bottom : 320;

        for (int pass = 0; pass < 5; pass++)
        {
            int beforeCount = GetButtonCount(hTool);
            // Sweep bottom-to-top, right-to-left so removing a ghost icon does not shift unchecked icons behind the scan
            for (int y = height - 1; y >= 0; y -= 6)
            {
                for (int x = width - 1; x >= 0; x -= 6)
                {
                    IntPtr lParam = (IntPtr)((y << 16) | (x & 0xFFFF));
                    IntPtr dummy;
                    SendMessageTimeout(hTool, WM_MOUSEMOVE, IntPtr.Zero, lParam, SMTO_ABORTIFHUNG, 100, out dummy);
                }
            }
            IntPtr leaveRes;
            SendMessageTimeout(hTool, WM_MOUSELEAVE, IntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, 100, out leaveRes);

            int afterCount = GetButtonCount(hTool);
            if (beforeCount >= 0 && afterCount >= 0 && beforeCount > afterCount)
            {
                totalRemoved += (beforeCount - afterCount);
                if (GetClientRect(hTool, out rect) && rect.Right > 0 && rect.Bottom > 0)
                {
                    width = rect.Right;
                    height = rect.Bottom;
                }
                continue;
            }
            break;
        }
        return totalRemoved;
    }
}
'@
}

$script:orphanChecks = 0
$script:offChecks = 0

function Invoke-TrayCleanup {
    try {
        Start-Sleep -Milliseconds 600
        $null = [HyperXTrayRefresher]::RefreshTray()
        Start-Sleep -Milliseconds 800
        $null = [HyperXTrayRefresher]::RefreshTray()
    }
    catch {}
}

function Start-Ngenuity {
    if (-not (Test-Path $AppPath)) {
        return
    }
    if (Get-Process -Name "NGENUITY3" -ErrorAction SilentlyContinue) {
        return
    }

    # Short settle delay so audio endpoints stabilize before launching NGENUITY3
    Start-Sleep -Seconds $HeadsetConnectDelaySeconds

    if ([HyperXCloud3SHid]::QueryLinkState() -ne [HeadsetLinkState]::HeadsetOn) {
        return
    }
    if (Get-Process -Name "NGENUITY3" -ErrorAction SilentlyContinue) {
        return
    }

    Start-Process -FilePath $AppPath
}

function Stop-Ngenuity {
    $mainProcs = Get-Process -Name "NGENUITY3" -ErrorAction SilentlyContinue
    foreach ($proc in $mainProcs) {
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
            $null = $proc.CloseMainWindow()
        }
    }

    if ($mainProcs) {
        Start-Sleep -Seconds 3
    }

    $hadProcesses = $false
    foreach ($name in $ProcessNames) {
        $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
        if ($procs) {
            $hadProcesses = $true
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            foreach ($p in $procs) {
                try {
                    if (-not $p.HasExited) {
                        $null = $p.WaitForExit(3000)
                    }
                }
                catch {}
            }
        }
    }

    if ($hadProcesses) {
        Invoke-TrayCleanup
    }

    $script:orphanChecks = 0
}

function Stop-OrphanedServices {
    $mainRunning = Get-Process -Name "NGENUITY3" -ErrorAction SilentlyContinue
    if ($mainRunning) {
        $script:orphanChecks = 0
        return
    }

    $hasOrphans = $false
    foreach ($name in $ServiceProcessNames) {
        if (Get-Process -Name $name -ErrorAction SilentlyContinue) {
            $hasOrphans = $true
            break
        }
    }

    if (-not $hasOrphans) {
        $script:orphanChecks = 0
        return
    }

    # Require two consecutive checks so we don't kill helpers during app startup/restart
    $script:orphanChecks++
    if ($script:orphanChecks -ge $OrphanCheckThreshold) {
        foreach ($name in $ServiceProcessNames) {
            $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
            if ($procs) {
                $procs | Stop-Process -Force -ErrorAction SilentlyContinue
                foreach ($p in $procs) {
                    try {
                        if (-not $p.HasExited) {
                            $null = $p.WaitForExit(3000)
                        }
                    }
                    catch {}
                }
            }
        }
        Invoke-TrayCleanup
        $script:orphanChecks = 0
    }
}

# Register CIM listener for immediate reaction to USB dongle arrival (2) and removal (3)
$eventSubId = "HyperXDongleWatcher"
Unregister-Event -SourceIdentifier $eventSubId -ErrorAction SilentlyContinue
Register-CimIndicationEvent -Query "SELECT * FROM Win32_DeviceChangeEvent WHERE EventType = 2 OR EventType = 3" -SourceIdentifier $eventSubId | Out-Null

# Initial check at script startup
$initialState = [HyperXCloud3SHid]::QueryLinkState()
$headsetWasOn = ($initialState -eq [HeadsetLinkState]::HeadsetOn)
if ($headsetWasOn) {
    Start-Ngenuity
}
elseif ($initialState -eq [HeadsetLinkState]::DongleAbsent -or $initialState -eq [HeadsetLinkState]::HeadsetOff) {
    Stop-Ngenuity
}

try {
    while ($true) {
        $evt = Wait-Event -SourceIdentifier $eventSubId -Timeout $PollIntervalSeconds
        if ($null -ne $evt) {
            Remove-Event -EventIdentifier $evt.EventIdentifier -ErrorAction SilentlyContinue
            # Drain burst events from composite USB interfaces and let Windows settle
            Start-Sleep -Seconds 2
            Get-Event -SourceIdentifier $eventSubId -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
        }

        $state = [HyperXCloud3SHid]::QueryLinkState()

        if ($state -eq [HeadsetLinkState]::HeadsetOn) {
            $script:offChecks = 0
            if (-not $headsetWasOn) {
                Start-Ngenuity
                $headsetWasOn = $true
            }
        }
        elseif ($state -eq [HeadsetLinkState]::DongleAbsent) {
            $script:offChecks = 0
            if ($headsetWasOn) {
                Stop-Ngenuity
                $headsetWasOn = $false
            }
        }
        elseif ($state -eq [HeadsetLinkState]::HeadsetOff) {
            $script:offChecks++
            if ($headsetWasOn -and $script:offChecks -ge $OffCheckThreshold) {
                Stop-Ngenuity
                $headsetWasOn = $false
                $script:offChecks = 0
            }
        }
        # Always check for orphaned services (covers crashes, manual exit, and ReadError)
        Stop-OrphanedServices
    }
}
finally {
    Unregister-Event -SourceIdentifier $eventSubId -ErrorAction SilentlyContinue
}
