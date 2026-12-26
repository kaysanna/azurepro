param([switch]$CheckOnly,[string]$ClientPath)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'diagnostics.ps1')
$diagnosticState=Start-AzureDiagnostics (Split-Path $PSScriptRoot -Parent) 'build'
$diagnosticFailure=$null
try {
    . (Join-Path $PSScriptRoot 'layout.ps1')
    Initialize-AzureLayout (Split-Path $PSScriptRoot -Parent) -CheckOnly:$CheckOnly
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'jp-build.ps1')
if(-not $CheckOnly){
    . (Join-Path $PSScriptRoot 'stop-servers.ps1')
    $null=New-Item -ItemType Directory -Path (Join-Path $root '.local') -Force
    $ownershipLock=Open-AzureServerOwnershipLock $root 15
    try{
        $running=@(Get-CheckoutServers $root)
        if($running.Count){
            $clientFile=Join-Path $root '.local/client.json'
            if(Test-Path -LiteralPath $clientFile){
                $game=Join-Path ((Get-Content -LiteralPath $clientFile -Raw | ConvertFrom-Json).client) 'Azurepro.exe'
                if(@(Get-Process -Name Azurepro -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $game}).Count){
                    throw 'The game is running on these servers. Close the game, then run build.cmd again.'
                }
            }
            $untracked=@($running | Where-Object {-not $_.Recorded})
            if($untracked.Count){
                $names=($untracked | ForEach-Object {"$($_.Process.ProcessName) (process $($_.Process.Id))"}) -join ', '
                throw "A server from this checkout is running but was not started by play.cmd: $names. Stop it, then run build.cmd again."
            }
            $stopped=@(Stop-RecordedServers $root)
            Write-Host ("Stopped the running servers so they can be rebuilt: " + ($stopped -join ', '))
        }
        Invoke-JpBuild $root -OwnershipLock $ownershipLock
    }finally{$ownershipLock.Dispose()}
}
if(-not $ClientPath){
    $clientRecord=Join-Path $root '.local/client.json'
    if(Test-Path -LiteralPath $clientRecord){$ClientPath=(Get-Content -LiteralPath $clientRecord -Raw|ConvertFrom-Json).client}
}
if($ClientPath){
    $ClientPath=(Resolve-Path -LiteralPath $ClientPath.Trim('"')).Path
    . (Join-Path $PSScriptRoot 'jp-native.ps1')
    Assert-JpNativeClient $ClientPath
    Assert-JpTextResource $ClientPath
}
if($CheckOnly){
    $null=Confirm-JpBuild $root -CheckOnly
}
Write-Host 'Build checks passed.'

} catch {
    $diagnosticFailure=($_|Out-String)+[Environment]::NewLine+$_.ScriptStackTrace
    throw
} finally {
    Stop-AzureDiagnostics $diagnosticState $diagnosticFailure
}
