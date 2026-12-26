function Get-JpLauncherReceiptPath([string]$Client,[string]$Runtime) {
    $path=[IO.Path]::GetFullPath($Client).TrimEnd('\','/').ToLowerInvariant()
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$key=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($path))).Replace('-','')}
    finally{$sha.Dispose()}
    return Join-Path $Runtime ("official-launchers/"+$key+".json")
}

function Get-JpOriginalLauncherBackup([string]$Client,[string]$Runtime) {
    $receipt=Get-JpLauncherReceiptPath $Client $Runtime
    if(-not(Test-Path -LiteralPath $receipt -PathType Leaf)){
        throw 'No original launcher is recorded for this client folder. Use the official launcher to repair this folder.'
    }
    $record=Get-Content -LiteralPath $receipt -Raw|ConvertFrom-Json
    if($record.client -ne [IO.Path]::GetFullPath($Client) -or $record.sha256 -notmatch '^[A-Fa-f0-9]{64}$'){
        throw 'The original launcher receipt does not match this client folder.'
    }
    $hash=$record.sha256
    $backup=Join-Path $Runtime ("AzurPromiliaJP-"+$hash+".exe")
    if(-not(Test-Path -LiteralPath $backup -PathType Leaf) -or
       (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $hash -or
       -not (Get-Item -LiteralPath $backup).VersionInfo.FileVersion){
        throw 'The recorded original launcher backup is missing, damaged, or unversioned.'
    }
    return $backup
}

function Restore-JpReplacedLauncher([string]$Client,[string]$Runtime) {
    $target=Join-Path $Client 'AzurPromilia.exe'
    if(-not(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-Item -LiteralPath $target).VersionInfo.FileVersion){return}
    try{
        Copy-Item -LiteralPath (Get-JpOriginalLauncherBackup $Client $Runtime) -Destination $target -Force
        Write-Host 'Put the official AzurPromilia.exe back; Azurepro now uses its own Azurepro.exe.'
    }catch{
        Write-Warning "AzurPromilia.exe is still the one from an earlier Azurepro version: $($_.Exception.Message)"
    }
}
