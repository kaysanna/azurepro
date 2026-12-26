[CmdletBinding(PositionalBinding=$false)]
param(
    [ValidateSet('JP')][string]$Profile='JP',
    [Parameter(Position=0,ValueFromRemainingArguments=$true)][string[]]$Command
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'diagnostics.ps1')
$diagnosticState=Start-AzureDiagnostics (Split-Path $PSScriptRoot -Parent) 'ctl'
$diagnosticFailure=$null
$ownershipLock=$null
try {
    . (Join-Path $PSScriptRoot 'layout.ps1')
    Initialize-AzureLayout (Split-Path $PSScriptRoot -Parent)
$root=Split-Path $PSScriptRoot -Parent
$name='zetsa-gamesv-jp'
$clientName='AzurPromilia'
$work=Join-Path $root '.local/jp-server'
$managedCheckout=Test-Path -LiteralPath (Join-Path $PSScriptRoot 'jp-build.ps1') -PathType Leaf
if($managedCheckout){
    . (Join-Path $PSScriptRoot 'stop-servers.ps1') -Root $root
    $null=New-Item -ItemType Directory -Path (Join-Path $root '.local') -Force
    $ownershipLock=Open-AzureServerOwnershipLock $root 15
}
. (Join-Path $PSScriptRoot 'save-bin.ps1')
$activeSave=Get-ActiveSavePath $root
$isCatalog=(!$Command -or $Command[0] -in @('help','--help','catalog'))
$control=$activeSave+'.ctl'
$readyPath=Join-Path $control 'ready.json'
if(-not $isCatalog -and (Test-Path -LiteralPath $readyPath)){
    $ready=Get-Content -LiteralPath $readyPath -Raw|ConvertFrom-Json
    if($ready.protocol -ne 1 -or [string]$ready.instance -notmatch '^[a-f0-9]{32}$'){throw 'Invalid live CTL endpoint. Restart this checkout server once.'}
    $owner=Get-Process -Id ([int]$ready.pid) -ErrorAction SilentlyContinue
    if($owner){
        $ownerPath=$owner.Path
        if(-not $ownerPath){$ownerPath=(Get-CimInstance Win32_Process -Filter ('ProcessId='+[int]$ready.pid)).ExecutablePath}
        $rootPrefix=[IO.Path]::GetFullPath($root).TrimEnd('\')+'\'
        if(-not $ownerPath -or -not $ownerPath.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($ownerPath) -ne 'zetsa-gamesv-jp.exe'){throw 'Live CTL endpoint does not belong to this checkout. No save was edited.'}
        $id=[guid]::NewGuid().ToString('N')
        $request=Join-Path $control ($id+'.request.json')
        $response=Join-Path $control ($id+'.response.json')
        $temp=Join-Path $control ($id+'.tmp')
        $json=@{instance=[string]$ready.instance;args=@($Command)}|ConvertTo-Json -Depth 5 -Compress
        [IO.File]::WriteAllText($temp,$json,(New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($temp,$request)
        if($ownershipLock){$ownershipLock.Dispose();$ownershipLock=$null}
        $deadline=[DateTime]::UtcNow.AddSeconds(40)
        while(-not (Test-Path -LiteralPath $response)){
            if([DateTime]::UtcNow -ge $deadline -or $owner.HasExited){
                Remove-Item -LiteralPath $request -ErrorAction SilentlyContinue
                throw 'Live CTL response was interrupted. The command may have applied; inspect the result before retrying. No offline edit was attempted.'
            }
            Start-Sleep -Milliseconds 100
        }
        $reply=Get-Content -LiteralPath $response -Raw|ConvertFrom-Json
        Remove-Item -LiteralPath $response
        if($reply.output){Write-Host ([string]$reply.output) -NoNewline}
        if(-not $reply.ok){throw ('Live CTL rejected the command: '+[string]$reply.error)}
        exit 0
    }
}
if(-not $isCatalog){
foreach($running in @(Get-Process -Name $name -ErrorAction SilentlyContinue)){
    $runningPath=$running.Path
    if(-not $runningPath){$runningPath=(Get-CimInstance Win32_Process -Filter ('ProcessId='+$running.Id)).ExecutablePath}
    if($runningPath -and $runningPath.StartsWith(([IO.Path]::GetFullPath($root).TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)){
        throw 'This running server has no live CTL endpoint. Restart it once after installing this update; future CTL commands will apply without closing it.'
    }
}
}
if(Test-Path -LiteralPath $activeSave){$null=Read-SaveBin $activeSave}
$exe=Join-Path $root "zig-out/bin/$name.exe"
$clientConfig=Join-Path $root '.local/client.json'
if($managedCheckout -and ((Test-Path -LiteralPath $clientConfig) -or (Test-Path -LiteralPath (Join-Path $root '.local/build.json')))){
    . (Join-Path $PSScriptRoot 'jp-build.ps1')
    $null=Confirm-JpBuild $root -OwnershipLock $ownershipLock
}
if(-not(Test-Path -LiteralPath $exe)){throw 'Run build.cmd first.'}
if(-not(Test-Path -LiteralPath $work)){New-Item -ItemType Directory -Path $work -Force|Out-Null}
Push-Location $work
try{
    $previousSaveFile=$env:AZUREPRO_SAVE_FILE
    $env:AZUREPRO_SAVE_FILE=$activeSave
    & $exe ctl @Command
    $result=$LASTEXITCODE
}finally{$env:AZUREPRO_SAVE_FILE=$previousSaveFile;Pop-Location}
if($result -ne 0){$diagnosticFailure='CTL exited with code '+$result}; exit $result

} catch {
    $diagnosticFailure=($_|Out-String)+[Environment]::NewLine+$_.ScriptStackTrace
    throw
} finally {
    if($ownershipLock){$ownershipLock.Dispose()}
    Stop-AzureDiagnostics $diagnosticState $diagnosticFailure
}
