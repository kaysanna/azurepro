[CmdletBinding()]
param([string]$Description,[switch]$IncludeLegacyUnityLog)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'project-paths.ps1')
. (Join-Path $PSScriptRoot 'save-bin.ps1')
$id=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
$folder=Join-Path $root ('bug-reports/'+$id)
$null=New-Item -ItemType Directory -Path $folder -Force
$client=$null
$config=Join-Path $root '.local/client.json'
if(Test-Path -LiteralPath $config){try{$client=(Get-Content -LiteralPath $config -Raw|ConvertFrom-Json).client}catch{}}
function Protect-ReportText([string]$Text) {
    foreach($pair in @(@($root,'[Azurepro]'),@($client,'[Client]'),@($env:USERPROFILE,'[User]'))){
        if($pair[0]){foreach($form in @(([string]$pair[0]).Replace('\','\\'),([string]$pair[0]).Replace('\','/'),[string]$pair[0])){$Text=[regex]::Replace($Text,[regex]::Escape($form),[string]$pair[1],[Text.RegularExpressions.RegexOptions]::IgnoreCase)}}
    }
    $Text=[regex]::Replace($Text,'(?im)^(Username|RunAs User|Machine|ComputerName)\s*:.*$','$1: [redacted]')
    $Text=[regex]::Replace($Text,'(?i)[A-Z]:[\\/]+Users[\\/]+[^\\/\s"'']+','[User]')
    $Text=[regex]::Replace($Text,'(?i)(https?://)[^/\s@]+:[^/\s@]+@','$1[redacted]@')
    $Text=[regex]::Replace($Text,'(?i)(https?://[^\s?"''<>]+)\?[^\s"''<>]*','$1?[redacted-query]')
    $Text=[regex]::Replace($Text,'(?im)(\b(?:authorization|proxy-authorization|cookie|set-cookie)\s*[:=]\s*).*','$1[redacted]')
    $Text=[regex]::Replace($Text,'(?i)(["'']?(?:password|passwd|token|access_token|refresh_token|api_key|api-key|client_secret|authorization|proxy-authorization|cookie|set-cookie|open_id|account_id)["'']?\s*[:=]\s*)(?:"[^"\r\n]*"|''[^''\r\n]*''|[^\s,;}]+)','$1[redacted]')
    $Text=[regex]::Replace($Text,'\b(?:glpat-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|AKIA[A-Z0-9]{16})\b','[redacted-token]')
    $Text=[regex]::Replace($Text,'\b(?!127\.0\.0\.1\b)(?:\d{1,3}\.){3}\d{1,3}\b','[IP]')
    return $Text
}
$script:remaining=32MB
$script:items=New-Object 'Collections.Generic.List[object]'
function Add-ReportLog([string]$Source,[string]$Relative,[switch]$PreserveStartup) {
    if(-not(Test-Path -LiteralPath $Source -PathType Leaf)){return}
    $item=Get-Item -LiteralPath $Source
    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){return}
    if($script:remaining -le 0){$script:items.Add(@{file=$Relative;status='omitted-total-limit'});return}
    $stream=$null
    $reader=$null
    try{
        $stream=New-Object IO.FileStream($Source,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $reader=New-Object IO.BinaryReader($stream)
        $length=$stream.Length
        $size=[int][Math]::Min([long]2MB,[Math]::Min($length,$script:remaining))
        $truncated=$length -gt $size
        $startupBytes=0
        $startupText=''
        $tailSize=$size
        $middleMarker="[Middle of log omitted; startup and most recent lines shown.]`r`n"
        if($truncated -and $PreserveStartup -and $size -ge 8KB){
            $startup=$reader.ReadBytes([Math]::Min(256KB,[int]($size/4)))
            $startupBytes=$startup.Length
            $lastLine=[Array]::LastIndexOf($startup,[byte]10)
            if($lastLine -ge 0){$startupText=[Text.Encoding]::UTF8.GetString($startup,0,$lastLine+1)}
            $tailSize-=$startupBytes+[Text.Encoding]::UTF8.GetByteCount($middleMarker)
        }
        if($truncated){[void]$stream.Seek($length-$tailSize,[IO.SeekOrigin]::Begin)}
        $tail=$reader.ReadBytes($tailSize)
        $text=[Text.Encoding]::UTF8.GetString($tail)
        if($startupBytes){
            $firstLine=$text.IndexOf([char]10)
            $text=if($firstLine -ge 0){$text.Substring($firstLine+1)}else{''}
            $text=$startupText+$middleMarker+$text
        }elseif($truncated){$text="[Earlier log bytes omitted; latest 2 MiB or remaining report budget shown.]`r`n"+$text}
        $destination=Join-Path $folder $Relative
        $null=New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
        [IO.File]::WriteAllText($destination,(Protect-ReportText $text),(New-Object Text.UTF8Encoding($false)))
        $captured=$startupBytes+$tail.Length
        $script:remaining-=$captured
        $script:items.Add(@{file=$Relative;source_bytes=$length;included_bytes=$captured;startup_bytes=$startupBytes;truncated=$truncated;tail_only=($truncated -and -not $startupBytes);status='included'})
    }catch{$script:items.Add(@{file=$Relative;status='unreadable';reason=(Protect-ReportText $_.Exception.Message)})}
    finally{if($reader){$reader.Dispose()}elseif($stream){$stream.Dispose()}}
}
function Add-ActiveSave {
    $relative='save/active.bin'
    $source=Get-ActiveSavePath $root
    $directory=Split-Path $source -Parent
    if(-not(Test-Path -LiteralPath $source -PathType Leaf)){return @{file=$relative;status='missing'}}
    $stream=$null
    try{
        foreach($path in @($directory,$source)){
            if((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint){
                return @{file=$relative;status='omitted-linked-save'}
            }
        }
        $stream=New-Object IO.FileStream($source,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $length=$stream.Length
        if($length -gt (64MB+64)){return @{file=$relative;status='omitted-size-limit';source_bytes=$length}}
        $bytes=New-Object byte[] ([int]$length)
        $offset=0
        while($offset -lt $bytes.Length){
            $read=$stream.Read($bytes,$offset,$bytes.Length-$offset)
            if($read -eq 0){throw 'Incomplete save snapshot read'}
            $offset+=$read
        }
        $valid=$true;$validationError=$null
        try{$null=[AzureSaveBin]::Read($bytes)}catch{$valid=$false;$validationError=Protect-ReportText $_.Exception.Message}
        $destination=Join-Path $folder $relative
        $null=New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
        [IO.File]::WriteAllBytes($destination,$bytes)
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}finally{$sha.Dispose()}
        return @{file=$relative;status='included';included_bytes=$bytes.Length;sha256=$hash;valid_save=$valid;validation_error=$validationError;captured_utc=[DateTime]::UtcNow.ToString('o')}
    }catch{return @{file=$relative;status='unreadable';reason=(Protect-ReportText $_.Exception.Message)}}
    finally{if($stream){$stream.Dispose()}}
}
$activeSave=Add-ActiveSave
$script:items.Add($activeSave)
$sessions=Join-Path $root 'logs/sessions'
if(Test-Path -LiteralPath $sessions){
    foreach($session in @(Get-ChildItem -LiteralPath $sessions -Directory|Where-Object {-not($_.Attributes -band [IO.FileAttributes]::ReparsePoint)}|Sort-Object Name -Descending|Select-Object -First 10)){
        foreach($name in @('session.json','command.log','failure.log','game-exit.json','gamesv.stdout.log','gamesv.stderr.log','cdnsv.stdout.log','cdnsv.stderr.log','client-player.log','launcher.log')){
            Add-ReportLog (Join-Path $session.FullName $name) ('sessions/'+$session.Name+'/'+$name) -PreserveStartup:($name -eq 'client-player.log')
        }
    }
}
foreach($pattern in @('gamesv-*.stderr.log','gamesv-*.stdout.log','cdnsv-*.stderr.log','cdnsv-*.stdout.log')){
    foreach($file in @(Get-ChildItem -LiteralPath (Join-Path $root '.local') -Filter $pattern -File -ErrorAction SilentlyContinue|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 2)){
        Add-ReportLog $file.FullName ('previous-layout/'+$file.Name)
    }
}
if($IncludeLegacyUnityLog){
    $playerLog=Join-Path $env:USERPROFILE 'AppData/LocalLow/manjuu/AzurPromilia/Player.log'
    Add-ReportLog $playerLog 'client-fallback/Player.log'
    Add-ReportLog ($playerLog -replace 'Player\.log$','Player-prev.log') 'client-fallback/Player-prev.log'
}
$build=Join-Path $root '.local/build.json'
if(Test-Path -LiteralPath $build){
    try{$b=Get-Content -LiteralPath $build -Raw|ConvertFrom-Json
        @{source_sha256=$b.source_sha256;server_sha256=$b.server_sha256;launcher_sha256=$b.launcher_sha256;cdn_sha256=$b.cdn_sha256}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $folder 'build.json') -Encoding utf8
    }catch{}
}
if($client -and (Test-Path -LiteralPath $client -PathType Container) -and
    -not ((Get-Item -LiteralPath $client).Attributes -band [IO.FileAttributes]::ReparsePoint)){
    $identity=@(foreach($name in @('Azurepro.exe','AzurPromilia.exe','GameAssembly.dll','UnityPlayer.dll','azur-en-patch.dll',
        'hellohowareyoy-cosmetics.dll','version.dll','winhttp.dll','dxgi.dll','dinput8.dll')){
        $path=Join-Path $client $name
        try{
            if(-not(Test-Path -LiteralPath $path -PathType Leaf)){continue}
            $item=Get-Item -LiteralPath $path
            if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 512MB){continue}
            $version=$item.VersionInfo.FileVersion
            if($version -notmatch '^\d{1,12}(?:\.\d{1,12}){1,4}(?:[a-z]\d{1,12})?$'){$version=$null}
            @{name=$name;bytes=$item.Length;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash;version=$version}
        }catch{}
    })
    if($identity.Count){
        @{observed_utc=[DateTime]::UtcNow.ToString('o');scope='configured client files on disk';files=$identity} |
            ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $folder 'client-files.json') -Encoding utf8
    }
}
$commit=$null;$branch=$null
try{
    $gpu=@(Get-CimInstance Win32_VideoController -OperationTimeoutSec 3 -ErrorAction Stop|Select-Object Name,DriverVersion)
    @{gpu=$gpu;os_64bit=[Environment]::Is64BitOperatingSystem}|ConvertTo-Json -Depth 4|Set-Content -LiteralPath (Join-Path $folder 'system.json') -Encoding utf8
}catch{}
try{$git=Get-Command git.exe -ErrorAction SilentlyContinue|Select-Object -First 1;$gitRoot=Get-AzureGitRoot $root;if($git -and $gitRoot){
    $commit=(& $git.Source -c "safe.directory=$gitRoot" -C $root rev-parse HEAD 2>$null|Out-String).Trim()
    $branch=(& $git.Source -c "safe.directory=$gitRoot" -C $root branch --show-current 2>$null|Out-String).Trim()
}}catch{}
@{schema=2;created_utc=[DateTime]::UtcNow.ToString('o');git_commit=$commit;branch=$branch;description=(Protect-ReportText $Description);resource_revision=35166676;game_version='1.0.100.26';windows_version=[Environment]::OSVersion.VersionString;powershell=$PSVersionTable.PSVersion.ToString();files=@($script:items.ToArray());active_save=$activeSave;includes_legacy_unity_logs=[bool]$IncludeLegacyUnityLog;excludes=@('save backups','credentials','environment variables','crash memory dumps');limits=@{sessions=10;per_file_bytes=2MB;total_log_input_bytes=32MB;save_bytes=(64MB+64)}}|ConvertTo-Json -Depth 7|Set-Content -LiteralPath (Join-Path $folder 'report.json') -Encoding utf8
@'
AZUREPRO BUG REPORT
Tell the developer what happened, what you expected, the steps to repeat it,
and approximately when it happened. Attach this entire folder or its ZIP.

Logs are snapshots; the game can stay open. Reproduce the bug before collecting.
Only the latest 10 command sessions and bounded logs are included. Private Unity
logs reserve part of their limit for startup. Known installed client binaries
are identified by hash and file version at report time. Their bytes are excluded.
Use -IncludeLegacyUnityLog for older launchers without a per-session Unity log.
That option includes the shared Unity logs, which may show official-service activity.
The active save is copied unchanged to save/active.bin, including all accounts
and character/Kibo progression. Binary save contents are not text-redacted.
Its hash and validation status are in report.json; invalid saves are retained
for diagnosis too. Missing or unreadable saves are recorded without blocking logs.
Save backups, credentials/config files and memory dumps are not collected.
Known user paths, URL queries and credential fields are redacted from text.
Review the report before sharing; free-form log text may contain other details.
'@ | Set-Content -LiteralPath (Join-Path $folder 'READ-ME.txt') -Encoding utf8
$zip=$folder+'.zip'
Compress-Archive -Path (Join-Path $folder '*') -DestinationPath $zip -CompressionLevel Optimal
Write-Host "Send this ZIP with your bug description: $zip"
Write-Host "Or send this folder: $folder"
