param([string]$ClientPath,[switch]$CheckOnly,[switch]$SwitchRevision)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'diagnostics.ps1')
$diagnosticState=Start-AzureDiagnostics (Split-Path $PSScriptRoot -Parent) 'play'
$diagnosticFailure=$null
$ownershipLock=$null
try {
    . (Join-Path $PSScriptRoot 'layout.ps1')
    . (Join-Path $PSScriptRoot 'stop-servers.ps1')
    Initialize-AzureLayout (Split-Path $PSScriptRoot -Parent) -CheckOnly:$CheckOnly
function Get-Sha256([string]$Path){
    $stream=[IO.File]::OpenRead($Path)
    $algorithm=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-','')}
    finally{$algorithm.Dispose();$stream.Dispose()}
}
$root=Split-Path $PSScriptRoot -Parent
$runtime=Join-Path $root '.local'
$config=Join-Path $runtime 'client.json'
$processRecordPath=Join-Path $runtime 'server-processes.json'
. (Join-Path $PSScriptRoot 'save-bin.ps1')
$activeSave=Get-ActiveSavePath $root
if(Test-Path -LiteralPath $activeSave){$null=Read-SaveBin $activeSave}
function Read-ServerRecords {
    if(Test-Path -LiteralPath $processRecordPath){
        (Get-Content -LiteralPath $processRecordPath -Raw | ConvertFrom-Json) |
            Where-Object {$_.path -and $_.pid -and $_.started_utc_ticks -and $_.working_directory -and $_.profile}
    }
}
$processRecords=@(Read-ServerRecords)
. (Join-Path $PSScriptRoot 'jp-native.ps1')
. (Join-Path $PSScriptRoot 'jp-revision.ps1')
if(-not $ClientPath -and (Test-Path -LiteralPath $config)){
    $remembered=Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    $ClientPath=$remembered.client
}
if(-not $ClientPath){$ClientPath=Read-Host 'Paste the 1.1 beta game folder containing GameAssembly.dll'}
$ClientPath=$ClientPath.Trim('"')
$client=(Resolve-Path -LiteralPath $ClientPath).Path
Assert-JpNativeClient $client
$gameName='AzurPromilia'
$serverWorkdir=Join-Path $runtime 'jp-server'
$resourceCache=Get-JpResourceCacheState $client
$resources=Join-Path $client 'AzurPromilia_Data/StreamingAssets/.res'
. (Join-Path $PSScriptRoot 'jp-build.ps1')
$patch=Join-Path $root 'client-patch/zig-out/bin/Azurepro.exe'
$serverBin=Join-Path $root 'zig-out/bin'
$mapSource=Join-Path $root 'assets/jp/maps'
if(-not(Test-Path -LiteralPath (Join-Path $mapSource 'worldmap_100.bin'))){
    throw 'Server map assets are missing from this checkout.'
}
$target=Join-Path $client 'Azurepro.exe'
$gamePaths=@($target,(Join-Path $client 'AzurPromilia.exe'))
$services=@(
    @{name='cdnsv';port=20001;exe=(Join-Path $serverBin 'zetsa-cdnsv.exe')},
    @{name='gamesv';port=20002;exe=(Join-Path $serverBin 'zetsa-gamesv-jp.exe')}
)
function Get-ActiveServices {
foreach($service in $services){
    $listeners=@(Get-NetTCPConnection -State Listen -LocalPort $service.port -ErrorAction SilentlyContinue)
    if($listeners.Count){
        foreach($listener in $listeners){
            $owner=Get-Process -Id $listener.OwningProcess -ErrorAction Stop
            if($owner.Path -ne $service.exe){throw "Port $($service.port) is occupied by a different server. Close it before playing from this checkout."}
            if($service.name -eq 'gamesv'){
                $record=@($processRecords | Where-Object {
                    $_.pid -eq $owner.Id -and $_.path -eq $service.exe -and
                    $_.started_utc_ticks -eq $owner.StartTime.ToUniversalTime().Ticks.ToString() -and
                    $_.working_directory -eq [IO.Path]::GetFullPath($serverWorkdir) -and
                    $_.profile -eq $gameName -and $_.save_file -eq $activeSave
                })
                if($record.Count -ne 1){
                    throw 'The running game server has no matching active-BIN record. Stop it before launching with play.cmd.'
                }
            }
            if($service.name -eq 'cdnsv'){
                $running=Get-CimInstance Win32_Process -Filter "ProcessId=$($owner.Id)"
                $hasResourceRoot=$running.CommandLine -match '(?:^|\s)-r(?:\s|$)'
                if(-not $hasResourceRoot -or -not $running.CommandLine.Contains($resources)){
                    throw 'The running CDN uses a different resource folder. Stop it before switching clients.'
                }
            }
        }
        $service.name
    }
}
}
$null=@(Get-ActiveServices)
if(-not $CheckOnly -and @(Get-Process -Name Azurepro,$gameName -ErrorAction SilentlyContinue | Where-Object {$_.Path -in $gamePaths}).Count){
    throw 'The game is already running. Close it before using play.cmd.'
}
if($resourceCache.NeedsRename){
    if($CheckOnly){throw 'This client folder holds resources downloaded by the official launcher. Run play.cmd without -CheckOnly to set them aside.'}
    if(-not $SwitchRevision){
        Write-Host "This client folder holds resources downloaded by the official launcher (revision $($resourceCache.ForeignRevisions -join ', '))."
        Write-Host "The local server serves revision $script:JpRevision, so the game cannot use them here and may clear them."
        Write-Host ''
        Write-Host 'play.cmd can set them aside by renaming their folder. Nothing is deleted and the official'
        Write-Host 'game''s settings are not touched. If this folder is also used with the official launcher, it'
        Write-Host 'would download them again unless the folder is renamed back; the steps are written next to the game.'
        if((Read-Host 'Set them aside now? [y/N]') -notmatch '^\s*(y|yes)\s*$'){
            throw 'Nothing was changed. Run play.cmd again and answer y, or use play.cmd -SwitchRevision.'
        }
    }
}
Assert-JpTextResource $client
if(-not $CheckOnly){
    New-Item -ItemType Directory -Path $runtime -Force | Out-Null
    $ownershipLock=Open-AzureServerOwnershipLock $root 15
}
$build=Confirm-JpBuild $root -CheckOnly:$CheckOnly -OwnershipLock $ownershipLock
$diagnosticState.Metadata.build=@{source_sha256=$build.source_sha256;server_sha256=$build.server_sha256;launcher_sha256=$build.launcher_sha256;cdn_sha256=$build.cdn_sha256}
foreach($file in @($patch)+@($services | ForEach-Object {$_.exe})){
    if(-not(Test-Path -LiteralPath $file)){throw "Missing build: $file. Run build.cmd first."}
}
if($CheckOnly){
    if(-not(Test-JpNativeCore $client)){throw 'The official JP core tables need installation. Run play.cmd once without -CheckOnly.'}
    Write-Host 'Client revision, cache, builds and server ports validated. Nothing launched or changed.';return
}
$processRecords=@(Read-ServerRecords)
$active=@(Get-ActiveServices)
if(@(Get-Process -Name Azurepro,$gameName -ErrorAction SilentlyContinue | Where-Object {$_.Path -in $gamePaths}).Count){
    throw 'The game is already running. Close it before using play.cmd.'
}
$currentCache=Get-JpResourceCacheState $client
if(($currentCache.ForeignRevisions -join ',') -ne ($resourceCache.ForeignRevisions -join ',')){
    throw 'The client resource revisions changed while waiting. Run play.cmd again.'
}
if($currentCache.NeedsRename){Rename-JpForeignResources $currentCache $client}
if(Initialize-JpPrivateSettings){Write-Host 'Game settings were copied to a private key for this launcher; the official game keeps its own.'}
New-Item -ItemType Directory -Path $serverWorkdir -Force | Out-Null
$mapTarget=Join-Path $serverWorkdir 'assets/jp/maps'
New-Item -ItemType Directory -Path $mapTarget -Force | Out-Null
Get-ChildItem -LiteralPath $mapSource -File -Filter 'worldmap_*.bin' | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $mapTarget $_.Name) -Force
}
if(-not(Test-JpNativeCore $client)){Install-JpNativeCore $client $root}
@{client=$client} | ConvertTo-Json | Set-Content -LiteralPath $config -Encoding utf8
. (Join-Path $PSScriptRoot 'jp-launcher-backup.ps1')
Restore-JpReplacedLauncher $client $runtime
Copy-Item -LiteralPath $patch -Destination $target -Force
if((Get-Sha256 $target) -ne (Get-Sha256 $patch)){throw 'Installed launcher hash mismatch'}
$started=@()
$game=$null
try{
    foreach($service in $services){
        if($active -contains $service.name){continue}
        $stamp=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
        $launch=@{FilePath=$service.exe;WorkingDirectory=$serverWorkdir;WindowStyle='Hidden';PassThru=$true;RedirectStandardOutput=(Join-Path $diagnosticState.Folder "$($service.name).stdout.log");RedirectStandardError=(Join-Path $diagnosticState.Folder "$($service.name).stderr.log")}
        if($service.name -eq 'cdnsv'){
            $launch.ArgumentList=@('-r',('"'+$resources+'"'))
        }
        $previousSaveFile=$env:AZUREPRO_SAVE_FILE
        try{$env:AZUREPRO_SAVE_FILE=$activeSave;$process=Start-Process @launch}
        finally{$env:AZUREPRO_SAVE_FILE=$previousSaveFile}
        $started+=$process
        $ready=$false
        for($attempt=0;$attempt -lt 50;$attempt++){
            if($process.HasExited){throw "$($service.name) exited; check logs/sessions"}
            $listener=Get-NetTCPConnection -State Listen -LocalPort $service.port -ErrorAction SilentlyContinue | Where-Object {$_.OwningProcess -eq $process.Id}
            if($listener){$ready=$true;break}
            Start-Sleep -Milliseconds 200
        }
        if(-not $ready){throw "$($service.name) did not start listening; check logs/sessions"}
        $processRecords=@($processRecords | Where-Object {$_.path -ne $service.exe})
        $processRecords+=[pscustomobject]@{pid=$process.Id;path=$service.exe;
            started_utc_ticks=$process.StartTime.ToUniversalTime().Ticks.ToString();
            working_directory=[IO.Path]::GetFullPath($serverWorkdir);profile=$gameName;save_file=$activeSave}
    }
    $previousLegacyEnvironment=$env:AZUREPRO_SKIP_MISSING_TABLES
    $previousAccount=$env:AZUREPRO_ACCOUNT
    $previousClientLog=$env:AZUREPRO_LOG_FILE
    try{
        $env:AZUREPRO_SKIP_MISSING_TABLES=$null
        if(-not $env:AZUREPRO_ACCOUNT){
            if(Test-Path -LiteralPath $activeSave){$env:AZUREPRO_ACCOUNT=(Read-SaveBin $activeSave).Account}
            elseif(Test-Path -LiteralPath (Join-Path $serverWorkdir 'store')){$env:AZUREPRO_ACCOUNT=([AzureSaveBin]::Read((New-SaveBinFromDirectory (Join-Path $serverWorkdir 'store')))).Account}
            else{$env:AZUREPRO_ACCOUNT='azure'}
        }
        $env:AZUREPRO_LOG_FILE=Join-Path $diagnosticState.Folder 'launcher.log'
        $game=Start-Process -FilePath $target -WorkingDirectory $client -ArgumentList @('-logFile',('"'+(Join-Path $diagnosticState.Folder 'client-player.log')+'"')) -PassThru
    }finally{$env:AZUREPRO_SKIP_MISSING_TABLES=$previousLegacyEnvironment;$env:AZUREPRO_ACCOUNT=$previousAccount;$env:AZUREPRO_LOG_FILE=$previousClientLog}
    $launchSession=$diagnosticState.Metadata.session
    foreach($record in $processRecords){
        foreach($service in $services){
            if($record.path -ne $service.exe){continue}
            $listener=Get-NetTCPConnection -State Listen -LocalPort $service.port -ErrorAction SilentlyContinue |
                Where-Object {$_.OwningProcess -eq $record.pid} | Select-Object -First 1
            if(-not $listener){continue}
            $owner=Get-Process -Id $record.pid -ErrorAction SilentlyContinue
            if($owner -and $owner.Path -eq $record.path -and $owner.StartTime.ToUniversalTime().Ticks.ToString() -eq $record.started_utc_ticks){
                $record | Add-Member -NotePropertyName play_session -NotePropertyValue $launchSession -Force
            }
        }
    }
    $recordTemp="$processRecordPath.$launchSession.tmp"
    try{
        ConvertTo-Json -InputObject @($processRecords) -Depth 4 | Set-Content -LiteralPath $recordTemp -Encoding utf8
        if(Test-Path -LiteralPath $processRecordPath){[IO.File]::Replace($recordTemp,$processRecordPath,[NullString]::Value)}
        else{[IO.File]::Move($recordTemp,$processRecordPath)}
    }finally{if(Test-Path -LiteralPath $recordTemp){Remove-Item -LiteralPath $recordTemp}}
    $watcher=@('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',
        ('"'+(Join-Path $PSScriptRoot 'stop-servers.ps1')+'"'),
        '-AfterProcess',$game.Id,'-AfterStartedTicks',$game.StartTime.ToUniversalTime().Ticks.ToString(),
        '-GamePath',('"'+$target+'"'),'-Root',('"'+$root+'"'),
        '-DiagnosticsPath',('"'+$diagnosticState.Folder+'"'),'-PlaySession',$launchSession)
    $detached=$false
    try{
        $hidden=New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ShowWindow=[uint16]0}
        $created=Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
            CommandLine=('powershell.exe '+($watcher -join ' '));ProcessStartupInformation=$hidden}
        $detached=($created.ReturnValue -eq 0)
    }catch{}
    if(-not $detached){Start-Process -FilePath 'powershell.exe' -ArgumentList $watcher -WindowStyle Hidden | Out-Null}
    Write-Host 'Servers ready; game launched. The servers stop when the game closes. Logs are in logs/sessions. Run bug-report.cmd after a bug; the official launcher is not changed.'
}catch{
    if($game -and -not $game.HasExited){$game.Kill()}
    foreach($process in $started){if(-not $process.HasExited){$process.Kill()}}
    throw
}

} catch {
    $diagnosticFailure=($_|Out-String)+[Environment]::NewLine+$_.ScriptStackTrace
    throw
} finally {
    if($ownershipLock){$ownershipLock.Dispose()}
    Stop-AzureDiagnostics $diagnosticState $diagnosticFailure
}
