function Initialize-AzureLayout([string]$Root,[switch]$CheckOnly) {
    $Root=[IO.Path]::GetFullPath($Root)
    if((Split-Path $Root -Leaf) -ne 'server'){return}
    $legacy=Split-Path $Root -Parent
    if(-not(Test-Path -LiteralPath (Join-Path $legacy 'build.cmd'))){return}
    $names=@('saves','.local','logs','bug-reports','zig-out','.zig-cache','.direnv','.ctl-backups','store','save.bin','save.bin.lock','.azurepro-store.lock')
    $pending=@($names|Where-Object {Test-Path -LiteralPath (Join-Path $legacy $_)})
    if(-not $pending.Count){return}
    if($CheckOnly){throw 'An old checkout needs a one-time data migration. Close its game/server and run build.cmd without -CheckOnly. Nothing was moved.'}
    foreach($p in @(Get-Process -Name zetsa-gamesv-jp,zetsa-cdnsv -ErrorAction SilentlyContinue)){
        $path=$p.Path
        if(-not $path){try{$path=(Get-CimInstance Win32_Process -Filter ('ProcessId='+$p.Id) -ErrorAction Stop).ExecutablePath}catch{}}
        $prefix=[IO.Path]::GetFullPath((Join-Path $legacy 'zig-out/bin'))+'\'
        if($path -and $path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){throw 'An old checkout server is still running. Close its game/server before migrating.'}
    }
    . (Join-Path $PSScriptRoot 'save-bin.ps1')
    $local=Join-Path $Root '.local'
    $null=New-Item -ItemType Directory -Path $local -Force
    $migrationLock=$null
    try{$migrationLock=[IO.File]::Open((Join-Path $local 'layout-migration.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}catch{throw 'Another command is migrating this checkout. Try again after it finishes.'}
    try{
        $oldSave=Join-Path $legacy 'saves/active.bin'
        $newSave=Join-Path $Root 'saves/active.bin'
        $directSave=Join-Path $legacy 'save.bin'
        $oldStore=Join-Path $legacy '.local/jp-server/store'
        $source=if(Test-Path -LiteralPath $oldSave){$oldSave}elseif(Test-Path -LiteralPath $directSave){$directSave}else{$null}
        $sourceLock=$null;$targetLock=$null;$legacyLock=$null
        try{
            if(Test-Path -LiteralPath $oldStore){$legacyLock=[IO.File]::Open((Join-Path $legacy '.local/jp-server/.azurepro-store.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
            $targetLock=Open-SaveBinLock $newSave
            $targetImage=if(Test-Path -LiteralPath $newSave){Read-SaveBin $newSave}else{$null}
            if($source){
                $sourceLock=Open-SaveBinLock $source
                $sourceImage=Read-SaveBin $source
                if($targetImage -and [Convert]::ToBase64String($sourceImage.Bytes) -ne [Convert]::ToBase64String($targetImage.Bytes)){throw 'Both old and server/saves/active.bin exist with different contents. Both were kept. Export/choose the save you want before retrying; no save was overwritten.'}
                if(-not $targetImage){Write-SaveBinAtomic $newSave $sourceImage.Bytes -RefuseExisting}
                if([Convert]::ToBase64String((Read-SaveBin $source).Bytes) -ne [Convert]::ToBase64String($sourceImage.Bytes)){throw 'Old save changed during migration. Both copies were kept; close other writers and review them.'}
            }elseif(-not $targetImage -and (Test-Path -LiteralPath $oldStore)){
                $bytes=New-SaveBinFromDirectory $oldStore
                Write-SaveBinAtomic $newSave $bytes -RefuseExisting
            }elseif(-not $targetImage -and (Test-Path -LiteralPath (Join-Path $legacy 'store'))){
                throw 'Only a historical manual store was found. Import a compatible official JP save before proceeding; no empty replacement was created.'
            }
        }finally{foreach($lock in @($sourceLock,$targetLock,$legacyLock)){if($lock){$lock.Dispose()}}}
        $archive=Join-Path $local ('layout-backups/'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
        $state=[pscustomobject]@{Source=$legacy;Target=$Root;Archive=$archive;Moved=0;Archived=0}
        foreach($name in $pending){
            $from=Join-Path $legacy $name
            if(-not(Test-Path -LiteralPath $from)){continue}
            $to=if($name -in @('zig-out','store','save.bin','save.bin.lock','.azurepro-store.lock')){Join-Path $archive $name}else{Join-Path $Root $name}
            Move-AzureLegacyEntry $state $from $to
        }
        @{completed_utc=[DateTime]::UtcNow.ToString('o');moved=$state.Moved;archived_conflicts=$state.Archived;history=$archive}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $local 'layout-migration.json') -Encoding utf8
        Write-Host 'Existing save and local data were preserved under server/. Old compiled output and duplicate history are in server/.local/layout-backups/.'
    }finally{$migrationLock.Dispose()}
}
function Move-AzureLegacyEntry($State,[string]$Source,[string]$Target) {
    $Source=[IO.Path]::GetFullPath($Source);$Target=[IO.Path]::GetFullPath($Target)
    if(-not $Source.StartsWith($State.Source+'\',[StringComparison]::OrdinalIgnoreCase) -or $Source.StartsWith($State.Target+'\',[StringComparison]::OrdinalIgnoreCase) -or -not $Target.StartsWith($State.Target+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Migration path escaped the checkout boundary'}
    $item=Get-Item -LiteralPath $Source -Force
    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Migration found a link/junction; keep it intact and move it explicitly before retrying.'}
    if(-not(Test-Path -LiteralPath $Target)){
        $null=New-Item -ItemType Directory -Path (Split-Path $Target -Parent) -Force
        Move-Item -LiteralPath $Source -Destination $Target
        $State.Moved++;return
    }
    if($item.PSIsContainer -and (Get-Item -LiteralPath $Target -Force).PSIsContainer){
        foreach($child in @(Get-ChildItem -LiteralPath $Source -Force)){Move-AzureLegacyEntry $State $child.FullName (Join-Path $Target $child.Name)}
        [IO.Directory]::Delete($Source,$false)
    }else{
        $relative=$Source.Substring($State.Source.Length+1)
        $backup=Join-Path $State.Archive ('duplicates/'+$relative)
        $null=New-Item -ItemType Directory -Path (Split-Path $backup -Parent) -Force
        if(Test-Path -LiteralPath $backup){throw 'Migration recovery target already exists; nothing overwritten'}
        Move-Item -LiteralPath $Source -Destination $backup
        $State.Archived++
    }
}
