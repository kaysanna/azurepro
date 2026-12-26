param(
    [string]$Source,
    [string]$To,
    [string]$CatalogDirectory,
    [string]$ChsTables,
    [switch]$WorkingTree,
    [switch]$Commit,
    [switch]$SkipCatalog,
    [switch]$SkipBuild,
    [string]$Repository,
    [switch]$Force
)
$ErrorActionPreference='Stop'
$patchBranch='weewoo'
if(-not $To){$To=$patchBranch}
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'layout.ps1')
Initialize-AzureLayout $root
. (Join-Path $PSScriptRoot 'project-paths.ps1')
$repositoryRoot=Get-AzureGitRoot $root
$vendorRelative='client-patch/en-patch'
$vendor=Join-Path $root 'client-patch\en-patch'
$provenancePath=Join-Path $vendor 'PROVENANCE.json'
$local=Join-Path $root '.local'

function Invoke-Git([string]$Folder,[string[]]$Arguments){
    $safe=if($Folder -eq $root){$repositoryRoot}else{$Folder}
    $output=& git -c "safe.directory=$safe" -C $Folder @Arguments 2>$null
    if($LASTEXITCODE -ne 0){return $null}
    return ("$($output -join "`n")").Trim()
}
function Find-Zig{
    $onPath=Get-Command zig.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    foreach($candidate in @($onPath.Source,(Join-Path $env:USERPROFILE '.zvm\0.16.0\zig.exe'),(Join-Path $env:LOCALAPPDATA 'Azurepro\zig\0.16.0\zig.exe'))){
        if($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)){return $candidate}
    }
    return $null
}
function Find-Python{
    if(Get-Command python -ErrorAction SilentlyContinue){return @('python')}
    if(Get-Command py -ErrorAction SilentlyContinue){return @('py','-3')}
    return $null
}
function Get-PackagePaths([string]$Folder){
    $manifest=Get-Content -LiteralPath (Join-Path $Folder 'build.zig.zon') -Raw
    $match=[regex]::Match($manifest,'\.paths\s*=\s*\.\{(?<list>[^}]*)\}')
    if(-not $match.Success){throw 'The patch''s build.zig.zon has no .paths list.'}
    $paths=@([regex]::Matches($match.Groups['list'].Value,'"([^"]+)"') | ForEach-Object {$_.Groups[1].Value})
    if(-not $paths.Count){throw 'The patch''s build.zig.zon lists no package paths.'}
    foreach($path in $paths){
        if($path -match '^[\\/]|\.\.|:'){throw "Unexpected package path in the patch's build.zig.zon: $path"}
        if(-not(Test-Path -LiteralPath (Join-Path $Folder $path))){throw "The patch is missing a path its package lists: $path"}
    }
    return $paths
}
$excludedPaths=@('assets/launcher','src/english.bin','src/english-native.bin','vendor/3dmloader')

function Test-PatchExclusion([string]$Relative){
    foreach($excluded in $excludedPaths){
        if($Relative -eq $excluded -or $Relative.StartsWith("$excluded/",[StringComparison]::OrdinalIgnoreCase)){return $true}
    }
    return $false
}

$legacyStub=$null
if((Test-PatchExclusion 'src/english.bin') -or (Test-PatchExclusion 'src/english-native.bin')){
    $legacyStub=@'
const unsupported = @compileError("CB2 catalogs are excluded from Azurepro 1.1. Use the bilingual en_patch.catalog API.");
pub const lookup = unsupported;
pub const lookupNative = unsupported;
pub const lookupTable = unsupported;
pub const isCloseLabel = unsupported;
pub const closeLabel = unsupported;
'@
    $legacyStub=$legacyStub.Replace("`r`n","`n")+"`n"
}

function Copy-PatchPath([string]$Relative){
    $Relative=$Relative.Replace('\','/').TrimEnd('/')
    if(Test-PatchExclusion $Relative){return}
    $sourcePath=Join-Path $stage $Relative
    $target=Join-Path $vendor $Relative
    if($excludedPaths -like "$Relative/*"){
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        foreach($child in Get-ChildItem -LiteralPath $sourcePath -Force){
            Copy-PatchPath "$Relative/$($child.Name)"
        }
    }else{
        New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force | Out-Null
        Copy-Item -LiteralPath $sourcePath -Destination $target -Recurse -Force
    }
}

function Assert-NoExcludedInputs([string]$Folder){
    $prefix=[IO.Path]::GetFullPath($Folder).TrimEnd('\','/')+'\'
    $literal='//[^\r\n]*|(?<call>@embedFile|@import|\b\w+\.path)\s*\(\s*"(?<path>[^"\r\n]+)"'
    foreach($file in Get-ChildItem -LiteralPath $Folder -Filter '*.zig' -Recurse -File){
        $text=[IO.File]::ReadAllText($file.FullName)
        foreach($ref in [regex]::Matches($text,$literal)){
            if(-not $ref.Groups['call'].Success){continue}
            $base=if($ref.Groups['call'].Value.EndsWith('.path')){$Folder}else{$file.DirectoryName}
            $path=[IO.Path]::GetFullPath((Join-Path $base $ref.Groups['path'].Value))
            if(-not $path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){continue}
            $relative=$path.Substring($prefix.Length).Replace('\','/')
            if(Test-PatchExclusion $relative){
                throw "$($file.Name) references excluded input '$relative'. Review the 1.1 exclusions and rerun without -SkipBuild."
            }
        }
    }
}

function Clear-PatchScratch([string]$Folder){
    if(-not(Test-Path -LiteralPath $Folder)){return}
    $item=Get-Item -LiteralPath $Folder -Force
    if(-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
       $item.Parent.FullName -ne [IO.Path]::GetFullPath($local) -or $item.Name -notin 'en-patch-stage','en-patch-previous'){
        throw "Unexpected patch scratch path: $Folder"
    }
    Remove-Item -LiteralPath $item.FullName -Recurse -Force
}
function Get-CatalogHashes([string]$Folder){
    return (Get-ChildItem -LiteralPath (Join-Path $Folder 'src') -Filter '*-jp.bin' | Sort-Object Name |
        ForEach-Object {(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}) -join ' '
}

function Write-BetaEntry([string]$InputFile,[string]$OutputFile,[hashtable]$Changes){
    $body=[IO.File]::ReadAllText($InputFile)
    foreach($old in $Changes.Keys){
        if($body.IndexOf($old) -lt 0 -or $body.IndexOf($old) -ne $body.LastIndexOf($old)){
            throw "The 1.1 integration needs review in $InputFile ($old)."
        }
        $body=$body.Replace($old,$Changes[$old])
    }
    [IO.File]::WriteAllText($OutputFile,$body,[Text.UTF8Encoding]::new($false))
}
function Install-BetaPackage([string]$Original,[string]$Target,[string]$Data){
    foreach($path in 'config.zon','src/root.zig','src/proxy-jp.zig','src/ui_english.zig','src/text_compatibility.zig'){
        Copy-Item -LiteralPath (Join-Path $Original $path) -Destination (Join-Path $Target $path) -Force
    }
    Write-BetaEntry "$Target/src/root.zig" "$Target/src/root-1.1.zig" @{
        'catalog_jp.tableText(table, source,'='catalog_jp.tableTextAt(table, key, source,'
        'catalog_jp.tableText(group, source,'='catalog_jp.tableTextAt(group, key, source,'
    }
    Write-BetaEntry "$Target/src/proxy-jp.zig" "$Target/src/proxy-1.1.zig" @{
        '@import("root.zig")'='@import("root-1.1.zig")'
    }
    Write-BetaEntry "$Target/build.zig" "$Target/build.zig" @{
        'b.path("src/root.zig")'='b.path("src/root-1.1.zig")'
        'b.path("src/proxy-jp.zig")'='b.path("src/proxy-1.1.zig")'
    }
    Write-BetaEntry "$Target/src/jp_language.zig" "$Target/src/jp_language.zig" @{
        'else utf16("Japanese")'='else utf16("Simplified Chinese")'
    }
    if($legacyStub){
        [IO.File]::WriteAllText("$Target/src/english.zig",$legacyStub,[Text.UTF8Encoding]::new($false))
    }
    if((Get-FileHash "$Target/src/english-chs.bin").Hash -ne $mapHash){
        throw 'The packaged Chinese catalog changed during installation.'
    }
    if($editHash){
        $dest=Join-Path $Target '.local/chs'
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        Copy-Item -LiteralPath "$Data/edits.bin" -Destination $dest
        if((Get-FileHash "$dest/edits.bin").Hash -ne $editHash){
            throw 'Personal edits changed during the update. Please retry.'
        }
    }
}

if(-not(Get-Command git -ErrorAction SilentlyContinue)){throw 'git is needed to update the English patch.'}
$provenance=$null
if(Test-Path -LiteralPath $provenancePath){$provenance=Get-Content -LiteralPath $provenancePath -Raw | ConvertFrom-Json}
$recorded=if($Repository){$Repository}elseif($provenance){$provenance.repository}else{$null}
if(-not $Source){$Source=$recorded}
if(-not $Source){throw 'There is no PROVENANCE.json to name the patch repository yet. Pass -Source <folder or address>.'}
if(-not $recorded){throw 'Name the patch repository''s address with -Repository <address>; it is recorded in PROVENANCE.json.'}
if(-not $Force -and (Test-Path -LiteralPath $vendor)){
    $edited=Invoke-Git $root @('status','--porcelain','--',$vendorRelative)
    if($null -eq $edited){throw 'Cannot inspect the Azurepro patch working tree.'}
    if($edited){
        throw "client-patch\en-patch has files edited in place, which an update would replace:`n$($edited -join "`n")`nMove the change to the patch repository, or pass -Force to discard it."
    }
}
$currentData=[IO.Path]::GetFullPath((Join-Path $vendor '.local/chs'))
if(-not $CatalogDirectory){
    $sibling=Join-Path (Split-Path (Split-Path $root -Parent) -Parent) 'azur-en-patch-weewoo/.local/chs'
    if((Test-Path -LiteralPath $Source -PathType Container -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath "$Source/.local/chs/coverage.json")){
        $CatalogDirectory=Join-Path $Source '.local/chs'
    }elseif(Test-Path -LiteralPath "$sibling/coverage.json"){
        $CatalogDirectory=$sibling
    }else{$CatalogDirectory=$currentData}
}
if(Test-Path -LiteralPath $CatalogDirectory -PathType Container){
    $CatalogDirectory=(Resolve-Path -LiteralPath $CatalogDirectory).Path
}elseif($CatalogDirectory -ne $currentData){
    throw "Catalog directory not found: $CatalogDirectory"
}
function Get-EditHash([string]$Folder){
    $path=Join-Path $Folder 'edits.bin'
    if(Test-Path -LiteralPath $path){
        if((Get-Item -LiteralPath $path).Length -lt 12){throw 'The local edit catalog is incomplete.'}
        return (Get-FileHash -LiteralPath $path).Hash
    }
}
$editHash=Get-EditHash $CatalogDirectory
$localCurrent=$editHash -eq (Get-EditHash $currentData)

New-Item -ItemType Directory -Path $local -Force | Out-Null

if($WorkingTree){
    if(-not(Test-Path -LiteralPath (Join-Path $Source 'build.zig.zon'))){throw '-WorkingTree needs -Source <folder> pointing at a checkout of the patch repository.'}
    $stage=(Resolve-Path -LiteralPath $Source).Path
    $revision=Invoke-Git $stage @('rev-parse','HEAD')
    $subject=Invoke-Git $stage @('log','-1','--format=%s')
    $date=Invoke-Git $stage @('log','-1','--format=%cI')
    $uncommitted=[bool](Invoke-Git $stage @('status','--porcelain'))
    $catalog='as found in the working tree'
    Write-Host "English patch: copying the working tree of $stage (at $($revision.Substring(0,7))$(if($uncommitted){', with uncommitted changes'}))."
}else{
    $cache=Join-Path $local 'en-patch-source'
    if((Test-Path -LiteralPath (Join-Path $cache '.git')) -and (Invoke-Git $cache @('config','--get','remote.origin.url')) -ne $Source){
        & git -C $cache remote set-url origin $Source
        if($LASTEXITCODE -ne 0){throw 'Could not select the requested English patch source.'}
    }
    if(-not(Test-Path -LiteralPath (Join-Path $cache '.git'))){
        Write-Host "Fetching the English patch repository from $Source ..."
        & git clone --quiet --no-checkout $Source $cache
        if($LASTEXITCODE -ne 0){throw "The patch repository could not be fetched from $Source."}
    }else{
        & git -C $cache fetch --quiet --prune origin '+refs/heads/*:refs/remotes/origin/*'
        if($LASTEXITCODE -ne 0){throw "The patch repository could not be reached at $Source. The copy in azurepro is unchanged."}
    }
    $revision=$null
    $names=@("refs/remotes/origin/$To")
    if($To -ne $patchBranch){$names+=$To}
    foreach($name in $names){
        $revision=Invoke-Git $cache @('rev-parse','--verify','--quiet',"$name^{commit}")
        if($revision){break}
    }
    if(-not $revision){throw "The patch repository has no commit named '$To'."}
    $subject=Invoke-Git $cache @('log','-1','--format=%s',$revision)
    $date=Invoke-Git $cache @('log','-1','--format=%cI',$revision)
    $uncommitted=$false
    $previous=if($provenance -and -not $provenance.uncommitted){$provenance.commit}else{$null}
    Write-Host "English patch: $(if($previous){$previous.Substring(0,7)}else{'(none)'}) -> $($revision.Substring(0,7))  $subject"
    if($previous -and (Invoke-Git $cache @('cat-file','-e',"$previous^{commit}")) -ne $null){
        $new=Invoke-Git $cache @('log','--oneline','--no-decorate',"$previous..$revision")
        if($new){Write-Host 'New in the patch:';$new -split "`n" | ForEach-Object {Write-Host "  $_"}}
    }
    $stage=Join-Path $local 'en-patch-stage'
    Clear-PatchScratch $stage
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $windowsTar=Join-Path $env:SystemRoot 'System32\tar.exe'
    if(Test-Path -LiteralPath $windowsTar){
        $archive=Join-Path $local 'en-patch-stage.tar'
        & git -C $cache archive --format=tar -o $archive $revision
        if($LASTEXITCODE -ne 0){throw 'The patch could not be exported from its repository.'}
        & $windowsTar -xf $archive -C $stage
        if($LASTEXITCODE -ne 0){throw 'The exported patch could not be unpacked.'}
    }else{
        $archive=Join-Path $local 'en-patch-stage.zip'
        & git -C $cache archive --format=zip -o $archive $revision
        if($LASTEXITCODE -ne 0){throw 'The patch could not be exported from its repository.'}
        Expand-Archive -LiteralPath $archive -DestinationPath $stage -Force
    }
    Remove-Item -LiteralPath $archive -Force
    $catalog='as committed'
    $python=@(if(-not $SkipCatalog){Find-Python})
    if($python.Count){
        $before=Get-CatalogHashes $stage
        Push-Location $stage
        try{
            $arguments=@($python | Select-Object -Skip 1)+@('tools/build-english-catalog.py','--jp')
            & $python[0] @arguments | Out-Null
            if($LASTEXITCODE -ne 0){throw 'The catalogs could not be compiled from the patch''s translation files.'}
        }finally{Pop-Location}
        if((Get-CatalogHashes $stage) -eq $before){$catalog='recompiled from the translations; identical to the committed ones'}
        else{
            $catalog='recompiled from the translations; the committed ones were out of date'
            Write-Host 'Note: the catalogs committed in the patch repository were out of date; the recompiled ones are used.'
        }
    }elseif(-not $SkipCatalog){
        Write-Host 'Python was not found: the catalogs committed in the patch repository are used as they are.'
    }
}
if(-not (Test-Path -LiteralPath "$stage/tools/chs/import_map.py") -or
   -not ([IO.File]::ReadAllText("$stage/src/english-jp.zig").Contains('pub fn tableTextAt('))){
    throw "The selected English patch lacks weewoo CHS support. No changes were installed."
}
function Get-TranslationHash([string]$Path){
    $text=[IO.File]::ReadAllText($Path).Replace("`r`n","`n")
    $hash=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','')}
    finally{$hash.Dispose()}
}
$report=Get-Content -LiteralPath "$stage/src/english-chs.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$mapHash=(Get-FileHash -LiteralPath "$stage/src/english-chs.bin").Hash
$client=Get-Content -LiteralPath "$root/assets/jp/revision.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedBuild="$($client.game_version) / $($client.table_revision)"
$expectedInputs=@{
    beta_translations=(Get-TranslationHash "$stage/tools/chs/beta_translations.json")
    local_review=(Get-TranslationHash "$stage/tools/chs/reviewed.json")
    jp_base=(Get-FileHash "$stage/src/english-jp.bin").Hash
    jp_native=(Get-FileHash "$stage/src/english-native-jp.bin").Hash
}
function Test-ChsReport($Info){
    if($Info.build -ne $expectedBuild){return $false}
    foreach($key in $expectedInputs.Keys){
        if($Info.input.$key -ne $expectedInputs[$key]){return $false}
    }
    return $true
}
if(-not (Test-ChsReport $report) -or $mapHash -ne $report.input.chs_catalog -or
   (Get-Item "$stage/src/english-chs.bin").Length -le 12){
    throw "Invalid or stale packaged CHS map for $expectedBuild. Regenerate with import_map.py --bundle in weewoo."
}
$localCurrent=$localCurrent -and (Test-Path -LiteralPath "$vendor/src/english-chs.bin") -and
    ((Get-FileHash -LiteralPath "$vendor/src/english-chs.bin").Hash -eq $mapHash)
