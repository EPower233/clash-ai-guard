// .NET Framework 4.5+, csc /target:winexe /r:System.Management.dll /r:System.Web.Extensions.dll
// Exit status only. Do not log adapter identifiers, configuration or controller responses.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Management;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;
using Json = System.Collections.Generic.Dictionary<string, object>;

internal static class DirectLinkEvents
{
    const string Group = "直连", Primary = "直连-默认", Backup = "直连-备用";
    const string TestUrl = "https://223.5.5.5/resolve?name=qq.com&type=A";
    const int BadArgs = 2, Unavailable = 3, Mismatch = 4, Fixed = 5, ProbeFailed = 6, ListenerFailed = 7;
    static readonly AutoResetEvent Changed = new AutoResetEvent(false);
    static EventWaitHandle Stop;

    [DllImport("kernel32.dll")]
    static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out int pid);
    [DllImport("kernel32.dll")]
    static extern bool CancelIoEx(SafePipeHandle pipe, IntPtr overlapped);

    static string Controller()
    {
        string file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            @"io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml");
        const string key = "external-controller-pipe:";
        string name = null;
        foreach (string line in File.ReadLines(file))
        {
            if (!line.StartsWith(key, StringComparison.Ordinal)) continue;
            if (name != null) throw new InvalidDataException();
            string value = line.Substring(key.Length).Trim();
            if (value.StartsWith("'") && value.EndsWith("'")) value = value.Substring(1, value.Length - 2);
            if (value.StartsWith("\"") && value.EndsWith("\""))
                value = value.Substring(1, value.Length - 2).Replace(@"\\", @"\");
            Match match = Regex.Match(value,
                @"^\\\\\.\\pipe\\verge-mihomo-(?:sidecar-release|production)-([a-fA-F0-9]{16,128})$");
            if (!match.Success) throw new InvalidDataException();
            name = "verge-mihomo-production-" + match.Groups[1].Value;
        }
        if (name == null) throw new InvalidDataException();
        return name;
    }

    // The pipe stream has no ReadTimeout. Cancel pending overlapped I/O on deadline or shutdown.
    static void WaitIO(NamedPipeClientStream pipe, Task io, long remaining)
    {
        if (io.IsCompleted) return;
        var waits = new WaitHandle[] { Stop, ((IAsyncResult)io).AsyncWaitHandle };
        if (remaining > 0 && WaitHandle.WaitAny(waits, (int)remaining) == 1) return;
        CancelIoEx(pipe.SafePipeHandle, IntPtr.Zero);
        throw new TimeoutException();
    }

    static Json Get(string name, string path, ref int server, bool probe)
    {
        var clock = Stopwatch.StartNew();
        int budget = probe ? 10000 : 2500;
        using (var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut,
            PipeOptions.Asynchronous, TokenImpersonationLevel.Identification))
        {
            pipe.Connect(800);
            int pid;
            if (!GetNamedPipeServerProcessId(pipe.SafePipeHandle, out pid) || (server != 0 && server != pid))
                throw new InvalidDataException();
            using (var process = Process.GetProcessById(pid))
            {
                string exe = process.ProcessName;
                if (exe != "verge-mihomo" && exe != "verge-mihomo-alpha") throw new InvalidDataException();
            }
            server = pid;
            if (Stop.WaitOne(0)) throw new OperationCanceledException();
            // HTTP/1.0 avoids chunked responses. The server closes after this one request.
            byte[] request = Encoding.ASCII.GetBytes("GET " + path + " HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n\r\n");
            var write = pipe.WriteAsync(request, 0, request.Length);
            WaitIO(pipe, write, budget - clock.ElapsedMilliseconds);
            write.GetAwaiter().GetResult();
            byte[] buffer = new byte[65536];
            int size = 0;
            while (size < buffer.Length)
            {
                var read = pipe.ReadAsync(buffer, size, buffer.Length - size);
                WaitIO(pipe, read, budget - clock.ElapsedMilliseconds);
                int count = read.GetAwaiter().GetResult();
                if (count == 0) break;
                size += count;
            }
            if (size == buffer.Length) throw new InvalidDataException();
            string response = Encoding.UTF8.GetString(buffer, 0, size);
            int split = response.IndexOf("\r\n\r\n", StringComparison.Ordinal);
            if (split < 0 || !Regex.IsMatch(response, probe ? @"^HTTP/1\.[01] 204 " : @"^HTTP/1\.[01] 200 "))
                throw new InvalidDataException();
            if (probe) return null;
            return new JavaScriptSerializer().DeserializeObject(response.Substring(split + 4)) as Json;
        }
    }

    static object Field(Json obj, string key)
    {
        object value;
        return obj != null && obj.TryGetValue(key, out value) ? value : null;
    }

    static bool Direct(object proxy, string name)
    {
        return Equals(Field(proxy as Json, "name"), name) && Equals(Field(proxy as Json, "type"), "Direct");
    }

    static int Check(bool trigger)
    {
        int server = 0;
        string group = Uri.EscapeDataString(Group);
        string provider = "/providers/proxies/" + group;
        try
        {
            string pipe = Controller();
            Json info = Get(pipe, "/proxies/" + group, ref server, false);
            object[] members = Field(info, "all") as object[];
            if (!Equals(Field(info, "name"), Group) || !Equals(Field(info, "type"), "Fallback") ||
                !Equals(Field(info, "testUrl"), TestUrl) || members == null || members.Length != 2 ||
                !Equals(members[0], Primary) || !Equals(members[1], Backup)) return Mismatch;
            object selected = Field(info, "fixed");
            if (selected != null && !Equals(selected, "")) return Fixed;

            Json source = Get(pipe, provider, ref server, false);
            object[] proxies = Field(source, "proxies") as object[];
            if (!Equals(Field(source, "name"), Group) || !Equals(Field(source, "vehicleType"), "Compatible") ||
                !Equals(Field(source, "testUrl"), TestUrl) || proxies == null || proxies.Length != 2 ||
                !Direct(proxies[0], Primary) || !Direct(proxies[1], Backup)) return Mismatch;
            // The inline provider reuses configured probe parameters without resetting group selection.
            if (trigger)
            {
                try { Get(pipe, provider + "/healthcheck", ref server, true); }
                catch { return ProbeFailed; }
            }
            return 0;
        }
        catch { return Unavailable; }
    }

    static string Snapshot()
    {
        // Some tunnels report Ethernet. Use the same hardware flag as Get-NetAdapter -Physical.
        var physical = new HashSet<Guid>();
        using (var query = new ManagementObjectSearcher(@"root\StandardCimv2",
            "SELECT InterfaceGuid FROM MSFT_NetAdapter WHERE HardwareInterface = TRUE"))
        using (var rows = query.Get())
            foreach (ManagementObject row in rows)
                using (row) physical.Add(new Guid((string)row["InterfaceGuid"]));
        var state = new List<string>();
        foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
        {
            Guid id;
            if (!Guid.TryParse(adapter.Id, out id) || !physical.Contains(id)) continue;
            bool up = adapter.OperationalStatus == OperationalStatus.Up;
            state.Add(id + "=" + up);
            if (!up) continue;
            var ip = adapter.GetIPProperties();
            foreach (var address in ip.UnicastAddresses) state.Add(id + "+" + address.Address);
            foreach (var gateway in ip.GatewayAddresses) state.Add(id + ">" + gateway.Address);
        }
        state.Sort(StringComparer.Ordinal);
        return string.Join("|", state);
    }

    // Address notifications alone can miss a default gateway or link change.
    delegate void Notify(IntPtr context, IntPtr row, int kind);
    static readonly Notify Signal = delegate { Changed.Set(); };
    [DllImport("iphlpapi.dll")]
    static extern uint NotifyRouteChange2(ushort family, Notify callback, IntPtr context, byte initial, out IntPtr handle);
    [DllImport("iphlpapi.dll")]
    static extern uint NotifyIpInterfaceChange(ushort family, Notify callback, IntPtr context, byte initial, out IntPtr handle);
    [DllImport("iphlpapi.dll")]
    static extern uint CancelMibChangeNotify2(IntPtr handle);

    static void Listen(EventWaitHandle ready)
    {
        IntPtr routes = IntPtr.Zero, links = IntPtr.Zero;
        NetworkAddressChangedEventHandler address = delegate { Changed.Set(); };
        NetworkAvailabilityChangedEventHandler availability = delegate { Changed.Set(); };
        try
        {
            NetworkChange.NetworkAddressChanged += address;
            NetworkChange.NetworkAvailabilityChanged += availability;
            if (NotifyRouteChange2(0, Signal, IntPtr.Zero, 0, out routes) != 0)
            {
                routes = IntPtr.Zero;
                throw new InvalidOperationException();
            }
            if (NotifyIpInterfaceChange(0, Signal, IntPtr.Zero, 0, out links) != 0)
            {
                links = IntPtr.Zero;
                throw new InvalidOperationException();
            }
            // WMI can be unavailable briefly at logon. Never signal readiness without a baseline.
            var baseline = Task.Run((Func<string>)Snapshot);
            int result = WaitHandle.WaitAny(new WaitHandle[] { Stop, ((IAsyncResult)baseline).AsyncWaitHandle }, 3500);
            if (result == 0) return;
            if (result == WaitHandle.WaitTimeout) throw new TimeoutException();
            string previous = baseline.GetAwaiter().GetResult();
            var waits = new WaitHandle[] { Stop, Changed };
            var clock = Stopwatch.StartNew();
            long next = 0;
            ready.Set();
            while (WaitHandle.WaitAny(waits) == 1)
            {
                // Wait for quiet, with an upper bound so sustained churn cannot starve a real change.
                long deadline = clock.ElapsedMilliseconds + 3000;
                while (clock.ElapsedMilliseconds < deadline && WaitHandle.WaitAny(waits, 850) == 1) { }
                if (Stop.WaitOne((int)Math.Max(0, next - clock.ElapsedMilliseconds))) return;
                try
                {
                    string current = Snapshot();
                    if (current == previous) continue;
                    previous = current;
                    next = clock.ElapsedMilliseconds + 5000;
                    Check(true);
                }
                catch { /* Network inventory may change while it is being read. Wait for the next event. */ }
            }
        }
        finally
        {
            ready.Reset();
            if (routes != IntPtr.Zero) CancelMibChangeNotify2(routes);
            if (links != IntPtr.Zero) CancelMibChangeNotify2(links);
            NetworkChange.NetworkAddressChanged -= address;
            NetworkChange.NetworkAvailabilityChanged -= availability;
        }
    }

    static void RunListener(string name)
    {
        using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, name + ".Ready"))
        {
            // Three startup attempts only. No controller calls or periodic checks while idle.
            for (int attempt = 0; !Stop.WaitOne(0); attempt++)
            {
                try { Listen(ready); return; }
                catch
                {
                    if (attempt >= 2) throw;
                    if (Stop.WaitOne(1000 << attempt)) return;
                }
            }
        }
    }

    static int Main(string[] args)
    {
        try
        {
            if (args.Length == 1 && (args[0] == "--check" || args[0] == "--once"))
            {
                Stop = new ManualResetEvent(false);
                return Check(args[0] == "--once");
            }
            if (args.Length > 1 || (args.Length == 1 && args[0] != "--stop")) return BadArgs;
            string name = @"Local\ClashAIGuard.DirectLinkEvents." + WindowsIdentity.GetCurrent().User.Value;
            bool created;
            using (Stop = new EventWaitHandle(false, EventResetMode.ManualReset, name, out created))
            {
                if (args.Length == 1) Stop.Set();
                else if (created) RunListener(name);
            }
            return 0;
        }
        catch { return ListenerFailed; }
    }
}
