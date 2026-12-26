param(
    [string]$ArchivePath,
    [switch]$NoPath
)

$ErrorActionPreference = 'Stop'
$version = '0.16.0'
$architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }

switch ($architecture) {
    'AMD64' {
        $platform = 'x86_64-windows'
        $sha256 = '68659eb5f1e4eb1437a722f1dd889c5a322c9954607f5edcf337bc3684a75a7e'
    }
    'ARM64' {
        $platform = 'aarch64-windows'
        $sha256 = 'aee38316ee4111717900f45dd3130145c39289e105541d737eb8c5ed653c78ef'
    }
    default { throw 'Azurepro requires 64-bit Windows on x64 or Arm64.' }
}

function Test-ZigVersion([string]$Executable) {
    if (-not (Test-Path -LiteralPath $Executable -PathType Leaf)) { return $false }
    try {
        $reported = & $Executable version 2>$null
        return $LASTEXITCODE -eq 0 -and ("$reported".Trim() -eq $version)
    } catch {
        return $false
    }
}

function Test-ManagedZig([string]$Folder) {
    return (Test-Path -LiteralPath (Join-Path $Folder 'lib\std\std.zig') -PathType Leaf) -and
        (Test-ZigVersion (Join-Path $Folder 'zig.exe'))
}

function Get-Sha256([string]$File) {
    $stream = [IO.File]::OpenRead($File)
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-', '')
    } finally {
        $hash.Dispose()
        $stream.Dispose()
    }
}

function Add-ZigPathEntry([string]$InstallPath, [string]$Existing) {
    if (-not $Existing) { return $InstallPath }
    $entries = $Existing.Split(';') | Where-Object {
        [Environment]::ExpandEnvironmentVariables($_.Trim().Trim('"')).TrimEnd('\', '/') -ne $InstallPath
    }
    return (@($InstallPath) + @($entries) | Where-Object { $null -ne $_ }) -join ';'
}

function Add-ZigToUserPath([string]$InstallPath) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $existing = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $kind = if ($key.GetValueNames() -contains 'Path') {
            $key.GetValueKind('Path')
        } else {
            [Microsoft.Win32.RegistryValueKind]::ExpandString
        }
        if ($kind -notin @([Microsoft.Win32.RegistryValueKind]::String, [Microsoft.Win32.RegistryValueKind]::ExpandString)) {
            throw 'The user PATH registry value is not a string.'
        }
        $updated = Add-ZigPathEntry $InstallPath $existing
        if ($updated -ceq $existing) { return }
        $key.SetValue('Path', $updated, $kind)
    } finally {
        $key.Dispose()
    }

    Add-Type -Namespace Azurepro -Name UserEnvironment -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(System.IntPtr hwnd, uint message,
    System.UIntPtr wParam, string lParam, uint flags, uint timeout, out System.UIntPtr result);
'@
    $ignored = [UIntPtr]::Zero
    $null = [Azurepro.UserEnvironment]::SendMessageTimeout([IntPtr]0xffff, 0x1a, [UIntPtr]::Zero,
        'Environment', 2, 1000, [ref]$ignored)
}

if (-not $NoPath -and -not $ArchivePath) {
    $active = Get-Command zig.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($active -and (Test-ZigVersion $active.Source)) {
        Write-Host "Zig $version is already available at $($active.Source)"
        return
    }
}

$archiveName = "zig-$platform-$version"
$installRoot = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Azurepro\zig'))
$installPath = Join-Path $installRoot $version
if (Test-Path -LiteralPath $installPath) {
    if (-not (Test-ManagedZig $installPath)) {
        throw "The folder $installPath already exists without a working Zig $version. Move it aside and retry."
    }
} else {
    $null = New-Item -Path $installRoot -ItemType Directory -Force
    $stage = Join-Path $installRoot ("stage-" + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -Path $stage -ItemType Directory
    try {
        $archive = if ($ArchivePath) { (Resolve-Path -LiteralPath $ArchivePath).ProviderPath } else {
            $download = Join-Path $stage "$archiveName.zip"
            Write-Host "Downloading Zig $version for $platform..."
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $client = New-Object Net.WebClient
            try {
                $client.DownloadFile("https://ziglang.org/download/$version/$archiveName.zip", $download)
            } finally {
                $client.Dispose()
            }
            $download
        }
        if ((Get-Sha256 $archive) -ne $sha256) {
            throw "Zig $version download did not match the official SHA-256."
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $stage)
        $unpacked = Join-Path $stage $archiveName
        if (-not (Test-ManagedZig $unpacked)) {
            throw "The verified archive did not provide a working Zig $version."
        }
        try {
            [IO.Directory]::Move($unpacked, $installPath)
        } catch {
            if (-not (Test-ManagedZig $installPath)) { throw }
        }
    } finally {
        $stagePath = [IO.Path]::GetFullPath($stage)
        if ([IO.Path]::GetDirectoryName($stagePath) -eq $installRoot -and
            [IO.Path]::GetFileName($stagePath) -match '^stage-[0-9a-f]{32}$') {
            Remove-Item -LiteralPath $stagePath -Recurse -Force
        }
    }
}

Write-Host "Zig $version is installed at $installPath"
if (-not $NoPath) {
    Add-ZigToUserPath $installPath
    Write-Host 'Open a new terminal to pick up the updated user PATH.'
}
