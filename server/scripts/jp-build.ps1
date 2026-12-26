. (Join-Path $PSScriptRoot 'project-paths.ps1')
function Get-JpBuildOutputs([string]$Root) {
    [ordered]@{
        server_sha256=(Join-Path $Root 'zig-out/bin/zetsa-gamesv-jp.exe')
        cdn_sha256=(Join-Path $Root 'zig-out/bin/zetsa-cdnsv.exe')
        launcher_sha256=(Join-Path $Root 'client-patch/zig-out/bin/Azurepro.exe')
        english_sha256=(Join-Path $Root 'client-patch/zig-out/bin/azur-en-patch.dll')
    }
}
function Get-JpBuildReceiptPath([string]$Root) { Join-Path $Root '.local/build.json' }
function Get-JpSourceHash([string]$Root) {
    $inputs=@('build.zig','build.zig.zon','gamesv','cdnsv','common','proto','assets','scripts','client-patch')
    $paths=@()
    $git=Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
    $gitRoot=Get-AzureGitRoot $Root
    if($git -and $gitRoot){
        $paths=@(& $git.Source -c "safe.directory=$gitRoot" -C $Root ls-files --cached --others --exclude-standard -- @inputs)
        if($LASTEXITCODE -ne 0){throw 'Could not inventory source inputs for the build'}
    } else {
        foreach($inputPath in $inputs){
            $path=Join-Path $Root $inputPath
            if(-not(Test-Path -LiteralPath $path)){continue}
            $paths+=@(Get-ChildItem -LiteralPath $path -File -Recurse|Where-Object {$_.FullName -notmatch '[\\/](?:\.git|\.zig-cache|zig-out|\.local|__pycache__)[\\/]'}|ForEach-Object {$_.FullName.Substring($Root.Length+1).Replace('\','/')})
        }
    }
    $edits='client-patch/en-patch/.local/chs/edits.bin'
    if(Test-Path -LiteralPath (Join-Path $Root $edits)){$paths+=$edits}
    $filtered=[string[]]@($paths|Where-Object {
        $_ -notmatch '^assets/saves/' -and $_ -notmatch '(?:^|/)README(?:\.[^/]*)?$' -and $_ -notlike 'scripts/test-*'
    })
    $ordered=[Collections.Generic.SortedSet[string]]::new($filtered,[StringComparer]::Ordinal)
    if(-not ('AzureproBuild.SourceHashV1' -as [type])){
        Add-Type -Path (Join-Path $PSScriptRoot 'source-hash.cs')
    }
    [AzureproBuild.SourceHashV1]::Compute($Root,[string[]]@($ordered))
}

function Get-JpBuild([string]$Root) {
    $receipt=Get-JpBuildReceiptPath $Root
    if(-not(Test-Path -LiteralPath $receipt)){throw 'The servers and launcher have not been built yet.'}
    try{$build=Get-Content -LiteralPath $receipt -Raw|ConvertFrom-Json}catch{throw 'The build record is damaged.'}
    if(-not $build.source_sha256 -or $build.source_sha256 -cne (Get-JpSourceHash $Root)){throw 'The source changed since the last build.'}
    $outputs=Get-JpBuildOutputs $Root
    foreach($key in $outputs.Keys){
        $path=$outputs[$key]
        if(-not $build.$key -or -not(Test-Path -LiteralPath $path) -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $build.$key){throw "A built file is missing or changed: $path."}
    }
    return $build
}

function Find-JpZig {
    $requiredVersion='0.16.0'
    $active=Get-Command zig.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
    $installed=Join-Path $env:LOCALAPPDATA "Azurepro\zig\$requiredVersion\zig.exe"
    foreach($candidate in @($active.Source,$installed,(Join-Path $env:USERPROFILE '.zvm\0.16.0\zig.exe'))){
        if(-not $candidate -or -not(Test-Path -LiteralPath $candidate -PathType Leaf)){continue}
        try{$version=& $candidate version 2>$null}catch{continue}
        if($LASTEXITCODE -eq 0 -and "$version".Trim() -eq $requiredVersion){return $candidate}
    }
    throw "Zig $requiredVersion is required. Run 'install zig.cmd' in the server folder."
}

function Invoke-JpInstall([string]$Root,[string]$Zig,[string[]]$Folders) {
    if(-not ('AzureproBuild.BuildJob' -as [type])){
        Add-Type -Path (Join-Path $PSScriptRoot 'build-job.cs')
    }
    $jobs=@()
    $group=[AzureproBuild.BuildJob]::new()
    try {
        foreach($folder in $Folders){
            $name=if($folder -eq $Root){'servers'}else{'launcher'}
            Write-Host "Building $name..."
            $p=$group.Start($folder,$Zig)
            $jobs+=[pscustomobject]@{
                Process=$p; Name=$name; Folder=$folder; Done=$false
                Out=$p.StandardOutput.ReadToEndAsync()
                Err=$p.StandardError.ReadToEndAsync()
            }
        }
        $failures=@()
        $pending=$jobs.Count
        while($pending){
            foreach($job in $jobs){
                $p=$job.Process
                if($job.Done -or -not $p.HasExited -or -not $job.Out.IsCompleted -or -not $job.Err.IsCompleted){continue}
                $job.Done=$true
                $pending--
                foreach($stream in @($job.Out,$job.Err)){
                    $message=$stream.GetAwaiter().GetResult()
                    if($message){Write-Host $message.TrimEnd()}
                }
                if($p.ExitCode -ne 0){
                    Write-Host "$($job.Name) failed with exit code $($p.ExitCode)."
                    $failures+=$job.Folder
                }else{
                    Write-Host ('{0} ready in {1:N1}s.' -f $job.Name,($p.ExitTime-$p.StartTime).TotalSeconds)
                }
            }
            if($pending){Start-Sleep -Milliseconds 50}
        }
        if($failures){throw "Build failed: $($failures -join ', ')"}
    } finally {
        try{$group.Dispose()}finally{foreach($job in $jobs){$job.Process.Dispose()}}
    }
}

function Invoke-JpBuild([string]$Root,[IO.Stream]$OwnershipLock) {
    if($OwnershipLock){
        Invoke-JpBuildCore $Root
        return
    }
    . (Join-Path $PSScriptRoot 'stop-servers.ps1') -Root $Root
    $null=New-Item -ItemType Directory -Path (Join-Path $Root '.local') -Force
    $lock=Open-AzureServerOwnershipLock $Root 15
    try{Invoke-JpBuildCore $Root}finally{$lock.Dispose()}
}

function Invoke-JpBuildCore([string]$Root) {
    $zig=Find-JpZig
    $outputs=Get-JpBuildOutputs $Root
    foreach($path in @($outputs['server_sha256'],$outputs['cdn_sha256'])){
        if(@(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($path)) -ErrorAction SilentlyContinue|Where-Object {$_.Path -eq $path}).Count){
            throw 'The servers need rebuilding but are running. Close the game and its servers, then try again.'
        }
    }
    $before=Get-JpSourceHash $Root
    $folders=@($Root,(Join-Path $Root 'client-patch'))
    if([Environment]::ProcessorCount -ge 4 -and $env:AZUREPRO_SERIAL_BUILD -ne '1'){Invoke-JpInstall $Root $zig $folders}
    else{foreach($folder in $folders){Invoke-JpInstall $Root $zig @($folder)}}
    if((Get-JpSourceHash $Root) -cne $before){throw 'The source changed while it was being built. Run build.cmd again.'}
    $record=[ordered]@{source_sha256=$before}
    foreach($key in $outputs.Keys){$record[$key]=(Get-FileHash -LiteralPath $outputs[$key] -Algorithm SHA256).Hash}
    $receipt=Get-JpBuildReceiptPath $Root
    $null=New-Item -ItemType Directory -Path (Split-Path $receipt -Parent) -Force
    $tmp=$receipt+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($tmp,($record|ConvertTo-Json),[Text.Encoding]::UTF8)
        if([IO.File]::Exists($receipt)){[IO.File]::Replace($tmp,$receipt,[NullString]::Value)}
        else{[IO.File]::Move($tmp,$receipt)}
    }finally{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}

function Confirm-JpBuild([string]$Root,[switch]$CheckOnly,[IO.Stream]$OwnershipLock) {
    try{return Get-JpBuild $Root}catch{
        if($CheckOnly){throw "$($_.Exception.Message) Run build.cmd, or play.cmd without -CheckOnly."}
        Write-Host "$($_.Exception.Message) Building now..."
        Invoke-JpBuild $Root -OwnershipLock $OwnershipLock
        return Get-JpBuild $Root
    }
}
