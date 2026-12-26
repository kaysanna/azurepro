param(
    [int]$AfterProcess,
    [string]$GamePath,
    [string]$Root=(Split-Path $PSScriptRoot -Parent),
    [string]$AfterStartedTicks,
    [string]$DiagnosticsPath,
    [string]$PlaySession
)
$ErrorActionPreference='Stop'

function Open-AzureServerOwnershipLock([string]$Root,[int]$TimeoutSeconds=0){
    $path=Join-Path $Root '.local/server-ownership.lock'
    $deadline=[DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while($true){
        try{return [IO.File]::Open($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
        catch [IO.IOException] {
            if([DateTime]::UtcNow -ge $deadline){throw 'Could not lock server ownership. Finish the other launch or cleanup, then try again.'}
            Start-Sleep -Milliseconds 200
        }
    }
}

function Get-CheckoutServers([string]$Root,[string]$PlaySession){
    $bin=[IO.Path]::GetFullPath((Join-Path $Root 'zig-out/bin'))
    $recordPath=Join-Path $Root '.local/server-processes.json'
    $records=@()
    if(Test-Path -LiteralPath $recordPath){
        try{$records=@((Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json) | Where-Object {$_.path -and $_.pid -and $_.started_utc_ticks})}
        catch{$records=@()}
    }
    foreach($process in @(Get-Process -Name 'zetsa-*' -ErrorAction SilentlyContinue | Where-Object {$_.Path})){
        if([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($process.Path)) -ne $bin){continue}
        $ticks=$process.StartTime.ToUniversalTime().Ticks.ToString()
        $recorded=@($records | Where-Object {
            (-not $PlaySession -or $_.play_session -eq $PlaySession) -and
            $_.pid -eq $process.Id -and $_.started_utc_ticks -eq $ticks -and
            [IO.Path]::GetFullPath($_.path) -eq [IO.Path]::GetFullPath($process.Path)
        }).Count -gt 0
        [pscustomobject]@{Process=$process;Recorded=$recorded}
    }
}

function Stop-RecordedServers([string]$Root,[string]$PlaySession){
    $stopped=@()
    foreach($server in @(Get-CheckoutServers $Root $PlaySession | Where-Object {$_.Recorded})){
        try{
            $name=$server.Process.ProcessName
            $server.Process.Kill()
            if($server.Process.WaitForExit(5000)){$stopped+=$name}
        }catch{}
    }
    return $stopped
}

if($MyInvocation.InvocationName -eq '.'){return}

if($AfterProcess){
    $exitCode=$null
    $exitStatus='process-no-longer-present'
    try{
        $watched=Get-Process -Id $AfterProcess -ErrorAction Stop
        if($GamePath -and $watched.Path -ne [IO.Path]::GetFullPath($GamePath)){return}
        if($AfterStartedTicks -and $watched.StartTime.ToUniversalTime().Ticks.ToString() -ne $AfterStartedTicks){return}
        $null=$watched.Handle
        $watched.WaitForExit()
        $exitCode=$watched.ExitCode
        $exitStatus='exited'
    }catch{}
    if($DiagnosticsPath){
        try{
            $base=[IO.Path]::GetFullPath((Join-Path $Root 'logs/sessions'))+[IO.Path]::DirectorySeparatorChar
            $destination=[IO.Path]::GetFullPath($DiagnosticsPath)
            if($destination.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $destination -PathType Container)){
                @{observed_utc=[DateTime]::UtcNow.ToString('o');status=$exitStatus;exit_code=$exitCode}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $destination 'game-exit.json') -Encoding utf8
            }
        }catch{}
    }
    if(-not $PlaySession){return}
}
if(-not(Test-Path -LiteralPath (Join-Path $Root '.local') -PathType Container)){
    if(-not $AfterProcess){Write-Host 'No server started by play.cmd is running.'}
    return
}
$ownershipLock=Open-AzureServerOwnershipLock $Root 120
try{
    if($AfterProcess -and $GamePath){
        $full=[IO.Path]::GetFullPath($GamePath)
        if(@(Get-Process -Name Azurepro -ErrorAction SilentlyContinue | Where-Object {$_.Path -and [IO.Path]::GetFullPath($_.Path) -eq $full}).Count){return}
    }
    $stopped=@(Stop-RecordedServers $Root $PlaySession)
    if(-not $AfterProcess){
        if($stopped.Count){Write-Host ("Stopped: " + ($stopped -join ', '))}else{Write-Host 'No server started by play.cmd is running.'}
    }
}finally{
    $ownershipLock.Dispose()
}
