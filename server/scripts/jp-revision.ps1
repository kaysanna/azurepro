$script:JpRevision='35166676'
$script:JpCompatibleCacheRevisions=@('32599198','35107086','3075915','3219598','3273853','3299062','3510739',$script:JpRevision)
$script:JpOfficialKey='HKCU:\Software\manjuu\AzurPromilia'
$script:JpPrivateKey='HKCU:\Software\manjuu\AzurPromilia-Azurepro'
$script:JpRevisionValue='local_package_version*'

function Initialize-JpPrivateSettings([string]$Official=$script:JpOfficialKey,[string]$Private=$script:JpPrivateKey){
    $created=$false
    if(-not(Test-Path -LiteralPath $Private) -and (Test-Path -LiteralPath $Official)){
        $null=& "$env:SystemRoot\System32\reg.exe" copy ($Official -replace '^HKCU:','HKCU') ($Private -replace '^HKCU:','HKCU') /s /f
        if($LASTEXITCODE -ne 0){
            if(Test-Path -LiteralPath $Private){Remove-Item -LiteralPath $Private -Recurse}
            throw 'The game settings could not be copied to a private key.'
        }
        $created=$true
    }
    if(Test-Path -LiteralPath $Private){
        $key=Get-Item -LiteralPath $Private
        foreach($name in @($key.GetValueNames() | Where-Object {$_ -like $script:JpRevisionValue})){
            $value=$key.GetValue($name)
            if($value -is [byte[]]){$value=[Text.Encoding]::UTF8.GetString($value)}
            $versions=([string]$value).TrimEnd([char]0).Split('.')
            if($versions.Count -ne 5 -or @($versions | Where-Object {$_ -notin $script:JpCompatibleCacheRevisions}).Count){
                Remove-ItemProperty -LiteralPath $Private -Name $name
            }
        }
    }
    return $created
}

function Get-JpResourceCacheState([string]$Client){
    $state=[ordered]@{ResourceCache=(Join-Path $Client 'AzurPromilia_Data\.res');ForeignRevisions=@()}
    if(Test-Path -LiteralPath $state.ResourceCache -PathType Container){
        $state.ForeignRevisions=@(Get-ChildItem -LiteralPath $state.ResourceCache -Directory | ForEach-Object {
            $manifests=Join-Path $_.FullName 'ManifestFiles'
            if(Test-Path -LiteralPath $manifests -PathType Container){Get-ChildItem -LiteralPath $manifests -File}
        } | ForEach-Object {
            if($_.Name -match '^10_.+_(\d+)\.(bytes|hash|version)$' -and $Matches[1] -notin $script:JpCompatibleCacheRevisions){$Matches[1]}
        } | Sort-Object -Unique)
    }
    $state.NeedsRename=[bool]$state.ForeignRevisions.Count
    return [pscustomobject]$state
}

function Rename-JpForeignResources($State,[string]$Client){
    if(-not $State.NeedsRename){return}
    $stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
    $data=Split-Path $State.ResourceCache -Parent
    $renamed='.res.official-'+($State.ForeignRevisions -join '-')
    if(Test-Path -LiteralPath (Join-Path $data $renamed)){$renamed="$renamed-$stamp"}
    Rename-Item -LiteralPath $State.ResourceCache -NewName $renamed

    $quote={param([string]$Text) "'"+$Text.Replace("'","''")+"'"}
    $note=@(
        "AZUREPRO SET THIS FOLDER'S DOWNLOADED OFFICIAL UPDATE ASIDE ($stamp)",
        '',
        "This client folder held resources downloaded by the official launcher (revision $($State.ForeignRevisions -join ', ')).",
        "The Azurepro local server serves revision $($script:JpRevision), so play.cmd renamed the folder. Nothing was deleted:",
        '',
        "    AzurPromilia_Data\.res  ->  AzurPromilia_Data\$renamed",
        '',
        'The official game''s registry settings were not changed.',
        '',
        'TO USE THIS FOLDER WITH THE OFFICIAL SERVERS AGAIN',
        'Close the game, open PowerShell and paste this whole block:',
        '',
        '& {',
        "    if (Get-Process Azurepro,AzurPromilia -ErrorAction SilentlyContinue) { throw 'Close the game first.' }",
        "    `$data = $(& $quote $data)",
        "    if (Test-Path -LiteralPath (Join-Path `$data '.res')) { Rename-Item -LiteralPath (Join-Path `$data '.res') ('.res.azurepro-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }",
        "    Rename-Item -LiteralPath (Join-Path `$data $(& $quote $renamed)) '.res'",
        "    'Restored.'",
        '}',
        '',
        'Without this, the official launcher downloads those resources again.',
        '',''
    )
    Add-Content -LiteralPath (Join-Path $Client '_AZUREPRO-UNDO-RESOURCE-FOLDER.txt') -Value $note -Encoding utf8
    Write-Host "The downloaded official update was kept as AzurPromilia_Data\$renamed."
    Write-Host "Undo steps: $(Join-Path $Client '_AZUREPRO-UNDO-RESOURCE-FOLDER.txt')"
}