if($ChsTables){
    $configPath=Join-Path $CatalogDirectory 'paths.json'
    if($SkipCatalog -or -not (Test-Path -LiteralPath $configPath)){
        throw "Need a matching weewoo map for $expectedBuild. Reimport with the selected patch or provide -CatalogDirectory with paths.json and enable catalog builds."
    }
    $config=Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if($ChsTables){$config.chs=(Resolve-Path -LiteralPath $ChsTables).Path}
    $python=@(Find-Python)
    if(-not $python.Count){throw 'Python is required to refresh the Simplified Chinese map.'}
    $fresh=Join-Path $stage '.local/azurepro-import'
    if($WorkingTree){$fresh=Join-Path $local 'en-patch-working-import'}
    Write-Host "Rebuilding Simplified Chinese for $expectedBuild with $($revision.Substring(0,7)) ..."
    $arguments=@($python | Select-Object -Skip 1)+@('-B','-X','utf8',"$stage/tools/chs/import_map.py",
        '--project',$repositoryRoot,'--game',$config.game,'--kibo',$config.kibo,'--patch',$stage,
        '--chs',$config.chs,'--jp',$config.jp,'--out',$fresh)
    & $python[0] @arguments | Out-Null
    if($LASTEXITCODE){throw "CHS import failed for $expectedBuild. Check paths.json and use -ChsTables <matching all-tables.zip> after a game update."}
    $report=Get-Content -LiteralPath "$fresh/coverage.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    if((Get-FileHash -LiteralPath "$fresh/english-chs.bin").Hash -ne $mapHash){throw "Editor import differs from the packaged map."}
    if(-not (Test-ChsReport $report) -or $mapHash -ne $report.input.chs_catalog){
        throw "Generated map does not match $expectedBuild and the selected translations."
    }
    $config.project=$repositoryRoot
    [IO.File]::WriteAllText("$fresh/paths.json",($config | ConvertTo-Json),[Text.UTF8Encoding]::new($false))
    foreach($file in 'textmap.sqlite','paths.json','english-chs.bin','coverage.json'){
        $target=Join-Path $CatalogDirectory $file
        $tmp="$target.new-$([guid]::NewGuid())"
        Copy-Item -LiteralPath "$fresh/$file" -Destination $tmp
        Move-Item -LiteralPath $tmp -Destination $target -Force
    }
}
if($legacyStub -and (-not (Test-Path -LiteralPath "$vendor/src/english.zig") -or
   [IO.File]::ReadAllText("$vendor/src/english.zig").Replace("`r`n","`n") -cne $legacyStub)){
    $localCurrent=$false
}
if($null -eq $provenance.excludedPaths -or
   (Compare-Object -ReferenceObject @($provenance.excludedPaths) -DifferenceObject $excludedPaths)){
    $localCurrent=$false
}
foreach($excluded in $excludedPaths){
    if(Test-Path -LiteralPath (Join-Path $vendor $excluded)){$localCurrent=$false}
}
if(-not $WorkingTree -and -not $Force -and $previous -eq $revision -and $localCurrent -and $provenance.branch -eq $patchBranch){
    Write-Host "English patch $($revision.Substring(0,7)) and Simplified Chinese catalog are current for $expectedBuild."
    return
}

