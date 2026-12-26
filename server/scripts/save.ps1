[CmdletBinding()]
param([Parameter(Position=0)][ValidateSet('import','export','inspect','new')][string]$Action='inspect',[Parameter(Position=1)][string]$Path)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'diagnostics.ps1')
$diagnosticState=Start-AzureDiagnostics (Split-Path $PSScriptRoot -Parent) 'save'
$diagnosticFailure=$null
try {
    . (Join-Path $PSScriptRoot 'layout.ps1')
    Initialize-AzureLayout (Split-Path $PSScriptRoot -Parent)
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'save-bin.ps1')
$active=Get-ActiveSavePath $root
Assert-SaveToolsOffline
if($Action -eq 'inspect' -and $Path){$target=[IO.Path]::GetFullPath($Path)}else{$target=$active}
if($Action -notin @('import','new') -and -not(Test-Path -LiteralPath $target)){throw 'No active BIN exists yet. Run play.cmd or save.cmd import PATH.'}
$lock=Open-SaveBinLock $target
try{
    if($Action -eq 'new'){
        $records=New-Object 'Collections.Generic.Dictionary[string,byte[]]' ([StringComparer]::Ordinal)
        Write-SaveBinAtomic $active ([AzureSaveBin]::Build($records,'azure'))
        Write-Host 'New empty active BIN created; previous BIN retained in backups.'
    }elseif($Action -eq 'inspect'){
        $image=Read-SaveBin $target
        $accounts=@($image.Records.Keys|Where-Object {$_.StartsWith('account/by-open-id/')}|ForEach-Object {
            $value=[Text.Encoding]::UTF8.GetString($image.Records[$_])
            $_.Substring(19)+'='+([regex]::Match($value,'(?m)^\s*player_id\s*=\s*([0-9]+)\s*$').Groups[1].Value)
        })
        [pscustomobject]@{path=$target;version=1;resource_revision=3075915;preferred_account=$image.Account;accounts_and_player_ids=$accounts;records=$image.Records.Count;bytes=$image.Bytes.Length}|Format-List
    }elseif($Action -eq 'export'){
        if(-not $Path){throw 'Usage: save.cmd export PATH.bin'}
        $image=Read-SaveBin $active
        $output=[IO.Path]::GetFullPath($Path)
        if($output -eq $active){throw 'Export destination must differ from active.bin'}
        $outLock=Open-SaveBinLock $output
        try{Write-SaveBinAtomic $output $image.Bytes -RefuseExisting}finally{$outLock.Dispose()}
        Write-Host "Exported save: $output"
    }else{
        if(-not $Path){throw 'Usage: save.cmd import PATH.bin or LEGACY_STORE_FOLDER'}
        $source=(Resolve-Path -LiteralPath $Path).Path
        if($source -eq $active){throw 'That file is already the active save.'}
        if(Test-Path -LiteralPath $source -PathType Container){$bytes=New-SaveBinFromDirectory $source}
        else{
            $sourceLock=Open-SaveBinLock $source
            try{$bytes=(Read-SaveBin $source).Bytes}finally{$sourceLock.Dispose()}
        }
        Write-SaveBinAtomic $active $bytes
        Write-Host ('Imported active save; preferred account: '+(Read-SaveBin $active).Account)
    }
}finally{$lock.Dispose()}

} catch {
    $diagnosticFailure=($_|Out-String)+[Environment]::NewLine+$_.ScriptStackTrace
    throw
} finally {
    Stop-AzureDiagnostics $diagnosticState $diagnosticFailure
}
