using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace AzureproBuild {
    public sealed class BuildJob : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        private struct Limits {
            public long ProcessTime, JobTime;
            public uint Flags;
            public UIntPtr MinWorkingSet, MaxWorkingSet;
            public uint ActiveLimit;
            public UIntPtr Affinity;
            public uint Priority, Scheduling;
            public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
            public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct Accounting {
            public long UserTime, KernelTime, PeriodUserTime, PeriodKernelTime;
            public uint PageFaults, Total, Active, Terminated;
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern SafeFileHandle CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref Limits limits, int size);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool QueryInformationJobObject(SafeFileHandle job, int kind, out Accounting info, int size, IntPtr length);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateJobObject(SafeFileHandle job, uint exitCode);

        private readonly SafeFileHandle handle;
        public BuildJob() {
            handle = CreateJobObject(IntPtr.Zero, null);
            if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
            var limits = new Limits { Flags = 0x2000 };
            if (!SetInformationJobObject(handle, 9, ref limits, Marshal.SizeOf(limits))) {
                var error = new Win32Exception(Marshal.GetLastWin32Error());
                handle.Dispose();
                throw error;
            }
            AppDomain.CurrentDomain.ProcessExit += OnHostExit;
        }

        private void OnHostExit(object sender, EventArgs args) {
            try { Dispose(); } catch (Exception) { }
        }

        public Process Start(string dir, string zig) {
            var command = "/d /q /v:on /s /c \"set /p \"ready=\" && if \"!ready:~-2!\"==\"go\" (\"!AZUREPRO_BUILD_ZIG!\" build install -Doptimize=ReleaseSmall) else (exit /b 1)\"";
            var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"), command) {
                WorkingDirectory = dir, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
            };
            start.EnvironmentVariables["AZUREPRO_BUILD_ZIG"] = zig;
            start.EnvironmentVariables.Remove("ready");
            var process = Process.Start(start);
            var gate = process.StandardInput.BaseStream;
            try {
                if (!AssignProcessToJobObject(handle, process.Handle))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                gate.Write(new byte[] { 0x67, 0x6f, 13, 10 }, 0, 4);
                gate.Close();
                return process;
            } catch {
                gate.Close();
                process.Dispose();
                throw;
            }
        }

        private uint ActiveProcesses() {
            Accounting info;
            if (!QueryInformationJobObject(handle, 1, out info, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return info.Active;
        }

        public void Dispose() {
            lock (handle) {
                if (handle.IsClosed) return;
                try {
                    if (ActiveProcesses() == 0) return;
                    if (!TerminateJobObject(handle, 1)) throw new Win32Exception(Marshal.GetLastWin32Error());
                    var clock = Stopwatch.StartNew();
                    while (ActiveProcesses() != 0) {
                        if (clock.ElapsedMilliseconds > 5000) throw new TimeoutException("Build processes did not exit");
                        Thread.Sleep(10);
                    }
                } finally {
                    AppDomain.CurrentDomain.ProcessExit -= OnHostExit;
                    handle.Dispose();
                }
            }
        }
    }
}