$paths=@(Get-PackagePaths $stage)
$zig=Find-Zig
if(-not $SkipBuild){
    if(-not $zig){throw "Zig 0.16.0 is required to check the patch. Run 'install zig.cmd', or use -SkipBuild."}
    if(-not $WorkingTree){
        Push-Location $stage
        try{
            & $zig build test -j3
            if($LASTEXITCODE -ne 0){throw 'The patch fails its own catalog checks. The copy in azurepro is unchanged.'}
        }finally{Pop-Location}
    }
}

$backup=Join-Path $local 'en-patch-previous'
Clear-PatchScratch $backup
if(Test-Path -LiteralPath $vendor){Move-Item -LiteralPath $vendor -Destination $backup}
try{
    New-Item -ItemType Directory -Path $vendor -Force | Out-Null
    foreach($path in $paths){Copy-PatchPath $path}
    if($CatalogDirectory.TrimEnd('\','/') -eq $currentData){$CatalogDirectory=Join-Path $backup '.local/chs'}
    Install-BetaPackage $backup $vendor $CatalogDirectory
    if($SkipBuild){
        Assert-NoExcludedInputs $vendor
        Write-Warning 'No compilation or tests were run (-SkipBuild). Only literal references to excluded inputs were checked. Build and test before publishing.'
    }
    $record=[ordered]@{
        about='A copy of the English patch package, replaced as a whole by update-en-patch.cmd. Do not edit it here: change the patch in its own repository.'
        repository=$recorded
        branch=$patchBranch
        integration='1.1 beta entry points and UI compatibility from Azurepro. Bundled CHS catalog with optional local edits.'
        commit=$revision
        committed=$date
        subject=$subject
        uncommitted=$uncommitted
        catalogs=$catalog
        paths=$paths
        excludedPaths=$excludedPaths
    }
    [IO.File]::WriteAllText($provenancePath,(($record | ConvertTo-Json -Depth 4)+"`n"),(New-Object Text.UTF8Encoding $false))
    if(-not $SkipBuild){
        Push-Location (Join-Path $root 'client-patch')
        try{
            & $zig build install -Doptimize=ReleaseSmall -j3
            if($LASTEXITCODE -ne 0){throw 'The launcher does not build against the new patch.'}
        }finally{Pop-Location}
    }
}catch{
    if(Test-Path -LiteralPath $vendor){Remove-Item -LiteralPath $vendor -Recurse -Force}
    if(Test-Path -LiteralPath $backup){Move-Item -LiteralPath $backup -Destination $vendor}
    Write-Host 'The previous copy of the English patch was put back.'
    throw
}
Clear-PatchScratch $backup

& git -c "safe.directory=$repositoryRoot" -C $root -c core.safecrlf=false add -A -- $vendorRelative
if($LASTEXITCODE -ne 0){throw 'The new copy could not be staged in azurepro.'}
if(-not(Invoke-Git $root @('status','--porcelain','--',$vendorRelative))){
    Write-Host 'The package is identical to the copy azurepro already has.'
    return
}
if($uncommitted){
    Write-Host 'Staged for trying in the game. This copy contains changes that are not committed in the patch repository: commit them there and run this again before committing it in azurepro.'
}elseif($Commit){
    & git -c "safe.directory=$repositoryRoot" -C $root commit --quiet -m "Update the English patch to $($revision.Substring(0,7))`n`n$subject" -- $vendorRelative
    if($LASTEXITCODE -ne 0){throw 'The update was staged but could not be committed.'}
    Write-Host 'Committed. Push azurepro when you are ready.'
}else{
    Write-Host "Staged in azurepro ($vendorRelative). Commit it when you are ready, or run this again with -Commit."
}
